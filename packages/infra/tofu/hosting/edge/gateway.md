# Adopting a TCP gateway

The [edge root](gateway.tf) imports a dedicated tag, firewall, Droplet, A record and ownership TXT record into the project's encrypted state. All five have destruction guards. The release workflow permits imports and no-ops for these resources. It cannot provision a second paid host, switch traffic, upgrade the gateway or retire it.

## Before a plan

Use a disposable copy of the edge root with the validated project manifest and its build. Keep state, plans, credentials and generated inputs out of Git. The following fragment shows the gateway fields in `hosting.json`.

```json
{
  "edge": {
    "zone": "example.test",
    "domains": ["example.test"],
    "gateway": {
      "name": "test-tcp",
      "hostname": "tcp.example.test",
      "listeners": [{ "port": 5432, "starttls": "postgres" }]
    }
  }
}
```

Use a dedicated hostname one label below the zone and list the asset domain first. Declare 1–32 distinct ports between 1024 and 65535. Omit `starttls` for direct TLS. The firewall also allows TCP 80 for HTTP-01 validation. Outbound IPv4 is limited to TCP 53, 80 and 443 and UDP 53 and 123.

In the protected release job, `python3 -I gateway.py "$ZONE_ID" > gateway.auto.tfvars.json` reads `DIGITALOCEAN_TOKEN` and `CLOUDFLARE_API_TOKEN` from the environment. Discovery needs read access to Droplets, tags, firewalls, the zone and DNS records. It uses HTTPS GETs and verifies the certificate for the declared hostname on every listener at the verified public IPv4 address. PostgreSQL probes send only the SSLRequest before the TLS handshake. Discard the generated file if the command fails.

Discovery requires the following evidence.

- The active zone matches the manifest. The DNS-only A record targets the active Droplet. The quoted TXT value at `_owner.<hostname>` matches its 16-hex-digit release suffix. Both records have TTL 60 and the same `managed-by-<name>` comment.
- The tag selects exactly one active, smallest-size Ubuntu 24.04 Droplet with that versioned name. The dedicated firewall targets only that tag. Missing, conflicting or incomplete inventories stop discovery.
- Exactly one regular file at `build/assets/tcp/<sha256>.bin` has the digest in its filename. OpenTofu rechecks the bytes and the rendered [bootstrap template](cloud-init.sh) before planning.

Review the actual saved plan before applying. On first adoption expect five gateway imports with no changes. On subsequent releases expect no gateway changes. Stop on any other action, including a rule change, missing ID or replacement. Preserve the serving host, DNS records and previous state while investigating. Repeat discovery and TLS verification after the release.

## Binary changes

The release suffix is the first 16 hexadecimal digits of SHA-256 over the compact JSON object containing size, image and rendered user data in that order. The service directory and unit name use the gateway name without a trailing `-tcp`. This preserves the original metadata bytes. Bootstrap verifies the downloaded digest before installation. It disables SSH, uses a constrained dynamic systemd user, limits memory and journal growth, configures unattended updates and automatic reboots, and renews TLS through Certbot.

The provider cannot recover create-time user data during import. Only that attribute is ignored on the Droplet. A different compiler, binary or bootstrap can produce a different build revision. Discovery and the plan warn about the mismatch, retain the live revision and omit the candidate user data. A successful edge release therefore does not prove that a rebuilt gateway is running. Keep the original artifact for recovery. A gateway upgrade needs a separate reviewed OpenTofu change with a verified cutover and rollback plan.

## Offline verification

With the locked edge providers initialized using `tofu init -backend=false -lockfile=readonly` in a disposable checkout, run `python3 -I gateway-test.py` from this directory. The test uses an isolated local backend, a loopback API fixture and synthetic inputs. It checks import-only plans with the real providers for both matching and recompiled binaries. It then runs [the mock resource tests](gateway.tftest.hcl) on a separate configuration without import blocks because OpenTofu 1.13's mock provider cannot import.
