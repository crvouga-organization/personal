"""Offline gateway discovery, OpenTofu configuration and provider import tests."""

from contextlib import chdir, redirect_stderr
from copy import deepcopy
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import importlib.util
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest.mock import call, patch


ROOT = Path(__file__).resolve().parent
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("gateway", ROOT / "gateway.py")
gateway = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gateway)

ZONE = f"{1:032x}"
NAME = "test-tcp"
TAG = "managed-by-" + NAME
HOST = "tcp.example.test"
ADDRESS = "1.1.1.1"  # Globally routable address. All sockets are mocked.
ZONE_PATH = f"/client/v4/zones/{ZONE}"
DROPLETS = f"/v2/droplets?tag_name={TAG}&per_page=200"
FIREWALLS = "/v2/firewalls?per_page=200"
A = f"{ZONE_PATH}/dns_records?name={HOST}"
TXT = f"{ZONE_PATH}/dns_records?name=_owner.{HOST}"


def inventory(revision):
    vm = {
        "id": 42, "name": f"{NAME}-{revision}", "tags": [TAG], "status": "active",
        "locked": False, "size_slug": gateway.SIZE, "size": {"slug": gateway.SIZE},
        "region": {"slug": "nyc2"}, "image": {"slug": gateway.IMAGE},
        "networks": {"v4": [{"type": "public", "ip_address": ADDRESS}]},
        "features": ["private_networking"], "volume_ids": [],
    }
    addresses = {"addresses": ["0.0.0.0/0"]}
    firewall = {
        "id": "00000000-0000-0000-0000-000000000001", "name": NAME, "tags": [TAG],
        "droplet_ids": [], "pending_changes": [], "status": "succeeded",
        "inbound_rules": [{"action": "allow", "protocol": "tcp", "ports": p, "sources": addresses}
                          for p in ["80", "5432", "8443"]],
        "outbound_rules": [{"action": "allow", "protocol": proto, "ports": p, "destinations": addresses}
                           for proto, ports in [("udp", ["53", "123"]), ("tcp", ["53", "80", "443"])]
                           for p in ports],
    }
    resources = {k: {"count": 0} for k in ("volumes", "images", "volume_snapshots", "databases")}
    resources.update(count=1, droplets={"count": 1})
    data = {
        f"/v2/tags/{TAG}": {"tag": {"name": TAG, "resources": resources}},
        DROPLETS: {"droplets": [vm], "meta": {"total": 1}},
        FIREWALLS: {"firewalls": [firewall], "meta": {"total": 1}},
        "/v2/droplets/42": {"droplet": vm},
        "/v2/firewalls/" + firewall["id"]: {"firewall": firewall},
        ZONE_PATH: {"success": True, "result": {"id": ZONE, "name": "example.test", "status": "active"}},
    }
    for path, name, kind, content, number in [
        (A, HOST, "A", ADDRESS, 2), (TXT, "_owner." + HOST, "TXT", f'"{revision}"', 3)
    ]:
        row = {"id": f"{number:032x}", "name": name, "type": kind, "ttl": 60, "content": content,
               "proxied": False, "comment": TAG}
        data[path] = {"success": True, "result": [row], "result_info": {"total_count": 1}}
        data[ZONE_PATH + "/dns_records/" + row["id"]] = {"success": True, "result": row}
    return data


class GatewayTests(unittest.TestCase):
    def setUp(self):
        self.enterContext(chdir(self.enterContext(tempfile.TemporaryDirectory())))
        Path("build/assets/tcp").mkdir(parents=True)
        self.asset = self.binary(b"fixture")
        self.config = {
            "domains": ["example.test"], "zone": "example.test",
            "gateway": {"name": NAME, "hostname": HOST, "listeners": [
                {"port": 5432, "starttls": "postgres"}, {"port": 8443}]},
        }
        Path("hosting.json").write_text(json.dumps({"edge": self.config}))
        self.revision = gateway.release(self.config)["build_revision"]
        self.data = inventory(self.revision)
        self.enterContext(patch.dict(os.environ, {name: "fixture" for name in
                                                 ["DIGITALOCEAN_TOKEN", "CLOUDFLARE_API_TOKEN"]}))
        api = self.enterContext(patch.object(gateway, "HTTPSConnection")).return_value
        self.connect = self.enterContext(patch.object(gateway.socket, "create_connection"))
        self.tls = self.enterContext(patch.object(gateway.ssl, "create_default_context")).return_value
        self.socket = self.connect.return_value.__enter__.return_value
        self.socket.recv.return_value = b"S"

        def response():
            method, path = api.request.call_args.args
            self.assertEqual(method, "GET")
            reply = io.BytesIO(json.dumps(self.data[path]).encode())
            reply.status = 200
            return reply

        api.getresponse.side_effect = response
        self.api = api

    @staticmethod
    def binary(content):
        asset = Path("build/assets/tcp") / (hashlib.sha256(content).hexdigest() + ".bin")
        asset.write_bytes(content)
        return asset

    def test_discovery_and_tls(self):
        result = gateway.discover(ZONE)
        self.assertEqual(result, gateway.discover(ZONE))
        self.assertEqual(result["gateway_inventory"]["revision"], self.revision)
        self.assertNotIn("fixture", json.dumps(result))
        self.assertEqual(self.connect.call_args_list, [
            call((ADDRESS, 5432), timeout=12), call((ADDRESS, 8443), timeout=12)] * 2)
        self.assertEqual(self.socket.sendall.call_args_list, [call(bytes.fromhex("0000000804d2162f"))] * 2)
        self.assertEqual(self.tls.wrap_socket.call_args_list, [call(self.socket, server_hostname=HOST)] * 4)

    def test_fail_closed_on_tls_and_redirects(self):
        self.socket.recv.return_value = b"N"
        with self.assertRaises(gateway.InvalidGateway):
            gateway.discover(ZONE)
        self.tls.wrap_socket.assert_not_called()
        self.socket.recv.return_value = b"S"
        self.tls.wrap_socket.side_effect = gateway.ssl.SSLCertVerificationError
        with self.assertRaises(gateway.ssl.SSLCertVerificationError):
            gateway.discover(ZONE)
        self.api.getresponse.side_effect = None
        self.api.getresponse.return_value.status = 302
        with self.assertRaisesRegex(gateway.InvalidGateway, "HTTP 302"):
            gateway.discover(ZONE)

    def test_foreign_missing_ambiguous_or_inactive(self):
        original = self.data
        for path, fields, value in [
            (ZONE_PATH, ["success"], False), (ZONE_PATH, ["result", "name"], "other.test"),
            (DROPLETS, ["droplets"], []), (DROPLETS, ["meta", "total"], 2),
            (DROPLETS, ["droplets", 0, "name"], "foreign-" + self.revision),
            (DROPLETS, ["droplets", 0, "tags"], [TAG, "shared"]),
            (DROPLETS, ["droplets", 0, "size_slug"], "larger"),
            (DROPLETS, ["droplets", 0, "status"], "off"),
            (DROPLETS, ["droplets", 0, "features"], ["backups"]),
            (DROPLETS, ["droplets", 0, "networks", "v4", 0, "ip_address"], "127.0.0.1"),
            (f"/v2/tags/{TAG}", ["tag", "resources", "droplets", "count"], 2),
            (f"/v2/tags/{TAG}", ["tag", "resources", "count"], 2),
            (FIREWALLS, ["links"], {"pages": {"next": "page"}}),
            (FIREWALLS, ["firewalls", 0, "tags"], ["foreign"]),
            (FIREWALLS, ["firewalls", 0, "droplet_ids"], [42]),
            (FIREWALLS, ["firewalls", 0, "status"], "waiting"),
            (A, ["result"], []), (A, ["result_info", "total_count"], 2),
            (A, ["result", 0, "content"], "192.0.2.1"), (A, ["result", 0, "proxied"], True),
            (A, ["result", 0, "comment"], "foreign"), (TXT, ["result", 0, "type"], "A"),
            (TXT, ["result", 0, "comment"], "foreign"), (TXT, ["result", 0, "content"], '"stale"'),
        ]:
            with self.subTest(path=path, fields=fields):
                self.data = deepcopy(original)
                target = self.data[path]
                for key in fields[:-1]:
                    target = target[key]
                target[fields[-1]] = value
                with self.assertRaises(gateway.InvalidGateway):
                    gateway.discover(ZONE)
        self.connect.assert_not_called()

    def test_ambiguous_ownership(self):
        for path, key in [(DROPLETS, "droplets"), (FIREWALLS, "firewalls"),
                          (A, "result"), (TXT, "result")]:
            with self.subTest(path=path), self.assertRaises(gateway.InvalidGateway):
                self.data = inventory(self.revision)
                self.data[path][key] *= 2
                if key != "result":
                    self.data[path]["meta"]["total"] = 2
                gateway.discover(ZONE)
        self.connect.assert_not_called()

    def test_untrusted_inputs(self):
        for update in [
            {"name": "bad/name"}, {"hostname": "tcp.other.test"}, {"hostname": "a;id.example.test"},
            {"listeners": []}, {"listeners": [{"port": 1024 + i} for i in range(33)]},
            {"listeners": [{"port": 5432}, {"port": 5432, "starttls": "postgres"}]},
            {"listeners": [{"port": 5432, "starttls": "other"}]},
            *[{"listeners": [{"port": p}]} for p in (22, 65536, 5432.1, "5432", False)],
        ]:
            with self.subTest(update=update), self.assertRaises(gateway.InvalidGateway):
                edge = dict(self.config, gateway=dict(self.config["gateway"], **update))
                Path("hosting.json").write_text(json.dumps({"edge": edge}))
                gateway.discover(ZONE)
        with self.assertRaises(gateway.InvalidGateway):
            gateway.discover("../zones")
        self.api.request.assert_not_called()

    def test_only_one_verified_binary(self):
        other = self.binary(b"changed")
        with self.assertRaises(gateway.InvalidGateway):
            gateway.discover(ZONE)
        other.unlink()
        self.asset.write_bytes(b"tampered")
        with self.assertRaises(gateway.InvalidGateway):
            gateway.discover(ZONE)
        self.asset.unlink()
        with self.assertRaises(gateway.InvalidGateway):
            gateway.discover(ZONE)
        self.asset.symlink_to(Path("hosting.json").resolve())
        with self.assertRaises(gateway.InvalidGateway):
            gateway.discover(ZONE)
        self.api.request.assert_not_called()

    def test_hardening(self):
        script = (ROOT / "cloud-init.sh").read_text()
        self.assertLess(len(script.encode()), 64000)
        for directive in (
            "SystemMaxUse=64M", "RuntimeMaxUse=32M", "MaxRetentionSec=14day",
            'Unattended-Upgrade::Remove-Unused-Kernel-Packages "true"',
            'Unattended-Upgrade::Automatic-Reboot "true"', "apt-get clean", "kernel.panic = 10",
            "MemoryMax=320M", "DynamicUser=yes", "ProtectSystem=strict", "NoNewPrivileges=yes",
            "IPAddressDeny=link-local", "LimitCORE=0", "disable --now ssh.socket ssh.service",
            "systemctl enable --now certbot.timer",
        ):
            self.assertIn(directive, script)
        self.assertLess(script.index("sha256sum -c -"), script.index("chmod 755 /opt/"))
        self.assertNotIn("TOKEN", script)
        subprocess.run(["bash", "-n"], input=script, text=True, check=True)

    def tofu(self, *args, expected=0):
        env = {"PATH": os.environ["PATH"], "HOME": os.environ["HOME"], "CHECKPOINT_DISABLE": "1"}
        result = subprocess.run(["tofu", *args, "-no-color"], text=True, env=env, timeout=60,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.assertEqual(result.returncode, expected, result.stdout)
        return result.stdout

    def test_import_only_plans(self):
        data = self.data

        class Fixture(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def do_GET(self):
                path = self.path.removesuffix("?include_shadow_metadata=false")
                if path not in data:
                    self.send_error(404, self.path)
                    return
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(json.dumps(data[path]).encode())

        server = self.enterContext(ThreadingHTTPServer(("127.0.0.1", 0), Fixture))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        self.addCleanup(server.shutdown)
        base = f"http://127.0.0.1:{server.server_port}/"
        for file in ["versions.tf", ".terraform.lock.hcl", "cloud-init.sh", "gateway.tf"]:
            shutil.copy(ROOT / file, file)
        Path("fixture_override.tf").write_text(f"""
terraform {{
  backend "local" {{}}
}}
provider "digitalocean" {{
  api_endpoint = "{base}"
  token = "fixture"
}}
provider "cloudflare" {{
  base_url = "{base}client/v4/"
  api_token = "{'x' * 40}"
}}
""")
        Path("main.tf").write_text("""
variable "zone_id" { type = string }
locals { edge = jsondecode(file("hosting.json")).edge }
""")
        self.tofu("init", "-input=false", "-lockfile=readonly",
                  f"-plugin-dir={ROOT / '.terraform/providers'}")
        self.tofu("validate")
        variables = Path("gateway.auto.tfvars.json")

        def plan_build(rebuilt):
            with redirect_stderr(io.StringIO()) as warnings:
                inputs = gateway.discover(ZONE)
            self.assertEqual("will not be installed" in warnings.getvalue(), rebuilt)
            variables.write_text(json.dumps(dict(inputs, zone_id=ZONE)))
            plan = self.tofu("plan", "-input=false")
            self.assertIn("5 to import, 0 to add, 0 to change, 0 to destroy", plan, plan)
            self.assertEqual("will not be installed" in " ".join(plan.split()), rebuilt, plan)
        plan_build(False)
        self.asset.unlink()
        rebuilt_asset = self.binary(b"recompiled")
        stale = self.tofu("plan", "-input=false", expected=1)
        self.assertIn("changed after discovery", stale)
        plan_build(True)

        # Even an API change between discovery and import cannot replace the Droplet.
        data["/v2/droplets/42"]["droplet"]["image"]["slug"] = "unexpected"
        self.assertIn("prevent_destroy", self.tofu("plan", "-input=false", expected=1))

        # OpenTofu's mock provider cannot import. Exercise the same resources
        # independently, only after testing all five real provider imports.
        self.data = inventory(self.revision)
        rebuilt_asset.unlink()
        self.binary(b"fixture")
        variables.write_text(json.dumps(dict(gateway.discover(ZONE), zone_id=ZONE)))
        source = Path("gateway.tf")
        source.write_text(source.read_text().split("\nimport {", 1)[0])
        shutil.copy(ROOT / "gateway.tftest.hcl", ".")
        self.tofu("test")


if __name__ == "__main__":
    unittest.main()
