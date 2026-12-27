"""Fail closed on any operation beyond adoption, staging and an exact promotion."""
import json
import os
from pathlib import Path
import re
import sys


class UnsafePlan(Exception):
    pass


def require(condition, detail):
    if not condition:
        raise UnsafePlan(detail)


def identities(edge, inventory, gateway):
    return {
        "cloudflare_worker.site": inventory["worker"],
        "cloudflare_workers_route.wildcard": inventory["route"],
        "cloudflare_dns_record.wildcard": inventory["wildcard"],
        "digitalocean_droplet.gateway": gateway["droplet_id"],
        "digitalocean_tag.gateway": gateway["tag"],
        "digitalocean_firewall.gateway": gateway["firewall_id"],
        "cloudflare_dns_record.gateway": gateway["record_id"],
        "cloudflare_dns_record.gateway_owner": gateway["owner_id"],
        **{f'cloudflare_r2_bucket.storage["{name}"]': bucket for name, bucket in edge["storage"].items()},
        **{f'cloudflare_workers_custom_domain.public["{host}"]': key for host, key in inventory["domains"].items()},
    }


def review(plan, phase, edge, account, revision, inventory, gateway, target):
    require(phase in ("stage", "promote", "verify") and not plan["errored"]
            and plan["format_version"] == "1.2", "Invalid phase or plan")
    for check in plan["checks"]:
        if check["address"]["to_display"] == "check.gateway_build" and check["status"] == "fail":
            require(gateway["revision"] != gateway["build_revision"], "Unexpected gateway warning")
        else:
            require(check["status"] == "pass", "Unresolved plan check")
    variables = {k: v["value"] for k, v in plan["variables"].items()}
    require(variables["account_id"] == account and variables["revision"] == revision
            and variables["gateway_inventory"] == gateway and variables["inventory"] == inventory
            and variables["zone_id"] == gateway["zone_id"] and variables.get("target_version") == target,
            "Operator inputs changed")
    expected = identities(edge, inventory, gateway)
    candidate = f'cloudflare_worker_version.candidate["{revision}"]'
    deployment = "cloudflare_workers_deployment.live"
    managed = set(expected) | {candidate, deployment}
    seen = set()
    for row in plan["resource_changes"]:
        address, change = row["address"], row["change"]
        before, after, actions = change["before"], change["after"], change["actions"]
        require(row["mode"] == "managed" and not row.get("previous_address") and address not in seen,
                "Unrecognized scope, move or duplicate")
        seen.add(address)
        if change.get("importing"):
            require(phase == "stage" and actions == ["no-op"] and address != candidate,
                    "Only unchanged live resources may be adopted for " + row["type"])
        if address in expected:
            require(actions == ["no-op"] and str(before["id"]) == str(expected[address]),
                    "Refusing to alter or rebind " + row["type"])
        elif address == deployment:
            desired = target or inventory["version"]
            require(before["id"] == inventory["deployment"] and before["account_id"] == account
                    and before["script_name"] == edge["name"] and after["script_name"] == edge["name"]
                    and after["account_id"] == account and not after.get("force")
                    and before["versions"] == [{"percentage": 100, "version_id": inventory["version"]}]
                    and after["versions"] == [{"percentage": 100, "version_id": desired}],
                    "Serving deployment or destination mismatch")
            require(actions == (["create", "delete"] if phase == "promote" and target != inventory["version"]
                                else ["no-op"]), "Unexpected traffic operation")
        elif address == candidate:
            require(after["account_id"] == account and after["worker_id"] == inventory["worker"]
                    and after["deploy"] is False and not after.get("migrations")
                    and after["annotations"]["workers_tag"] == revision,
                    "Candidate must be undeployed, migration-free and bound to this revision")
            if phase == "stage" and actions == ["create"]:
                require(before is None and all(b.get("version_id") == inventory["version"]
                        for b in after["bindings"] if b["type"] == "inherit"),
                        "Incorrect source version for inherited settings")
            else:
                require(actions == ["no-op"] and (target is None or before["id"] == target),
                        "Candidate changed after verification")
        else:
            # In the pinned provider Delete for immutable versions is a no-op.
            # This drops only the old candidate reference from state.
            require(phase == "stage" and actions == ["delete"] and not change.get("importing")
                    and re.fullmatch(r'cloudflare_worker_version\.candidate\["[0-9a-f]{40}"\]', address)
                    and before["account_id"] == account and before["worker_id"] == inventory["worker"]
                    and before["id"] == inventory["version"], "Unexpected resource or retirement")
    require(managed <= seen, "Incomplete adoption or release plan")
    for row in plan.get("resource_drift", []):
        require(row["address"] in seen and row["change"]["actions"] == ["update"]
                and row["change"]["before"]["id"] == row["change"]["after"]["id"],
                "Missing or replaced resource")
    require((phase == "promote") == bool(target), "Unexpected promotion input")
    if phase == "verify":
        require(all(row["change"]["actions"] == ["no-op"] for row in plan["resource_changes"]),
                "Release did not converge")


if __name__ == "__main__":
    try:
        edge = json.loads(Path("hosting.json").read_bytes())["edge"]
        inventory = json.loads(Path("edge.auto.tfvars.json").read_bytes())["inventory"]
        gateway = json.loads(Path("gateway.auto.tfvars.json").read_bytes())["gateway_inventory"]
        review(json.load(sys.stdin), sys.argv[1], edge, os.environ["TF_VAR_account_id"],
               os.environ["TF_VAR_revision"], inventory, gateway, os.environ.get("TF_VAR_target_version"))
        print("Checked edge plan for", sys.argv[1])
    except UnsafePlan as error:
        sys.exit(str(error))
    except Exception as error:
        sys.exit(f"Unrecognized plan ({type(error).__name__})")
