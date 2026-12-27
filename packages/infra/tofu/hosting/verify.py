"""Confirm the active image before probing the site. Never print Railway metadata."""

import http.client
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time


QUERY = """query Verify($sid: String!, $eid: String!) {
  serviceInstance(serviceId: $sid, environmentId: $eid) {
    serviceId environmentId source { image }
    latestDeployment { id status meta }
    activeDeployments { id status meta }
  }
}"""


def deployed(instance, target, image):
    if (instance["serviceId"] != target["service_id"] or
            instance["environmentId"] != target["environment_id"]):
        raise ValueError("Unexpected service")
    latest = instance.get("latestDeployment")
    if not latest or (latest.get("meta") or {}).get("image") != image:
        return False
    if latest["status"] in {"FAILED", "CRASHED", "REMOVED", "SKIPPED"}:
        raise ValueError("Unsuccessful deployment")
    return (
        (instance.get("source") or {}).get("image") == image
        and latest["status"] == "SUCCESS"
        and any(
            item["id"] == latest["id"] and item["status"] == "SUCCESS"
            and (item.get("meta") or {}).get("image") == image
            for item in instance["activeDeployments"]
        )
    )


def verify_service(target, image):
    payload = json.dumps({"query": QUERY, "variables": {
        "sid": target["service_id"], "eid": target["environment_id"]
    }})
    for attempt in range(30):
        if attempt:
            time.sleep(10)
        conn = http.client.HTTPSConnection("backboard.railway.app", timeout=15)
        try:
            conn.request("POST", "/graphql/v2", payload, {
                "Content-Type": "application/json",
                "Project-Access-Token": target["token"],
            })
            res = conn.getresponse()
            if res.status in {502, 503, 504}:
                continue
            if res.status != 200:
                sys.exit(f"Railway verification stopped at HTTP {res.status}.")
            data = json.load(res)
            if data.get("errors"):
                sys.exit("Railway could not verify the deployment.")
            if deployed(data["data"]["serviceInstance"], target, image):
                print("The expected revision is active on Railway.")
                return
        finally:
            conn.close()
    sys.exit("The expected revision did not become active.")


def targets(plan, manifest, credential):
    """Only probe domains returned for the approved service and domain IDs."""
    services = manifest["services"]
    bindings = credential.get("services")
    if bindings is None:
        if len(services) != 1:
            raise ValueError("Expected one service")
        bindings = {next(iter(services)): credential}
    if not bindings or services.keys() != bindings.keys():
        raise ValueError("Unexpected service list")

    resources = plan["prior_state"]["values"]["root_module"]["resources"]
    reads = [item for item in resources if item["type"] == "graphql_query"
             and item["mode"] == "data" and item["name"] == "binding"]
    if len(reads) != len(services) or {r["index"] for r in reads} != services.keys():
        raise ValueError("Binding must be known during plan")
    if any(item["mode"] == "data" for item in plan["resource_changes"]):
        raise ValueError("Deferred data lookup")
    result = []
    for item in reads:
        name = item["index"]
        service = services[name]
        bound = bindings[name]
        payload = json.loads(item["values"]["query_response"])
        if payload.get("errors"):
            raise ValueError("Failed binding lookup")
        instance = payload["data"]["serviceInstance"]
        domain, = instance["domains"]["customDomains"]
        host = domain["domain"]
        if (not re.fullmatch(r"([a-z0-9][a-z0-9-]*\.)+[a-z]{2,63}", host)
                or host != service.get("hostname", host)
                or instance["serviceName"] != name
                or instance["environmentId"] != credential["environment_id"]
                or instance["serviceId"] != bound["service_id"]
                or domain["id"] != bound["domain_id"]
                or domain["serviceId"] != bound["service_id"]
                or domain["projectId"] != credential["project_id"]
                or domain["environmentId"] != credential["environment_id"]
                or domain["targetPort"] != service["port"]
                or domain["status"]["verified"] is not True):
            raise ValueError("Service or domain mismatch")
        result.append((name, service, bound, domain))
    return result


def answers(domain):
    status = domain["status"]
    cname, = [record["requiredValue"] for record in status["dnsRecords"]
              if record["recordType"] == "DNS_RECORD_TYPE_CNAME"
              and record["purpose"] == "DNS_RECORD_PURPOSE_TRAFFIC_ROUTE"]
    label = status["verificationDnsHost"]
    proof = status["verificationToken"]
    hostname = domain["domain"]
    fqdn = "_railway-verify." + hostname
    if (not label.startswith("_railway-verify.") or not (fqdn + ".").startswith(label + ".")
            or not proof or not re.fullmatch(r"[a-z0-9-]+\.up\.railway\.app", cname)):
        raise ValueError("Missing routing proof")
    return [(hostname, "CNAME", cname + "."), (fqdn, "TXT", f'"{proof}"')]


def check_answer(host, kind, expected):
    for attempt in range(3):
        if attempt:
            time.sleep(3)
        result = subprocess.run(
            ["dig", "+short", "+time=5", "+tries=1", host + ".", kind],
            text=True, capture_output=True, timeout=10, check=False)
        if result.returncode == 0 and result.stdout.strip() == expected:
            return
    sys.exit(f"Unexpected {kind} answer for {host}")


def check_endpoint(host, path):
    for attempt in range(30):
        if attempt:
            time.sleep(10)
        connection = http.client.HTTPSConnection(host, timeout=20)
        try:
            connection.request("GET", path)
            if connection.getresponse().status == 200:
                return
        except (OSError, http.client.HTTPException):
            pass
        finally:
            connection.close()
    sys.exit(f"HTTPS readiness failed for {host}")


def main(mode):
    credential = json.loads(os.environ["TF_VAR_credential"])
    manifest = json.loads(Path("hosting.json").read_bytes())
    services = targets(json.load(sys.stdin), manifest, credential)
    for name, service, bound, domain in services:
        if mode == "dns":
            for answer in answers(domain):
                check_answer(*answer)
        elif mode == "deployment":
            owner = os.environ["TF_VAR_image_owner"]
            repo = os.environ["TF_VAR_repository"].split("/")[-1]
            image = f"docker.io/{owner}/{repo}-{name}:{os.environ['TF_VAR_image_tag']}"
            verify_service(dict(credential, service_id=bound["service_id"]), image)
            check_endpoint(domain["domain"], service.get("health_path", "/"))
        else:
            raise ValueError("Unknown verification step")
        print(f"Verified {mode} for {name}.")


if __name__ == "__main__":
    try:
        main(sys.argv[1])
    except (IndexError, KeyError, TypeError, ValueError, AttributeError, OSError,
            http.client.HTTPException, subprocess.SubprocessError):
        sys.exit("Unable to verify the approved release. Check bindings and provider status.")
