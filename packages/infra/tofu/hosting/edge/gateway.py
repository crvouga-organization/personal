"""Read and verify the existing gateway before an import-only edge plan."""

import hashlib
from http.client import HTTPSConnection, HTTPException
from ipaddress import IPv4Address
import json
import os
from pathlib import Path
import re
import socket
import ssl
import sys


SIZE = "s-1vcpu-512mb-10gb"
IMAGE = "ubuntu-24-04-x64"
REGIONS = {"nyc3", "nyc1", "nyc2", "atl1", "tor1", "sfo3"}
ID = r"[a-f0-9]{32}"
LABEL = r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"


class InvalidGateway(Exception):
    pass


def require(valid, message):
    if not valid:
        raise InvalidGateway(message)


def one(items, label):
    require(isinstance(items, list) and len(items) == 1, f"Expected exactly one {label}")
    return items[0]


def unique_fields(pairs):
    fields = dict(pairs)
    require(len(fields) == len(pairs), "Duplicate JSON field")
    return fields


def read_configuration():
    manifest = Path("hosting.json")
    require(manifest.is_file() and not manifest.is_symlink(), "Expected a regular hosting.json")
    document = json.loads(manifest.read_bytes(), object_pairs_hook=unique_fields)
    require("disabled" not in document and "services" not in document,
            "Expected an enabled edge manifest")
    edge = document["edge"]
    gateway = edge["gateway"]
    zone, host = edge["zone"], gateway["hostname"]
    require(re.fullmatch(r"[a-z](?:[a-z0-9-]{0,44}[a-z0-9])?", gateway["name"]),
            "Invalid gateway name")
    require(all(len(name) <= 253 and re.fullmatch(rf"({LABEL}\.)+[a-z]{{2,63}}", name)
                for name in (zone, host)) and
            host == host.split(".")[0] + "." + zone and host not in edge["domains"] and
            edge["domains"][0] == zone, "Invalid gateway or asset host")
    listeners = gateway["listeners"]
    require(isinstance(listeners, list) and 1 <= len(listeners) <= 32, "Invalid listener count")
    ports = set()
    for listener in listeners:
        port = listener["port"]
        require(type(port) is int and 1024 <= port <= 65535 and port not in ports and
                not set(listener) - {"port", "starttls"} and
                ("starttls" not in listener or listener["starttls"] == "postgres"),
                "Invalid gateway listener")
        ports.add(port)
    return edge


def release(edge):
    directory = Path("build/assets/tcp")
    require(all(not path.is_symlink() for path in [directory, *directory.parents]),
            "Unexpected link in gateway assets")
    asset = one(list(directory.glob("*.bin")), "gateway binary")
    require(asset.is_file() and not asset.is_symlink() and asset.stat().st_size > 0 and
            re.fullmatch(r"[0-9a-f]{64}\.bin", asset.name), "Invalid gateway binary")
    with asset.open("rb") as binary:
        digest = hashlib.file_digest(binary, "sha256").hexdigest()
    require(digest == asset.stem, "Gateway binary digest mismatch")

    # Preserve the byte order and compact JSON used for the original release name.
    script = Path(__file__).with_name("cloud-init.sh").read_text()
    script = script.replace("@SERVICE@", edge["gateway"]["name"].removesuffix("-tcp"))
    script = script.replace("@HOST@", edge["gateway"]["hostname"])
    script = script.replace("@ORIGIN@", edge["domains"][0]).replace("@SHA@", digest)
    require(not re.search(r"@[A-Z]+@", script), "Unexpected bootstrap placeholder")
    require(len(script.encode()) < 64000, "Gateway metadata exceeds the size limit")
    machine = {"size": SIZE, "image": IMAGE, "user_data": script}
    revision = hashlib.sha256(json.dumps(machine, separators=(",", ":")).encode()).hexdigest()[:16]
    return {"sha256": digest, "bootstrap_sha256": hashlib.sha256(script.encode()).hexdigest(),
            "build_revision": revision}


def get(host, path, token):
    # Fixed API hosts, no redirects, no response bodies or credentials in diagnostics.
    require(os.environ.get(token), f"Missing {token}")
    connection = HTTPSConnection(host, timeout=20)
    try:
        connection.request("GET", path, headers={"Authorization": "Bearer " + os.environ[token]})
        response = connection.getresponse()
        require(response.status == 200, f"{host} returned HTTP {response.status}")
        return json.load(response, object_pairs_hook=unique_fields)
    finally:
        connection.close()


def ocean(path):
    return get("api.digitalocean.com", "/v2/" + path, "DIGITALOCEAN_TOKEN")


def listing(path, key):
    result = ocean(path)
    rows = result[key]
    require(not result.get("links", {}).get("pages", {}).get("next") and
            result["meta"]["total"] == len(rows), f"Incomplete {key} inventory")
    return rows


def droplet(name, tag):
    label = ocean("tags/" + tag)["tag"]
    require(label["name"] == tag and label["resources"]["count"] == 1 and
            label["resources"]["droplets"]["count"] == 1,
            "Expected a dedicated gateway tag")
    vm = one(listing(f"droplets?tag_name={tag}&per_page=200", "droplets"), "tagged Droplet")
    require(vm["tags"] == [tag] and re.fullmatch(rf"{name}-[0-9a-f]{{16}}", vm["name"]) and
            type(vm["id"]) is int and vm["id"] > 0, "Unrecognized gateway Droplet")
    require(vm["status"] == "active" and vm["locked"] is False and vm["size_slug"] == SIZE and
            vm["image"]["slug"] == IMAGE and vm["region"]["slug"] in REGIONS and
            not {"backups", "ipv6"}.intersection(vm["features"]) and not vm["volume_ids"],
            "Unexpected gateway size, image, region, features or status")
    address = one([n["ip_address"] for n in vm["networks"]["v4"] if n["type"] == "public"],
                  "public IPv4 address")
    ip = IPv4Address(address)
    require(ip.is_global and not ip.is_multicast and str(ip) == address, "Invalid gateway IPv4")
    return vm, address


def firewall(name, tag, vm_id):
    rules = listing("firewalls?per_page=200", "firewalls")
    match = one([f for f in rules if f["name"] == name or tag in f["tags"] or
                 vm_id in f["droplet_ids"]], "gateway firewall")
    require(match["name"] == name and match["tags"] == [tag] and not match["droplet_ids"] and
            match["status"] == "succeeded" and not match["pending_changes"] and
            re.fullmatch(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}", match["id"]),
            "Expected a dedicated active gateway firewall")
    return match["id"]


def cloudflare(path):
    data = get("api.cloudflare.com", "/client/v4/zones/" + path, "CLOUDFLARE_API_TOKEN")
    require(data["success"] is True, "Cloudflare rejected discovery")
    return data


def record(zone_id, name, kind, tag, content):
    data = cloudflare(f"{zone_id}/dns_records?name={name}")
    item = one(data["result"], f"gateway {kind} record")
    require(data["result_info"]["total_count"] == 1 and item["name"] == name and
            item["type"] == kind and item["comment"] == tag and item["content"] == content and
            item["ttl"] == 60 and item["proxied"] is False and re.fullmatch(ID, item["id"]),
            f"Unrecognized gateway {kind} record")
    return item["id"]


def verify_tls(address, host, listeners):
    context = ssl.create_default_context()
    for listener in listeners:
        with socket.create_connection((address, listener["port"]), timeout=12) as stream:
            if listener.get("starttls") == "postgres":
                # PostgreSQL SSLRequest. Never send authentication or application data.
                stream.sendall(bytes.fromhex("0000000804d2162f"))
                require(stream.recv(1) == b"S", "Gateway refused PostgreSQL TLS")
            with context.wrap_socket(stream, server_hostname=host):
                pass


def discover(zone_id):
    require(re.fullmatch(ID, zone_id), "Invalid zone ID")
    edge = read_configuration()
    build = release(edge)
    gateway = edge["gateway"]
    host, name = gateway["hostname"], gateway["name"]
    tag = "managed-by-" + name
    zone = cloudflare(zone_id)["result"]
    require(zone["id"] == zone_id and zone["name"] == edge["zone"] and zone["status"] == "active",
            "Gateway zone mismatch")
    vm, address = droplet(name, tag)
    revision = vm["name"][-16:]
    firewall_id = firewall(name, tag, vm["id"])
    record_id = record(zone_id, host, "A", tag, address)
    owner_id = record(zone_id, "_owner." + host, "TXT", tag, f'"{revision}"')
    require(record_id != owner_id, "Duplicate gateway record ID")
    verify_tls(address, host, gateway["listeners"])
    if build["build_revision"] != revision:
        print(f"Warning: keeping gateway {revision}. Build {build['build_revision']} differs "
              "and will not be installed.", file=sys.stderr)
    return {"gateway_inventory": {
        **build, "revision": revision, "tag": tag, "region": vm["region"]["slug"],
        "droplet_id": str(vm["id"]), "address": address, "firewall_id": firewall_id,
        "zone_id": zone_id, "record_id": record_id, "owner_id": owner_id,
    }}


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: python3 -I gateway.py <zone_id>")
    try:
        print(json.dumps(discover(sys.argv[1])))
    except InvalidGateway as error:
        sys.exit(str(error))
    except (KeyError, IndexError, TypeError, ValueError, AttributeError, HTTPException, OSError) as error:
        sys.exit(f"Gateway discovery failed ({type(error).__name__})")
