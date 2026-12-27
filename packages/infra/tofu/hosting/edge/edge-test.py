"""Exercise the encrypted edge root against loopback-only provider fixtures."""
import copy
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import threading
import unittest
from unittest.mock import patch

root = Path(__file__).resolve().parent
sys.path.insert(0, str(root))
sys.dont_write_bytecode = True
import inspect_edge as probe
from review import review, UnsafePlan

fixtures = runpy.run_path(str(root / "gateway-test.py"))
account = "a" * 32
zone = fixtures["ZONE"]
revision = "b" * 40
worker = "c" * 32
initial = "11111111-1111-4111-8111-111111111111"
deployment = "22222222-2222-4222-8222-222222222222"
candidate = "33333333-3333-4333-8333-333333333333"
promoted = "44444444-4444-4444-8444-444444444444"
base = "/client/v4/accounts/" + account
zone_path = "/client/v4/zones/" + zone
service = base + "/workers/workers/" + worker
script = base + "/workers/scripts/site"
versions = service + "/versions"
traffic = script + "/deployments"


class EdgeTests(unittest.TestCase):
    setUp = fixtures["GatewayTests"].setUp
    binary = staticmethod(fixtures["GatewayTests"].binary)

    def prepare(self):
        self.config.update(
            name="site", wildcard=True, compatibility_date="2026-01-01", cpu_ms=100,
            assets={"binding": "STATIC", "routes": ["/*", "!/tcp/*"]}, objects={"ROOM": "Room"},
            storage={"FILES": "example-files"}, limits={"CAP": {"namespace": "1", "requests": 10, "seconds": 60}},
            env={"MODE": "test"}, revision_variable="REVISION", preserve=["SIGNING"])
        self.inventory = dict(worker=worker, deployment=deployment, version=initial, wildcard="d"*32,
                              comment=None, route="e"*32, domains={"example.test": "f"*32})
        self.inputs = fixtures["gateway"].discover(zone)["gateway_inventory"]
        Path("hosting.json").write_text(json.dumps({"edge": self.config}))
        Path("build/modules").mkdir()
        for name in ["modules/index.js", "modules/chunk.js", "assets/_redirects", "assets/_headers"]:
            Path("build", name).write_text(name)
        probe.check_build()
        for name in ("_headers", "_redirects"):
            Path("build/assets", name).rename(Path("build", name))
        self.data.update({
            service: {"result": {"id": worker, "name": "site", "logpush": False, "tags": [], "tail_consumers": [], "observability": {"enabled": False, "head_sampling_rate": 1, "traces": {"enabled": False,"persist": True, "head_sampling_rate": 1}}, "subdomain": {"enabled": True, "previews_enabled": True}}},
            base + "/r2/buckets/example-files": {"result": {"name": "example-files", "jurisdiction": "default", "storage_class": "Standard"}},
            base + "/workers/domains/" + "f"*32: {"result": {
                "id": "f"*32, "hostname": "example.test", "service": "site", "environment": "production", "zone_id": zone}},
            zone_path + "/workers/routes/" + "e"*32: {"result": {
                "id": "e"*32, "pattern": "*.example.test/*", "script": "site"}},
            zone_path + "/dns_records/" + "d"*32: {"result": {
                "id": "d"*32, "type": "AAAA", "name": "*.example.test", "ttl": 1, "content": "100::", "proxied": True}},
            traffic + "/" + deployment: {"result": {"id": deployment, "strategy": "percentage",
                "versions": [{"percentage": 100, "version_id": initial}]}},
        })

    def test_guards(self):
        self.prepare()
        policies = [{"enabled": True, "product_id": name, "action": "usage_block", "threshold_cents": 10}
                    for name in ["workers", "durable_objects"]]
        probe.check_limits(policies)
        for invalid in [policies[1:], policies[:-1], [policies[0], dict(policies[1], enabled=False)]]:
            with self.assertRaises(probe.Refused):
                probe.check_limits(invalid)
        Path("build/link").symlink_to("hosting.json")
        with self.assertRaises(probe.Refused):
            probe.check_build()

    def test_rollout(self):
        self.prepare()
        data, writes = self.data, []

        class Provider(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def reply(self, result):
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(json.dumps(dict(success=True, **result) if "success" not in result else result).encode())

            def do_GET(self):
                path = self.path.partition("?")[0]
                if path not in data:
                    print("Missing fixture", path)
                    self.send_error(404)
                    return
                self.reply(data[path])

            def do_POST(self):
                path = self.path.partition("?")[0]
                payload = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                writes.append(path)
                if path == script + "/assets-upload-session":
                    assert set(payload["manifest"]) == {"/tcp/" + next(Path("build/assets/tcp").iterdir()).name}
                    self.reply({"result": {"jwt": "fixture", "buckets": []}})
                elif path == versions:
                    assert "deploy=true" not in self.path and "migrations" not in payload
                    assert payload["assets"].pop("jwt") == "fixture"
                    for row in payload["bindings"]:
                        if row["type"] == "inherit":
                            assert row.pop("version_id") == initial
                            row["type"] = "secret_text"
                        if row["type"] == "durable_object_namespace":
                            row["namespace_id"] = "a"*32
                    payload.update(id=candidate, author_id="fixture", author_email="test@example.test")
                    data[versions + "/" + candidate] = {"result": payload}
                    self.reply({"result": payload})
                elif path == traffic:
                    assert payload["versions"] == [{"version_id": candidate, "percentage": 100}]
                    payload.update(id=promoted)
                    data[traffic + "/" + promoted] = {"result": payload}
                    self.reply({"result": payload})
                else:
                    self.send_error(404)

        server = self.enterContext(ThreadingHTTPServer(("127.0.0.1", 0), Provider))
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.shutdown)
        url = f"http://127.0.0.1:{server.server_port}/"
        for path in [*root.glob("*.tf"), root / ".terraform.lock.hcl", root / "cloud-init.sh"]:
            shutil.copy(path, path.name)
        Path("fixture_override.tf").write_text(f"""
terraform {{
  backend "local" {{}}
}}
provider "digitalocean" {{
  api_endpoint = "{url}"
  token = "fixture"
}}
provider "cloudflare" {{
  base_url = "{url}client/v4/"
  api_token = "{'x' * 40}"
}}
""")
        env = {"HOME": os.environ["HOME"], "PATH": os.environ["PATH"], "CHECKPOINT_DISABLE": "1",
               "TF_VAR_state_passphrase": "fixture-only-encrypted-edge-release-test",
               "TF_VAR_account_id": account, "TF_VAR_revision": revision}

        def tofu(command, *args):
            result = subprocess.run(["tofu", command, "-no-color", *args], text=True, env=env, timeout=90,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            self.assertEqual(result.returncode, 0, result.stdout[-2400:])
            return result.stdout

        tofu("init", "-input=false", "-lockfile=readonly", f"-plugin-dir={root / '.terraform/providers'}")
        tofu("validate")

        def plan(phase, target=None):
            Path("edge.auto.tfvars.json").write_text(json.dumps(dict(
                zone_id=zone, inventory=self.inventory, gateway_inventory=self.inputs, target_version=target)))
            tofu("plan", "-parallelism=1", "-input=false", "-out=edge.tfplan")
            self.assertIn("encrypted_data", json.loads(Path("edge.tfplan").read_bytes()))
            document = json.loads(tofu("show", "-json", "edge.tfplan"))
            review(document, phase, self.config, account, revision, self.inventory, self.inputs, target)
            for row in document["resource_changes"]:
                old = row["change"]["actions"]
                row["change"]["actions"] = ["delete", "create"]
                with self.assertRaises(UnsafePlan):
                    review(document, phase, self.config, account, revision, self.inventory, self.inputs, target)
                row["change"]["actions"] = old

        plan("stage")
        tofu("apply", "-parallelism=1", "-input=false", "edge.tfplan")
        self.assertEqual(writes, [script + "/assets-upload-session", versions])
        result = data[versions + "/" + candidate]["result"]
        original = copy.deepcopy(result)
        with patch.object(probe, "api", side_effect=lambda path: result if "?" in path else original), \
             patch.object(probe, "active", return_value=(deployment, initial)):
            probe.verify_candidate(self.config, base, self.inventory, candidate, revision)
            obj = next(item for item in result["bindings"] if item["type"] == "durable_object_namespace")
            obj["namespace_id"] = "different"
            with self.assertRaises(probe.Refused):
                probe.verify_candidate(self.config, base, self.inventory, candidate, revision)
            obj["namespace_id"] = "a"*32
        plan("promote", candidate)
        tofu("apply", "-parallelism=1", "-input=false", "edge.tfplan")
        self.assertEqual(writes, [script + "/assets-upload-session", versions, traffic])
        self.inventory.update(version=candidate, deployment=promoted)
        plan("verify")
        self.assertIn("encrypted_data", json.loads(Path("terraform.tfstate").read_bytes()))


if __name__ == "__main__":
    unittest.main()
