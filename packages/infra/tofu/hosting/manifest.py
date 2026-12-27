"""Prepare a build matrix from the validated manifest, without executing app code."""
import json
import os
from pathlib import Path
import sys


def unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("Duplicate manifest field")
    return result


def validate_edge(edge):
    zone = edge["zone"]
    hosts = [*edge["domains"], edge["gateway"]["hostname"]]
    if (len(set(hosts)) != len(hosts) or edge["domains"][0] != zone
            or any(not host.endswith("." + zone) for host in hosts[1:])):
        raise ValueError("Use distinct hostnames in the same zone, apex first")
    variables = [edge["assets"]["binding"], edge["revision_variable"], *edge["preserve"],
                 *edge["objects"], *edge["storage"], *edge["limits"], *edge["env"]]
    if len(set(variables)) != len(variables):
        raise ValueError("Edge binding names must be unique")
    if len(set(edge["objects"].values())) != len(edge["objects"]):
        raise ValueError("Object bindings must have distinct classes")
    for values in [[l["namespace"] for l in edge["limits"].values()],
                   [l["port"] for l in edge["gateway"]["listeners"]]]:
        if len(set(values)) != len(values):
            raise ValueError("Duplicate namespace or listener")


def matrix(root, validate_only):
    root = root.resolve(strict=True)
    manifest = root / "hosting.json"
    if manifest.is_symlink():
        raise ValueError("Use a regular hosting.json file")
    data = json.loads(manifest.read_bytes(), object_pairs_hook=unique)
    if data.get("disabled", False) is not False and not validate_only:
        raise ValueError("Disabled hosting is validation-only")
    if "edge" in data:
        validate_edge(data["edge"])
        return []
    services = data["services"]
    builds = []
    for name, service in services.items():
        if service["env"]["PORT"] != str(service["port"]):
            raise ValueError("PORT must match the declared service port")
        if "aliases" in service:
            raise ValueError("Only one verified hostname is supported per service")
        if set(service.get("secrets", ())).intersection(service["env"]):
            raise ValueError("Public configuration must not shadow a secret")
        build = service["build"]
        context = build.get("context", ".")
        dockerfile = build.get("dockerfile", "./Dockerfile")
        if not validate_only:
            for path, check in [(context, Path.is_dir), (dockerfile, Path.is_file)]:
                actual = (root / path).resolve(strict=True)
                if not actual.is_relative_to(root) or not check(actual):
                    raise ValueError("Build files must be inside the project")
        builds.append({"name": name, "context": context, "dockerfile": dockerfile})
    return builds


if __name__ == "__main__":
    print(json.dumps(matrix(Path(sys.argv[1]), os.environ["VALIDATE_ONLY"] == "true"),
                     separators=(",", ":")))
