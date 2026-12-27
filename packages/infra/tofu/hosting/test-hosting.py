"""Check deployment readback against stale, failed and mismatched releases."""

import copy
import runpy
from pathlib import Path

deployed = runpy.run_path(str(Path(__file__).with_name("verify.py")))["deployed"]
target = {"service_id": "web", "environment_id": "production"}
image = "docker.io/user/web:expected"
deployment = {"id": "new", "status": "SUCCESS", "meta": {"image": image}}
instance = {
    "serviceId": "web",
    "environmentId": "production",
    "source": {"image": image},
    "latestDeployment": deployment,
    "activeDeployments": [dict(deployment, meta={"image": image})],
}
assert deployed(instance, target, image)
for path, value in [
    (("source", "image"), "old"),
    (("activeDeployments",), []),
    (("activeDeployments", 0, "id"), "old"),
    (("activeDeployments", 0, "meta", "image"), "old"),
    (("latestDeployment", "meta", "image"), "old"),
    (("latestDeployment", "status"), "DEPLOYING"),
    (("latestDeployment",), None),
]:
    bad = copy.deepcopy(instance)
    node = bad
    for key in path[:-1]:
        node = node[key]
    node[path[-1]] = value
    assert not deployed(bad, target, image)
for bad in [
    dict(instance, environmentId="staging"),
    dict(instance, serviceId="other"),
    dict(instance, latestDeployment=dict(deployment, status="FAILED")),
]:
    try:
        deployed(bad, target, image)
    except ValueError:
        continue
    raise AssertionError("Invalid release was not rejected")
print("Deployment readback tests passed.")

import json
import tempfile
import unittest
from unittest.mock import patch

from manifest import matrix
from verify import answers, targets, check_answer, check_endpoint


class ContractTests(unittest.TestCase):
    def test_build_paths_and_port(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "Dockerfile").touch()
            service = {"build": {}, "port": 8000, "env": {"PORT": "8000"}}
            path = root / "hosting.json"

            def write(values):
                path.write_text(json.dumps({"services": {"web": values}}))

            write(service)
            self.assertEqual(matrix(root, False), [
                {"name": "web", "context": ".", "dockerfile": "./Dockerfile"}])
            (root / "outside").symlink_to(root.parent)
            for invalid in [dict(service, port=8080), dict(service, secrets=["PORT"]),
                            dict(service, build={"context": "outside"}),
                            dict(service, aliases=["other"])]:
                write(invalid)
                with self.assertRaises(ValueError):
                    matrix(root, False)
            path.write_text('{"services": {}, "services": {}}')
            with self.assertRaises(ValueError):
                matrix(root, True)

    def test_disabled_is_validation_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "Dockerfile").touch()
            service = {"build": {}, "port": 8000, "env": {"PORT": "8000"}}
            (root / "hosting.json").write_text(json.dumps({
                "disabled": True, "services": {"worker": service}}))
            self.assertEqual(matrix(root, True)[0]["name"], "worker")
            with self.assertRaisesRegex(ValueError, "validation-only"):
                matrix(root, False)

    def test_exact_project_bindings(self):
        host = "web.example.test"
        domain = dict(domain=host, id="domain", environmentId="prod", serviceId="service",
                      projectId="project", targetPort=8080, status={"verified": True})
        credential = dict(project_id="project", environment_id="prod",
                          service_id="service", domain_id="domain")
        manifest = {"services": {"web": {"port": 8080, "hostname": host}}}
        row = dict(type="graphql_query", mode="data", name="binding", index="web")
        plan = dict(prior_state={"values": {"root_module": {"resources": [row]}}}, resource_changes=[])

        def change(domains):
            data = {"serviceInstance": dict(serviceName="web", serviceId="service", environmentId="prod",
                                             domains={"customDomains": domains})}
            row["values"] = {"query_response": json.dumps({"data": data})}

        for domains in [[], [domain, domain], [dict(domain, id="wrong")], [dict(domain, targetPort=80)],
                        [dict(domain, status={"verified": False})], [dict(domain, projectId="other")],
                        [dict(domain, domain="other.example.test")]]:
            change(domains)
            with self.assertRaises(ValueError):
                targets(plan, manifest, credential)
        change([domain])
        self.assertEqual(targets(plan, manifest, credential)[0][-1], domain)
        del manifest["services"]["web"]["hostname"]
        self.assertEqual(targets(plan, manifest, credential)[0][-1], domain)
        multi = dict(project_id="project", environment_id="prod", services={
            "web": {"service_id": "service", "domain_id": "domain"}})
        self.assertEqual(targets(plan, manifest, multi)[0][-1], domain)
        plan["resource_changes"] = [{"mode": "data"}]
        with self.assertRaises(ValueError):
            targets(plan, manifest, credential)

    def test_exact_public_dns(self):
        record = dict(recordType="DNS_RECORD_TYPE_CNAME", purpose="DNS_RECORD_PURPOSE_TRAFFIC_ROUTE",
                      requiredValue="service.up.railway.app")
        status = dict(dnsRecords=[record], verificationDnsHost="_railway-verify.web",
                      verificationToken="fixture")
        domain = dict(domain="web.example.test", status=status)
        self.assertEqual(answers(domain), [
            ("web.example.test", "CNAME", "service.up.railway.app."),
            ("_railway-verify.web.example.test", "TXT", '"fixture"')])
        for changed in [dict(status, verificationDnsHost="_railway-verify.other"),
                        dict(status, verificationToken=""), dict(status, dnsRecords=[record, record]),
                        dict(status, dnsRecords=[dict(record, requiredValue="foreign.test")])]:
            with self.assertRaises(ValueError):
                answers(dict(domain, status=changed))

    @patch("verify.time.sleep")
    @patch("verify.subprocess.run")
    @patch("verify.http.client.HTTPSConnection")
    def test_wrong_dns_and_redirects_fail(self, connection, run, sleep):
        run.return_value.returncode = 0
        run.return_value.stdout = "different"
        with self.assertRaises(SystemExit):
            check_answer("web.example.test", "TXT", "expected")
        connection.return_value.getresponse.return_value.status = 301
        with self.assertRaises(SystemExit):
            check_endpoint("web.example.test", "/")


if __name__ == "__main__":
    unittest.main()
