# Hosting an application on the platform

The platform knows no application. A repository hosts itself by keeping two
files of its own; nothing in this repository changes when an application is
added, changed or retired.

## 1. `hosting.json`

```json
{
  "$schema": "https://raw.githubusercontent.com/crvouga-organization/personal/main/packages/infra/app/hosting.schema.json",
  "services": {
    "web": {
      "build": { "dockerfile": "./Dockerfile", "context": "." },
      "hostname": "web.chrisvouga.dev",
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

Platform values: `DATABASE_URL` (shared PostgreSQL; use a schema of your own),
`S3_ENDPOINT`, `S3_REGION`, `S3_BUCKET`, `S3_ACCESS_KEY_ID`,
`S3_SECRET_ACCESS_KEY` (shared bucket; keep to a key prefix of your own), and
the OpenTelemetry endpoint, which every service receives unless it opts out.

## 2. The deployment workflow

```yaml
name: Deploy
on:
  push:
    branches: [main]
  workflow_dispatch: {}
permissions:
  contents: read
  id-token: write
concurrency:
  group: deploy
  cancel-in-progress: false
jobs:
  deploy:
    uses: crvouga-organization/personal/.github/workflows/app.yml@main
```

Each run on the default branch builds every `build` service at the commit,
pushes it, then plans and applies the repository's own OpenTofu state
(`apps/<owner>/<repo>.tfstate`) and probes every public health path. Runs on
other branches only check the manifest. A plan that would delete or replace
anything fails before it applies: deleting a service from the manifest is not
a deployment.

## Secrets

The repository owns `secret/apps/<owner>/<repo>/prd` (production) and
`.../dev` (development). Write them with an operator Vault login, for example
`vault kv patch -mount=secret apps/<owner>/<repo>/prd NAME=-`. The platform
never writes or reads them except to inject the declared `secrets`.

- Local development: `.vault.yaml` with `project: apps/<owner>/<repo>` and
  `config: dev`; `personal infra-vault run` also injects `secret/platform/dev`.
- CI: Vault role `app-ci` (GitHub OIDC, audience `https://vault.chrisvouga.dev`)
  reads `secret/apps/<owner>/<repo>/dev` and `secret/platform/dev`.

## Retiring

To retire all hosting, keep the manifest and change the reusable workflow call
to pass `with: { retire_services: '["web"]' }` with every service name. Disable
automatic deployments and run the retirement once from the default branch.
Back up any volume data first. The retirement root skips builds, removes
hosting and DNS, clears health registration and preserves database roles.
It rejects replacements, partial lists and unrelated changes. Remove the
caller after verifying the run. Ordinary deployments still reject deletion.

## Secrets in the repository's own workflows

Other workflows log in to Vault with GitHub OIDC (audience
`https://vault.chrisvouga.dev`) and read only their own documents:

| Role          | Where                                        | Reads                                                       |
| ------------- | -------------------------------------------- | ----------------------------------------------------------- |
| `app-ci`      | any job                                      | `secret/platform/dev`, `secret/apps/<owner>/<repo>/dev`     |
| `app-release` | jobs on the default branch (`main`/`master`) | `secret/platform/{dev,prd}`, `secret/apps/<owner>/<repo>/*` |

```yaml
- uses: hashicorp/vault-action@v4
  with:
    url: https://vault.chrisvouga.dev
    method: jwt
    role: app-release
    jwtGithubAudience: https://vault.chrisvouga.dev
    secrets: |
      secret/data/platform/prd DATABASE_URL | DATABASE_URL ;
      secret/data/apps/<owner>/<repo>/prd API_TOKEN | API_TOKEN
```

Locally, `.vault.yaml` with `project: apps/<owner>/<repo>` makes the Vault CLI
merge `secret/platform/<config>` under the repository's own values.
