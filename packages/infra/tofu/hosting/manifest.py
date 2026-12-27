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


def matrix(root, validate_only):
    root = root.resolve(strict=True)
    manifest = root / "hosting.json"
    if manifest.is_symlink():
        raise ValueError("Use a regular hosting.json file")
    services = json.loads(manifest.read_bytes(), object_pairs_hook=unique)["services"]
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
