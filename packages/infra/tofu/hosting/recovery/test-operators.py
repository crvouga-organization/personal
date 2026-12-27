"""Exercise encrypted plans against a loopback-only API and the locked providers."""

from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading


hosting = Path(__file__).resolve().parents[1]
repository = "group/sample.site"
account = "a" * 32
permission = "b" * 32
bucket = "sample-state"
key = "c" * 96
operator = "fixture-only-independent-operator-key"


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        path = self.path.partition("?")[0]
        if path.endswith(("/orgs/group", "/users/group")):
            result = {"login": "group", "id": 1, "type": "Organization"}
        elif path == f"/accounts/{account}/tokens/permission_groups":
            groups = [{"name": "Workers R2 Storage Bucket Item Write", "id": permission, "scopes": []}]
            result = {"success": True, "result": groups, "errors": [], "messages": []}
        else:
            raise AssertionError(path)
        body = json.dumps(result).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def bind(manifest, database, expect_digest=False):
    """Only the verified identity and its release bindings may cross roots."""
    source = hosting / "access"
    original = json.loads((source / "tests/credential.json").read_bytes())
    project = {name: original[name] for name in ("project_id", "environment_id")}
    label = "release-test"
    token_id = original["token_id"]
    record = {
        "address": "railwaytoken_project.release", "mode": "managed",
        "provider_name": "operator.local/railway/railwaytoken", "sensitive_values": {"token": True},
        "values": {**project, "id": token_id, "name": label, "token": original["token"]},
    }
    pairs = {"web": {name: original[name] for name in ("service_id", "domain_id")}}
    if "docs" in json.loads(manifest.read_bytes())["services"]:
        pairs["docs"] = {"service_id": "10000000-0000-4000-8000-000000000006",
                         "domain_id": "10000000-0000-4000-8000-000000000007"}
    binding = {**project, "repository": repository, "services": pairs}
    digest = sha256(manifest.read_bytes()).hexdigest()
    env = {"PATH": os.environ["PATH"], "TF_VAR_repository": repository,
           "TF_VAR_name": label, "TF_VAR_database_enabled": database}

    def run(row=record, target=binding, expected=token_id):
        args = ["jq", "-ce", "-f", str(source / "bind.jq"), "--arg", "id", expected,
                "--arg", "digest", digest, "--argjson", "binding", json.dumps([target]),
                "--slurpfile", "manifest", str(manifest)]
        state = {"values": {"root_module": {"resources": [row]}}}
        return subprocess.run(args, input=json.dumps(state), text=True, capture_output=True, env=env)

    for result in [run(expected=project["project_id"]), run(target={**binding, "repository": "other/sample.site"}),
                   run(target={**binding, "services": {}}), run(row={**record, "sensitive_values": {}}),
                   run(row={**record, "values": {**record["values"], "token": ""}})]:
        assert result.returncode != 0 and not result.stdout and not result.stderr
    result = run()
    result.check_returncode()
    expected = {**project, "token_id": token_id, "token": original["token"]}
    expected.update(pairs["web"] if len(pairs) == 1 else {"services": pairs})
    if database == "true" or expect_digest:
        expected["manifest_sha256"] = digest
    assert json.loads(result.stdout) == expected
    return result.stdout


def plan(root, work, url, variables):
    source = hosting / root
    for path in [*source.glob("*.tf"), source / ".terraform.lock.hcl"]:
        shutil.copy(path, work)
    (work / "override.tf").write_text(f'''
provider "github" {{
  base_url = "{url}"
  token = "fixture-only"
}}
''' + (f'''
provider "cloudflare" {{
  base_url = "{url}"
  api_token = "test-cloudflare-token-00000000000000000000"
}}
''' if root == "recovery" else ""))
    env = {"PATH": os.environ["PATH"], "HOME": str(work), "CHECKPOINT_DISABLE": "1",
           "TF_VAR_operator_key": operator, "TF_VAR_repository": repository, **variables}

    def tofu(*args):
        result = subprocess.run(["tofu", *args], cwd=work, env=env, capture_output=True)
        if result.returncode:
            raise RuntimeError(result.stderr.decode())
        return result.stdout

    tofu("init", "-input=false", "-lockfile=readonly", f"-plugin-dir={source}/.terraform/providers")
    tofu("plan", "-input=false", "-parallelism=1", "-out=saved.tfplan")
    saved = json.loads((work / "saved.tfplan").read_bytes())
    assert saved["encrypted_data"] and list(saved["meta"]) == ["key_provider.pbkdf2.operator"]
    data = json.loads(tofu("show", "-json", "saved.tfplan"))
    return data, env


def review(root, data, env, option, value):
    def check(edit=".", *, allow=False, inventory=None, expected=value):
        inventory = inventory if inventory is not None else {"total_count": 1, "secrets": [{"name": "OTHER"}]}
        changed = subprocess.run(["jq", "-c", edit], input=json.dumps(data), env=env,
                                 text=True, check=True, capture_output=True)
        args = ["jq", "-e", "-f", str(hosting / root / "review.jq"), "--arg", option, expected,
                "--argjson", "inventory", json.dumps([inventory])]
        result = subprocess.run(args, input=changed.stdout, env=env, text=True, capture_output=True)
        assert result.returncode == (0 if allow else 1) and result.stdout.strip() == str(allow).lower(), (
            edit, result.stderr, result.stdout)

    check(allow=True)
    check(inventory={"total_count": 0, "secrets": []}, allow=True)
    check(inventory={"total_count": 1, "secrets": []})
    check(inventory={"total_count": 2, "secrets": [{"name": "OTHER"}, {"name": "other"}]})
    for row in data["resource_changes"]:
        if row["type"] == "github_actions_secret":
            name = row["change"]["after"]["secret_name"]
            check(inventory={"total_count": 1, "secrets": [{"name": name.lower()}]})
    for edit in [
        '.errored=true', '.checks[0].status="fail"', '.checks=[]', '.resource_drift=.resource_changes',
        '.output_changes.other={}', '.variables.repository.value="other/sample.site"',
        '.variables.operator_key.value="wrong"', 'del(.resource_changes[0])',
        '.resource_changes += [.resource_changes[0]]', '.resource_changes[0].previous_address="old"',
        '.resource_changes[0].change.importing.id="import"', '.resource_changes[0].change.actions=["update"]',
        '.resource_changes[0].change.actions=["delete","create"]',
        '(.resource_changes[] | select(.type=="github_actions_secret").change.after.repository)="other"',
        '(.resource_changes[] | select(.type=="github_actions_secret").change.after_sensitive.value)=false',
        '(.resource_changes[] | select(.type=="github_actions_secret").change.after.secret_name)="OTHER"',
    ]:
        check(edit)
    if root == "access":
        check('.resource_changes[0].change.after.value="{}"')
        check('.variables.credential.value.token="changed"')
        check('.variables.database_enabled.value=false')
        check(expected="0" * 64)
    else:
        check(expected="0" * 32)
        check('.variables.manage_backend_settings.value=false')
        check('.variables.project_key.value="wrong"')
        check('(.resource_changes[] | select(.type=="cloudflare_r2_bucket").change.after.name)="other"')
        check('(.resource_changes[] | select(.name=="project").change.after.value)="wrong"')
        for edit in ['.policies[0].resources="{}"', '.policies[0].resources=({ "*": "*" }|tojson)',
                     '.policies[0].permission_groups[0].id="admin"', '.policies += .policies',
                     '.account_id="other"', '.name="other"']:
            check('(.resource_changes[] | select(.type=="cloudflare_account_token").change.after) |= (' + edit + ')')


with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{server.server_port}/"
    with tempfile.TemporaryDirectory(dir=hosting / "recovery/.terraform") as tmp:
        data, env = plan("recovery", Path(tmp), url, {
            "TF_VAR_manage_backend_settings": "true", "TF_VAR_account_id": account,
            "TF_VAR_project_key": key, "TF_VAR_state_bucket": bucket,
        })
        review("recovery", data, env, "permission", permission)
    with tempfile.TemporaryDirectory(dir=hosting / "recovery/.terraform") as tmp:
        data, env = plan("recovery", Path(tmp), url, {
            "TF_VAR_manage_backend_settings": "true", "TF_VAR_account_id": account,
            "TF_VAR_project_key": key, "TF_VAR_state_bucket": bucket,
            "TF_VAR_separate_state_account": "true",
        })
        review("recovery", data, env, "permission", permission)
        assert {row["change"]["after"]["secret_name"] for row in data["resource_changes"]
                if row["type"] == "github_actions_secret"} == {
            "PROJECT_STATE_PASSPHRASE", "PROJECT_STATE_ACCESS_KEY_ID", "PROJECT_STATE_SECRET_ACCESS_KEY",
            "STATE_BUCKET", "PROJECT_STATE_ACCOUNT_ID"}
    with tempfile.TemporaryDirectory(dir=hosting / "access/.terraform") as tmp:
        bind(hosting / "access/tests/single.json", "false")
        bind(hosting / "access/tests/multiple.json", "false")
        bind(hosting / "access/tests/extra.json", "false", expect_digest=True)
        manifest = Path(tmp) / "hosting.json"
        manifest.write_text('{"services":{"web":{"build":{},"port":8080,"env":{"PORT":"8080"}}}}\n')
        digest = sha256(manifest.read_bytes()).hexdigest()
        data, env = plan("access", Path(tmp), url, {
            "TF_VAR_manifest_path": "hosting.json", "TF_VAR_database_enabled": "true",
            "TF_VAR_credential": bind(manifest, "true"),
        })
        review("access", data, env, "digest", digest)
    server.shutdown()
print("Encrypted bootstrap and delivery plans passed. Unsafe plans and incomplete inventories rejected.")
