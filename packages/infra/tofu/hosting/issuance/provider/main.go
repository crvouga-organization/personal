// Operator-only OpenTofu plugin. The provider endpoint is fixed in production.
package main

import (
	"context"
	"errors"
	"net/http"
	"os"
	"regexp"
	"strings"
	"time"

	"github.com/hashicorp/terraform-plugin-sdk/v2/diag"
	"github.com/hashicorp/terraform-plugin-sdk/v2/helper/schema"
	"github.com/hashicorp/terraform-plugin-sdk/v2/helper/validation"
	"github.com/hashicorp/terraform-plugin-sdk/v2/plugin"
)

const endpoint = "https://backboard.railway.app/graphql/v2"

func main() {
	plugin.Serve(&plugin.ServeOpts{ProviderFunc: func() *schema.Provider { return provider(endpoint) }})
}

func provider(url string) *schema.Provider {
	return &schema.Provider{
		ConfigureContextFunc: func(context.Context, *schema.ResourceData) (any, diag.Diagnostics) {
			key := os.Getenv("RAILWAY_API_TOKEN")
			if strings.TrimSpace(key) == "" {
				return nil, diag.Errorf("Set the operator's RAILWAY_API_TOKEN")
			}
			return &client{url, key, &http.Client{
				Timeout:       20 * time.Second,
				CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
			}}, nil
		},
		ResourcesMap: map[string]*schema.Resource{
			"railwaytoken_project": {
				CustomizeDiff: preview,
				CreateContext: create,
				ReadContext:   read,
				DeleteContext: revoke,
				Importer:      &schema.ResourceImporter{StateContext: adopt},
				Schema: map[string]*schema.Schema{
					"project_id":     identifier(),
					"environment_id": identifier(),
					"name": {Type: schema.TypeString, Required: true, ForceNew: true,
						ValidateFunc: validation.StringMatch(regexp.MustCompile(`^release-[a-z0-9][a-z0-9-]{0,55}$`), "expected release- followed by a unique lowercase label")},
					"token": {Type: schema.TypeString, Computed: true, Sensitive: true},
				},
			},
		},
	}
}

var uuid = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)

func identifier() *schema.Schema {
	return &schema.Schema{Type: schema.TypeString, Required: true, ForceNew: true,
		ValidateFunc: validation.StringMatch(uuid, "expected a lowercase UUID")}
}

func expected(d *schema.ResourceData) identity {
	return identity{d.Id(), d.Get("name").(string), d.Get("project_id").(string), d.Get("environment_id").(string)}
}

// Check a new allocation at plan time and again immediately before issuing.
// Never turn a missing remote identity into an automatic replacement.
func preview(ctx context.Context, d *schema.ResourceDiff, meta any) error {
	if d.Id() != "" || meta == nil {
		return nil
	}
	for _, key := range []string{"name", "project_id", "environment_id"} {
		if !d.NewValueKnown(key) {
			return errors.New("project, environment and name must be known before issuance")
		}
	}
	return meta.(*client).preflight(ctx, identity{
		Name: d.Get("name").(string), ProjectID: d.Get("project_id").(string), EnvironmentID: d.Get("environment_id").(string),
	})
}

func create(ctx context.Context, d *schema.ResourceData, meta any) diag.Diagnostics {
	api, target := meta.(*client), expected(d)
	if err := api.preflight(ctx, target); err != nil {
		return diag.FromErr(err)
	}
	var result struct{ ProjectTokenCreate string }
	err := api.request(ctx, "", issue, vars{"input": vars{"projectId": target.ProjectID, "environmentId": target.EnvironmentID, "name": target.Name}}, &result)
	value := result.ProjectTokenCreate
	if err != nil || strings.TrimSpace(value) == "" {
		return diag.Errorf("Token creation was not confirmed. Reconcile operator metadata before another plan")
	}
	// Persist the one-time result even if verification fails. A partial resource
	// is never a valid credential for delivery. No automatic replacement.
	d.SetId("unverified")
	if err := d.Set("token", value); err != nil {
		return diag.Errorf("Cannot save the token. Reconcile by metadata")
	}
	return read(ctx, d, meta)
}

func read(ctx context.Context, d *schema.ResourceData, meta any) diag.Diagnostics {
	api, want := meta.(*client), expected(d)
	value := d.Get("token").(string)
	if value != "" {
		scoped, err := api.who(ctx, value)
		if err != nil {
			return diag.FromErr(err)
		}
		if want.ID == "unverified" {
			want.ID = scoped.ID
		}
		if !uuid.MatchString(scoped.ID) || scoped != want {
			return diag.Errorf("The scoped identity differs from the intended token")
		}
	} else if want.ID == "unverified" {
		return diag.Errorf("No verified identity for this token")
	}
	current, err := api.lookup(ctx, want.ProjectID, want.ID)
	if err != nil {
		return diag.FromErr(err)
	}
	if current != want {
		return diag.Errorf("Operator metadata is missing or changed. Stop and reconcile the original ID")
	}
	d.SetId(current.ID)
	return nil
}

// Import can recover metadata for revocation after an interrupted issuance.
// Railway never returns the original secret again.
func adopt(ctx context.Context, d *schema.ResourceData, meta any) ([]*schema.ResourceData, error) {
	project, id, ok := strings.Cut(d.Id(), "/")
	if !ok || !uuid.MatchString(project) || !uuid.MatchString(id) {
		return nil, errors.New("use project-uuid/token-uuid")
	}
	item, err := meta.(*client).lookup(ctx, project, id)
	if err != nil {
		return nil, err
	}
	if item.ID != id || item.ProjectID != project || !strings.HasPrefix(item.Name, "release-") {
		return nil, errors.New("no matching release token in this project")
	}
	d.SetId(item.ID)
	for key, val := range map[string]string{"project_id": project, "environment_id": item.EnvironmentID, "name": item.Name} {
		if err := d.Set(key, val); err != nil {
			return nil, err
		}
	}
	return []*schema.ResourceData{d}, nil
}

func revoke(ctx context.Context, d *schema.ResourceData, meta any) diag.Diagnostics {
	api, want := meta.(*client), expected(d)
	if !uuid.MatchString(want.ID) || want.ID != os.Getenv("RAILWAY_REVOKE_TOKEN_ID") {
		return diag.Errorf("Revocation requires the separately confirmed RAILWAY_REVOKE_TOKEN_ID")
	}
	if errs := read(ctx, d, meta); errs.HasError() {
		return errs
	}
	var result struct{ ProjectTokenDelete bool }
	err := api.request(ctx, "", remove, vars{"id": want.ID}, &result)
	if err != nil || !result.ProjectTokenDelete {
		return diag.Errorf("Unconfirmed revocation. Reconcile the exact token ID before retrying")
	}
	found, err := api.lookup(ctx, want.ProjectID, want.ID)
	if err != nil || found.ID != "" {
		return diag.Errorf("Unable to verify revocation. Do not retry without checking the token ID")
	}
	d.SetId("")
	return nil
}
