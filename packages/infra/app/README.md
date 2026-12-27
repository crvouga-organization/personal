# Legacy hosting reference

Shared hosting is frozen. Use this schema to inspect historical allocations
and validate existing manifests. Each project owns its deployment workflow,
state, backing services, provider access and secrets. New projects must
use their own schema. Never add a caller for a new deployment.

## Historical `hosting.json`

```json
{
  "$schema": "https://raw.githubusercontent.com/crvouga-organization/personal/main/packages/infra/app/hosting.schema.json",
  "services": {
    "web": {
      "build": { "dockerfile": "./Dockerfile", "context": "." },
      "hostname": "web.example.test",
      "port": 8080,
      "health_path": "/health",
      "env": { "PORT": "8080" },
      "secrets": ["SESSION_SECRET"],
      "platform": ["DATABASE_URL"]
    }
  }
}
```

The schema, [`hosting.schema.json`](hosting.schema.json), is the definition:
the app workflow validates every manifest against it, and the `$schema` line
gives editors completion and checking. It is served at
<https://raw.githubusercontent.com/crvouga-organization/personal/main/packages/infra/app/hosting.schema.json>.

Each key of `services` is the Railway service name and the image name
(`ghcr.io/crvouga/chrisvouga-<name>`). Fields:

| Field           | Meaning                                                                                                                                                  |
| --------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `build`         | `dockerfile` and `context` to build on every deployment. Exactly one of `build` or `image`.                                                              |
| `image`         | A published image to run as it is (for example a vendor sidecar).                                                                                        |
| `hostname`      | Public hostname in a platform zone. Without it the service is reachable only on the private network as `<name>.railway.internal`.                        |
| `aliases`       | `[{ "hostname": "www.example.app", "zone": "example.app", "proxied": true }]`: more hostnames in an existing Cloudflare zone accessible to the deployer. |
| `port`          | The port the service listens on.                                                                                                                         |
| `health_check`  | `false` turns off Railway's deployment health check (default `true`).                                                                                    |
| `health_path`   | Health check path (default `/`); deployments also probe it publicly.                                                                                     |
| `env`           | Plain configuration.                                                                                                                                     |
| `secrets`       | Values from the repository's own Vault document `secret/apps/<owner>/<repo>/prd`: a list keeps each name, or `{ "ENV_NAME": "DOCUMENT_KEY" }` renames.   |
| `platform`      | Values the platform provides in `secret/platform/prd`: a list or a rename map, as for `secrets`.                                                         |
| `observability` | `false` leaves out the OpenTelemetry variables (default `true`).                                                                                         |
| `railway`       | `replicas`, `sleep`, `volume` (`{ "name", "mount_path" }`, created once), `start_command`, `draining_seconds`, `health_timeout_seconds`.                 |
| `database`      | `{ "replication_role": "<role>" }` creates a logical-replication role on the shared database. Keep its URL in the repository's own document.             |

## Retirement

The reusable workflow validates the historical manifest. Production pushes
and ordinary deployment requests fail before any Vault login or build.
Only an explicit default-branch manual dispatch with `retire_services`
containing every service name exactly once may reach the retirement root.
The caller must have a previously adopted encrypted state.

Before retirement, disable automatic releases and verify encrypted backups
of the state and any persistent data. Review the saved plan. The retirement
root removes hosting and routing, clears the registry and preserves existing
database roles. Partial lists, replacements and unrelated changes fail.
Verify the outcome before removing the caller. Preserve all remaining
documents and state until their owners have verified recovery.
