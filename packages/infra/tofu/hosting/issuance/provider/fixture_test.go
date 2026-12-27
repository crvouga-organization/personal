package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync"
	"testing"

	"github.com/hashicorp/terraform-plugin-sdk/v2/helper/schema"
	"github.com/hashicorp/terraform-plugin-sdk/v2/plugin"
)

const (
	project     = "12345678-1234-4000-8000-000000000001"
	environment = "12345678-1234-4000-8000-000000000002"
	tokenID     = "12345678-1234-4000-8000-000000000003"
	label       = "release-fixture"
	admin       = "test-only-operator-canary"
	issued      = "test-only-project-canary"
)

// Only the test executable can use a fixture endpoint.
func TestMain(m *testing.M) {
	if url := os.Getenv("RAILWAYTOKEN_TEST_SERVER"); strings.HasPrefix(url, "http://127.0.0.1:") {
		plugin.Serve(&plugin.ServeOpts{ProviderFunc: func() *schema.Provider { return provider(url) }})
		return
	}
	os.Exit(m.Run())
}

type fixture struct {
	sync.Mutex
	t                *testing.T
	fault            string
	created, deleted int
}

func mock(t *testing.T, fault string) (*fixture, string) {
	f := &fixture{t: t, fault: fault}
	srv := httptest.NewServer(f)
	t.Cleanup(srv.Close)
	return f, srv.URL
}

func (f *fixture) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	f.Lock()
	defer f.Unlock()
	payload, _ := io.ReadAll(r.Body)
	var req struct {
		Query     string
		Variables vars
	}
	if r.Method != "POST" || json.Unmarshal(payload, &req) != nil || strings.Contains(string(payload), admin) || strings.Contains(string(payload), issued) {
		f.t.Error("unsafe request")
		w.WriteHeader(400)
		return
	}
	auth, token := r.Header.Get("Authorization"), r.Header.Get("Project-Access-Token")
	if req.Query == whoami {
		if auth != "" || token != issued {
			f.t.Error("bad scoped headers")
		}
	} else if auth != "Bearer "+admin || token != "" {
		f.t.Error("bad operator headers")
	}
	if f.fault == "redirect" {
		http.Redirect(w, r, "/never", http.StatusTemporaryRedirect)
		return
	}
	item := vars{"id": tokenID, "name": label, "projectId": project, "environmentId": environment}
	res := vars{}
	switch req.Query {
	case scope:
		if req.Variables["id"] != environment {
			f.t.Error("wrong environment")
		}
		if f.fault == "scope" {
			item["projectId"] = environment
		}
		res["environment"] = vars{"id": environment, "projectId": item["projectId"]}
	case list:
		if req.Variables["project"] != project {
			f.t.Error("wrong inventory scope")
		}
		first := req.Variables["after"] == nil
		rows := []vars{}
		if f.fault == "missing" {
			return
		}
		if f.fault == "renamed" {
			item["name"] = "release-other"
		}
		if !first && (f.fault == "duplicate" || (f.created > 0 && (f.deleted == 0 || f.fault == "stale"))) {
			rows = append(rows, vars{"node": item})
		}
		res["projectTokens"] = vars{"edges": rows, "pageInfo": vars{"hasNextPage": first || f.fault == "cursor", "endCursor": "next"}}
	case issue:
		f.created++
		input := req.Variables["input"].(map[string]any)
		if len(input) != 3 || input["name"] != label || input["projectId"] != project || input["environmentId"] != environment {
			f.t.Error("unexpected issue inputs")
		}
		if f.fault == "ambiguous" {
			w.WriteHeader(502)
			return
		}
		res["projectTokenCreate"] = issued
	case whoami:
		if f.fault == "identity" {
			item["environmentId"] = project
		}
		if f.fault == "partial" {
			json.NewEncoder(w).Encode(vars{"data": vars{"projectToken": item}, "errors": []vars{{"message": issued}}})
			return
		}
		res["projectToken"] = item
	case remove:
		if req.Variables["id"] != tokenID {
			f.t.Error("wrong revocation id")
		}
		f.deleted++
		res["projectTokenDelete"] = f.fault != "denied"
	default:
		f.t.Error("unexpected operation")
	}
	json.NewEncoder(w).Encode(vars{"data": res})
}
