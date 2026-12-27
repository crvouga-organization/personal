"""Read-only identity and release checks. Never log provider responses or bindings."""
import base64
import hashlib
from http.client import HTTPSConnection
import json
import os
from pathlib import Path
import re
import sys
from urllib.parse import quote


class Refused(Exception):
    pass


def require(ok, message):
    if not ok:
        raise Refused(message)


def one(items, message):
    require(len(items) == 1, message)
    return items[0]


def api(path):
    connection = HTTPSConnection("api.cloudflare.com", timeout=25)
    try:
        connection.request("GET", "/client/v4" + path, headers={
            "Authorization": "Bearer " + os.environ["CLOUDFLARE_API_TOKEN"]})
        response = connection.getresponse()
        require(response.status == 200, f"Edge inventory returned HTTP {response.status}")
        body = json.load(response)
        require(body["success"] is True, "Edge inventory unavailable")
        return body["result"]
    finally:
        connection.close()


def check_build():
    build = Path("build")
    require(not build.is_symlink() and set(build.iterdir()) == {build / "modules", build / "assets"},
            "Expected a modules and assets artifact")
    files = []
    for path in build.rglob("*"):
        require(not path.is_symlink(), "No symbolic links in edge artifacts")
        if path.is_dir():
            continue
        require(path.is_file() and path.stat().st_size <= 25 * 1024 * 1024, "Invalid or oversized asset")
        if path.is_relative_to(build / "modules"):
            require(re.fullmatch(r"[A-Za-z0-9_./-]+\.js", path.relative_to(build / "modules").as_posix()),
                    "Expected ES modules")
        else:
            files.append(path)
    require(len(files) <= 20000, "Static file count exceeds service limits")
    for path in ("modules/index.js", "assets/_headers", "assets/_redirects"):
        require((build / path).is_file(), "Missing edge build output")


def check_limits(policies):
    for product in ("workers", "durable_objects"):
        require(any(item.get("enabled") is True and item.get("product_id") == product
                    and item.get("action") == "usage_block" and type(item.get("threshold_cents")) is int
                    and 0 < item["threshold_cents"] < 2**53 for item in policies),
                "Missing an enabled spending limit for " + product)


def bindings(edge, version, revision=None):
    items = version["bindings"]
    rows = {item["name"]: item for item in items}
    require(len(rows) == len(items), "Duplicate bindings")
    expected = {edge["assets"]["binding"]: {"type": "assets"}}
    for key, value in edge["limits"].items():
        expected[key] = {"type": "ratelimit", "namespace_id": value["namespace"],
                         "simple": {"limit": value["requests"], "period": value["seconds"]}}
    for key, value in edge["storage"].items():
        expected[key] = {"type": "r2_bucket", "bucket_name": value}
    for key, value in edge["objects"].items():
        expected[key] = {"type": "durable_object_namespace", "class_name": value,
                         "namespace_id": rows[key]["namespace_id"]}
        require(rows[key]["namespace_id"], "Missing durable namespace")
    for key, value in edge["env"].items():
        expected[key] = {"type": "plain_text", "text": value}
    key = edge["revision_variable"]
    expected[key] = {"type": "plain_text", "text": revision or rows[key]["text"]}
    for key in edge["preserve"]:
        require(rows[key]["type"] in ("secret_text", "plain_text") and
                (rows[key]["type"] == "secret_text" or rows[key].get("text")), "Missing inherited value")
        expected[key] = rows[key]
    require(rows == {key: dict(value, name=key) for key, value in expected.items()},
            "Bindings have changed. Review the existing environment, rate limits and storage.")
    return {key: rows[key] for key in [*edge["objects"], *edge["preserve"]]}


def check_version(edge, version, revision=None):
    config = version["assets"]["config"]
    require(version["main_module"] == "index.js" and version["limits"]["cpu_ms"] == edge["cpu_ms"]
            and version["compatibility_date"] == edge["compatibility_date"]
            and not version.get("compatibility_flags") and config["run_worker_first"] == edge["assets"]["routes"]
            and config["html_handling"] == "auto-trailing-slash" and config["not_found_handling"] == "404-page"
            and config.get("base_path", "/") == "/", "Unexpected runtime, limits or asset routes")
    return bindings(edge, version, revision)


def active(base, edge):
    deployment = api(f"{base}/workers/scripts/{edge['name']}/deployments")["deployments"][0]
    target = one(deployment["versions"], "Refusing to interrupt a split rollout")
    require(target["percentage"] == 100, "Expected one serving version")
    return deployment["id"], target["version_id"]


def discover(edge, account):
    require(re.fullmatch("[0-9a-f]{32}", account), "Invalid application account")
    zone = edge["zone"]
    zone_row = one(api(f"/zones?name={zone}&status=active"), "Expected one active zone")
    require(zone_row["account"]["id"] == account and zone_row["name"] == zone, "Zone owner mismatch")
    zone_id = zone_row["id"]
    base = "/accounts/" + account
    check_limits(api(base + "/billing/spend-policies"))
    name = edge["name"]
    worker = api(f"{base}/workers/workers/{name}")
    require(worker["name"] == name and not worker["observability"]["enabled"]
            and worker["subdomain"]["enabled"] and not worker["logpush"], "Unexpected Worker settings")
    deployment, current = active(base, edge)
    version = api(f"{base}/workers/workers/{name}/versions/{current}")
    check_version(edge, version)
    domains = api(base + "/workers/domains?zone_name=" + zone)
    found = {}
    for host in edge["domains"]:
        item = one([d for d in domains if d["hostname"] == host], "Missing or ambiguous domain")
        require(item["service"] == name and item["zone_id"] == zone_id and item["environment"] == "production"
                and item.get("enabled", True), "Domain belongs to another service")
        found[host] = item["id"]
    wildcard = "*." + zone
    route = one([r for r in api(f"/zones/{zone_id}/workers/routes") if r["pattern"] == wildcard + "/*"],
                "Expected one wildcard route")
    require(route["script"] == name, "Unexpected wildcard destination")
    record = one(api(f"/zones/{zone_id}/dns_records?name={quote(wildcard)}"), "Expected wildcard DNS")
    require(record["name"] == wildcard and record["proxied"] and record["type"] == "AAAA"
            and record["content"] == "100::" and record["ttl"] == 1, "Unexpected wildcard DNS")
    return {"zone_id": zone_id, "inventory": {
        "domains": found, "worker": worker["id"], "deployment": deployment, "version": current,
        "route": route["id"], "wildcard": record["id"], "comment": record.get("comment")}}


def verify_candidate(edge, base, inventory, candidate, revision):
    url = f"{base}/workers/workers/{edge['name']}/versions/"
    before = api(url + inventory["version"])
    after = api(url + candidate + "?include=modules")
    require(after["id"] == candidate and after["annotations"]["workers/tag"] == revision,
            "Unexpected candidate version")
    require(check_version(edge, after, revision) == check_version(edge, before),
            "Persistent identities or inherited settings changed")
    require(not after.get("migrations") and after.get("migration_tag") in (None, before.get("migration_tag")),
            "Storage migration refused")
    paths = {str(p.relative_to("build/modules")): p for p in Path("build/modules").rglob("*.js")}
    paths.update({name: Path("build", name) for name in ("_headers", "_redirects")})
    require(len(after["modules"]) == len(paths), "Unexpected module count")
    for entry in after["modules"]:
        data = base64.b64decode(entry["content_base64"], validate=True)
        require(paths.pop(entry["name"]).read_bytes() == data, "Published module mismatch")
    require(active(base, edge) == (inventory["deployment"], inventory["version"]),
            "Traffic changed during staging")


def verify_asset(edge, digest):
    connection = HTTPSConnection(edge["domains"][0], timeout=20)
    try:
        connection.request("GET", f"/tcp/{digest}.bin")
        response = connection.getresponse()
        require(response.status == 200 and hashlib.file_digest(response, "sha256").hexdigest() == digest,
                "Public gateway binary does not match the staged artifact")
    finally:
        connection.close()


if __name__ == "__main__":
    try:
        doc = json.loads(Path("hosting.json").read_bytes())
        require("disabled" not in doc and "services" not in doc, "Disabled or ambiguous manifest")
        edge = doc["edge"]
        account = os.environ["TF_VAR_account_id"]
        base = "/accounts/" + account
        if sys.argv[1] in ("discover", "inventory"):
            if sys.argv[1] == "discover":
                check_build()
            print(json.dumps(discover(edge, account)))
        else:
            inventory = json.loads(Path("edge.auto.tfvars.json").read_bytes())["inventory"]
            candidate = sys.argv[2]
            require(re.fullmatch("[0-9a-f-]{36}", candidate), "Expected a version UUID")
            if sys.argv[1] == "stage":
                verify_candidate(edge, base, inventory, candidate, os.environ["TF_VAR_revision"])
            elif sys.argv[1] == "live":
                require(discover(edge, account)["inventory"]["version"] == candidate, "Unexpected active version")
                verify_asset(edge, json.loads(Path("gateway.auto.tfvars.json").read_bytes())["gateway_inventory"]["sha256"])
            else:
                raise Refused("Unknown check")
    except Refused as error:
        sys.exit(str(error))
    except Exception as error:
        sys.exit(f"Could not verify edge release ({type(error).__name__})")
