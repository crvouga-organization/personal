package main

import (
	"fmt"
	"strings"
	"testing"

	"github.com/hashicorp/terraform-plugin-sdk/v2/helper/schema"
)

func prepare(t *testing.T, fault string) (*fixture, *schema.ResourceData, any) {
	f, url := mock(t, fault)
	t.Setenv("RAILWAY_API_TOKEN", admin)
	t.Setenv("RAILWAY_REVOKE_TOKEN_ID", "")
	p := provider(url)
	if err := p.InternalValidate(); err != nil {
		t.Fatal(err)
	}
	meta, diags := p.ConfigureContextFunc(t.Context(), nil)
	if diags.HasError() {
		t.Fatal(diags)
	}
	r := p.ResourcesMap["railwaytoken_project"]
	if !r.Schema["token"].Sensitive {
		t.Fatal("token is not sensitive")
	}
	d := schema.TestResourceDataRaw(t, r.Schema, map[string]any{"name": label, "project_id": project, "environment_id": environment})
	return f, d, meta
}

func TestRejectUnverifiedIssue(t *testing.T) {
	for fault, writes := range map[string]int{"scope": 0, "cursor": 0, "missing": 0, "redirect": 0, "duplicate": 0, "identity": 1, "partial": 1, "ambiguous": 1, "renamed": 1} {
		t.Run(fault, func(t *testing.T) {
			f, d, api := prepare(t, fault)
			errs := create(t.Context(), d, api)
			if !errs.HasError() || strings.Contains(fmt.Sprint(errs), issued) || d.Id() == tokenID {
				t.Fatal("unsafe issue result")
			}
			if fault == "ambiguous" {
				f.Lock()
				f.fault = ""
				f.Unlock()
				if !create(t.Context(), d, api).HasError() {
					t.Fatal("retried an ambiguous issue")
				}
			}
			f.Lock()
			defer f.Unlock()
			if f.created != writes || f.deleted != 0 {
				t.Fatal("unexpected mutation count")
			}
		})
	}
}

func TestRevocationChecks(t *testing.T) {
	for _, fault := range []string{"wrong-id", "identity", "renamed", "denied", "stale"} {
		t.Run(fault, func(t *testing.T) {
			f, d, api := prepare(t, "")
			if create(t.Context(), d, api).HasError() {
				t.Fatal("issuance failed")
			}
			f.Lock()
			f.fault = fault
			f.Unlock()
			if fault != "wrong-id" {
				t.Setenv("RAILWAY_REVOKE_TOKEN_ID", tokenID)
			}
			if !revoke(t.Context(), d, api).HasError() || d.Id() != tokenID {
				t.Fatal("unverified revocation")
			}
			f.Lock()
			defer f.Unlock()
			if (fault == "denied" || fault == "stale") != (f.deleted == 1) {
				t.Fatal("unexpected revocation request")
			}
		})
	}
}

func TestRecoverMetadata(t *testing.T) {
	f, d, api := prepare(t, "")
	f.Lock()
	f.created = 1
	f.Unlock()
	d.SetId(project + "/" + tokenID)
	result, err := adopt(t.Context(), d, api)
	if err != nil || len(result) != 1 || result[0].Id() != tokenID || result[0].Get("token") != "" {
		t.Fatal("invalid metadata import")
	}
	t.Setenv("RAILWAY_REVOKE_TOKEN_ID", tokenID)
	if revoke(t.Context(), d, api).HasError() || d.Id() != "" {
		t.Fatal("metadata recovery failed")
	}
}
