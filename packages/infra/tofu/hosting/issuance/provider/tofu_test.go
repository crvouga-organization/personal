package main

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

// Drive the provider over the real OpenTofu plugin protocol with a disposable
// local mirror, a loopback Railway fixture and an empty process environment.
func TestOpenTofu(t *testing.T) {
	f, url := mock(t, "")
	dir := t.TempDir()
	exe, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	mirror := filepath.Join(dir, "mirror")
	bin := filepath.Join(mirror, "operator.local", "railway", "railwaytoken", "1.0.0", runtime.GOOS+"_"+runtime.GOARCH)
	if err := os.MkdirAll(bin, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(exe, filepath.Join(bin, "terraform-provider-railwaytoken_v1.0.0")); err != nil {
		t.Fatal(err)
	}
	readFile := func(name string) []byte {
		t.Helper()
		data, err := os.ReadFile(name)
		if err != nil {
			t.Fatal(err)
		}
		return data
	}
	if err := os.WriteFile(filepath.Join(dir, "main.tf"), readFile("../main.tf"), 0600); err != nil {
		t.Fatal(err)
	}
	key := "this-test-operator-key-never-leaves-loopback"
	confirm := ""
	tofu := func(args ...string) []byte {
		t.Helper()
		cmd := exec.CommandContext(t.Context(), "tofu", args...)
		cmd.Dir = dir
		cmd.Env = []string{"HOME=" + dir, "PATH=" + os.Getenv("PATH"), "RAILWAYTOKEN_TEST_SERVER=" + url,
			"RAILWAY_API_TOKEN=" + admin, "TF_VAR_project_id=" + project, "TF_VAR_environment_id=" + environment,
			"TF_VAR_name=" + label, "TF_VAR_operator_key=" + key, "RAILWAY_REVOKE_TOKEN_ID=" + confirm, "TF_INPUT=0"}
		var stderr bytes.Buffer
		cmd.Stderr = &stderr
		out, err := cmd.Output()
		check := stderr.String()
		if args[0] != "show" || args[1] != "-json" {
			check += string(out)
		}
		for _, secret := range []string{issued, admin, key} {
			if strings.Contains(check, secret) || bytes.Contains(out, []byte(admin)) {
				t.Fatal("sensitive material escaped its intended scope")
			}
		}
		if err != nil {
			t.Fatalf("tofu %s: %v %s", args[0], err, check)
		}
		return out
	}
	review := func(data []byte, phase, id string, want bool) {
		t.Helper()
		cmd := exec.CommandContext(t.Context(), "jq", "-e", "-f", "../review.jq", "--arg", "project", project,
			"--arg", "environment", environment, "--arg", "name", label, "--arg", "phase", phase, "--arg", "id", id)
		cmd.Env = []string{"TF_VAR_operator_key=" + key}
		cmd.Stdin = bytes.NewReader(data)
		out, err := cmd.CombinedOutput()
		if (err == nil) != want || strings.TrimSpace(string(out)) != map[bool]string{true: "true", false: "false"}[want] {
			t.Fatalf("plan gate for %s should return %t: %s", phase, want, out)
		}
	}
	encrypted := func(name string) {
		t.Helper()
		raw := readFile(filepath.Join(dir, name))
		var envelope map[string]any
		if json.Unmarshal(raw, &envelope) != nil || envelope["encrypted_data"] == nil || bytes.Contains(raw, []byte(issued)) || bytes.Contains(raw, []byte(key)) {
			t.Fatal("missing encryption for " + name)
		}
	}
	tofu("init", "-plugin-dir="+mirror)
	for _, phase := range []string{"issue", "verify", "revoke"} {
		args := []string{"plan", "-parallelism=1", "-out=saved.tfplan"}
		id := tokenID
		if phase == "issue" {
			id = ""
		}
		if phase == "revoke" {
			args = append(args, "-destroy")
		}
		tofu(args...)
		encrypted("saved.tfplan")
		data := tofu("show", "-json", "saved.tfplan")
		review(data, phase, id, true)
		review(data, phase, environment, false)
		review(bytes.ReplaceAll(data, []byte(project), []byte(tokenID)), phase, id, false)
		review(bytes.ReplaceAll(data, []byte(label), []byte("release-unexpected")), phase, id, false)
		review(data, "unknown", id, false)
		review(bytes.ReplaceAll(data, []byte(key), []byte("wrong-key")), phase, id, false)
		review(bytes.ReplaceAll(data, []byte("var.operator_key"), []byte("var.external")), phase, id, false)
		review(bytes.ReplaceAll(data, []byte(environment), []byte(project)), phase, id, false)
		for _, patch := range []string{`.resource_changes += .resource_changes`, `.resource_drift=.resource_changes`, `.resource_changes[0].change.actions=["delete","create"]`, `.checks[0].status="fail"`, `.errored=true`, `.output_changes.other={}`} {
			edit := exec.CommandContext(t.Context(), "jq", patch)
			edit.Stdin = bytes.NewReader(data)
			changed, err := edit.Output()
			if err != nil {
				t.Fatal(err)
			}
			review(changed, phase, id, false)
		}
		if phase == "verify" {
			continue
		}
		if phase == "revoke" {
			confirm = tokenID
		}
		tofu("apply", "-parallelism=1", "saved.tfplan")
		encrypted("terraform.tfstate")
		tofu("show", "-no-color")
		state := tofu("show", "-json")
		if bytes.Contains(state, []byte(issued)) != (phase == "issue") {
			t.Fatal("incorrect credential retention")
		}
	}
	f.Lock()
	defer f.Unlock()
	if f.created != 1 || f.deleted != 1 {
		t.Fatal("expected exactly one issuance and one revocation")
	}
}
