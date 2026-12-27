package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
)

const (
	scope  = "query Scope($id: String!) { environment(id: $id) { id projectId } }"
	issue  = "mutation Issue($input: ProjectTokenCreateInput!) { projectTokenCreate(input: $input) }"
	whoami = "query Identity { projectToken { id name projectId environmentId } }"
	list   = "query List($project: String!, $after: String) { projectTokens(projectId: $project, first: 100, after: $after) { pageInfo { endCursor hasNextPage } edges { node { id name projectId environmentId } } } }"
	remove = "mutation Revoke($id: String!) { projectTokenDelete(id: $id) }"
)

type identity struct{ ID, Name, ProjectID, EnvironmentID string }
type vars map[string]any
type client struct {
	url, operator string
	http          *http.Client
}

// Never include request headers, response bodies or upstream errors in diagnostics.
// A mutation with an ambiguous result must be reconciled, never retried here.
func (c *client) request(ctx context.Context, scoped, query string, args vars, out any) error {
	body, err := json.Marshal(vars{"query": query, "variables": args})
	if err != nil {
		return errors.New("cannot encode Railway request")
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.url, bytes.NewReader(body))
	if err != nil {
		return errors.New("cannot create Railway request")
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("User-Agent", "OpenTofu-RailwayToken/1.0")
	if query == whoami {
		if scoped == "" {
			return errors.New("missing project credential")
		}
		req.Header.Set("Project-Access-Token", scoped)
	} else {
		req.Header.Set("Authorization", "Bearer "+c.operator)
	}
	res, err := c.http.Do(req)
	if err != nil {
		return errors.New("Railway request failed before confirmation")
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return fmt.Errorf("Railway returned HTTP %d", res.StatusCode)
	}
	var response struct {
		Data   json.RawMessage
		Errors []json.RawMessage
	}
	payload, err := io.ReadAll(io.LimitReader(res.Body, 1<<20))
	if err != nil || json.Unmarshal(payload, &response) != nil || len(response.Errors) != 0 || json.Unmarshal(response.Data, out) != nil {
		return errors.New("incomplete response or GraphQL error from Railway")
	}
	return nil
}

func (c *client) who(ctx context.Context, credential string) (identity, error) {
	var response struct{ ProjectToken identity }
	err := c.request(ctx, credential, whoami, vars{}, &response)
	return response.ProjectToken, err
}

func (c *client) preflight(ctx context.Context, target identity) error {
	var response struct {
		Environment struct{ ID, ProjectID string }
	}
	if err := c.request(ctx, "", scope, vars{"id": target.EnvironmentID}, &response); err != nil {
		return err
	}
	if response.Environment.ID != target.EnvironmentID || response.Environment.ProjectID != target.ProjectID {
		return errors.New("environment and project do not match")
	}
	all, err := c.tokens(ctx, target.ProjectID)
	if err != nil {
		return err
	}
	for _, existing := range all {
		if existing.Name == target.Name {
			return errors.New("release name already exists. Reconcile the existing credential before issuing another")
		}
	}
	return nil
}

func (c *client) lookup(ctx context.Context, project, id string) (identity, error) {
	items, err := c.tokens(ctx, project)
	if err != nil {
		return identity{}, err
	}
	return items[id], nil
}

func (c *client) tokens(ctx context.Context, project string) (map[string]identity, error) {
	items := map[string]identity{}
	seen := map[string]bool{}
	args := vars{"project": project, "after": nil}
	for {
		var page struct {
			ProjectTokens struct {
				PageInfo struct {
					EndCursor   string
					HasNextPage *bool
				}
				Edges []struct{ Node identity }
			}
		}
		if err := c.request(ctx, "", list, args, &page); err != nil {
			return nil, err
		}
		info := page.ProjectTokens.PageInfo
		if info.HasNextPage == nil || page.ProjectTokens.Edges == nil {
			return nil, errors.New("incomplete Railway token inventory")
		}
		for _, edge := range page.ProjectTokens.Edges {
			item := edge.Node
			if !uuid.MatchString(item.ID) || item.ProjectID != project || item.Name == "" || !uuid.MatchString(item.EnvironmentID) || items[item.ID].ID != "" {
				return nil, errors.New("inconsistent token metadata")
			}
			items[item.ID] = item
		}
		if !*info.HasNextPage {
			return items, nil
		}
		if info.EndCursor == "" || seen[info.EndCursor] {
			return nil, errors.New("invalid inventory cursor")
		}
		seen[info.EndCursor] = true
		args["after"] = info.EndCursor
	}
}
