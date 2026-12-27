# Application hosting

[The reusable workflow](../../../../.github/workflows/hosting.yml) and these OpenTofu roots own hosting for all callers. Applications own their source, Dockerfiles, database schemas, migrations and tests. They declare requirements in `hosting.json`. No application registry, domain list or cross-project credentials are needed here.

## Application contract

Validate the exact tracked file against [the schema](hosting.schema.json). Use a relative editor schema with a single `$ref` to <https://raw.githubusercontent.com/crvouga-organization/personal/main/packages/infra/tofu/hosting/hosting.schema.json>, or reference that URL directly on first setup. Changing even whitespace on an approved manifest may require a new digest.

```json
{
  "$schema": "./hosting.schema.json",
  "services": {
    "web": {
      "build": {},
      "hostname": "web.example.test",
      "port": 8080,
      "health_path": "/ready",
      "env": { "PORT": "8080" }
    }
  }
}
```

Use exactly one of `services` and [`edge`](edge/README.md). Set top-level `disabled: true` for a validation-only project. A disabled manifest must use `validate_only: true` and omit credentials. It cannot build, publish, provision or release. This does not stop existing processes. Verify any previous deployment independently.

For container services use one entry per image. Build context and Dockerfile paths are relative to the repository, defaulting to `.` and `./Dockerfile`. Keep the port and `env.PORT` equal. The service must answer HTTPS with 200 at `health_path` (default `/`). Setting `health_check` to false disables only the provider's internal probe. Each service has one verified hostname. Omit it only for a pre-existing separately routed service with an approved domain ID. No provider options, external images or alias records are accepted.

Declare public values in `env`, secret names or environment-to-secret name mappings in `secrets`, and use `observability: false` to opt out of configured telemetry. Keep all values for secret references in protected project inputs. A database binding, extra environment settings, secrets or separate routing require approval of the raw file digest. For changes to runtime variables, first review the complete [compute](compute/README.md) plan and then update [delivery](access/README.md) with the matching digest. A release never writes the variable collection.

## Calling the workflow

Use the application's actual default branch for the push trigger. Validation on pull requests checks the manifest and build paths without credentials. The release job trusts the protected default branch of this repository. Only a default-branch push or manual run can build and deploy. For a template or offline site keep only the validate job, omit secrets and set `with: { validate_only: true }` to skip build-path checks as well.

```yaml
name: Deploy
on:
  pull_request:
  push:
    branches: [main]
  workflow_dispatch:
permissions:
  contents: read
jobs:
  validate:
    if: github.event_name == 'pull_request'
    uses: crvouga-organization/personal/.github/workflows/hosting.yml@main
  deploy:
    if: github.event_name != 'pull_request' && github.ref_name == github.event.repository.default_branch
    uses: crvouga-organization/personal/.github/workflows/hosting.yml@main
    secrets: inherit
```

The trusted same-organization release call inherits caller secrets. The build job uses only `DOCKER_USERNAME` and `DOCKER_PASSWORD`. The release step gets the namespace, `RAILWAY_RELEASE`, `STATE_BUCKET`, `CLOUDFLARE_ACCOUNT_ID` and the three `PROJECT_STATE_*` credentials. No operator credentials belong in callers. The deploy job checks out just the caller manifest and the verified central source revision in separate directories. It runs no application scripts.

Each project retains a separate production environment, runtime secrets, locked encrypted release object, operator states and recovery keys. The current Docker Hub publisher and parent DNS zone are shared. Builds publish the full Git revision and latest tag. Releases use the full revision. The workflow checks the live token and domain bindings, reviews a saved plan, checks DNS, applies serially and verifies the exact active image and public HTTPS. It cannot create services or change databases, variables, routing or regions.

## Operator procedure

Use OpenTofu 1.13.0 with locked providers. Keep separate private workspaces and keys per project and root. Back up and restore encrypted state before a change. Do not place manifests, plans, state, backend files or credentials in this checkout. Use a disposable copy of the tracked sources for live work. Never run two owners against one state.

| Root                                                                                               | Responsibility                                                       |
| -------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------- |
| [recovery](recovery/README.md)                                                                     | Dedicated R2 release backend and scoped Actions credentials          |
| [database](database/README.md), [restore](restore/README.md)                                       | Existing isolated database branch and role, temporary restore access |
| [compute](compute/README.md)                                                                       | Project, service identities, runtime variables and public domains    |
| [routing](routing/README.md), [private routing](routing/private/README.md), [apex](apex/README.md) | DNS records, separately bound domain and redirect states             |
| [issuance](issuance/README.md), [access](access/README.md)                                         | Environment-scoped project token and release binding                 |
| [release](release/README.md)                                                                       | Saved-plan review, rollout and verification                          |
| [retire](retire/README.md)                                                                         | Explicitly approved obsolete credential copies only                  |

**Existing installations.** Restore the matching state for each root. Retain the original backend paths, encryption keys, IDs, service names and current deployed SHA. Follow the corresponding guide. Require zero operations on the live release before changing a caller. Stop on unexplained drift, recreation, missing state or mismatched identity. Preserve the old owner and backups until readback succeeds.

**New installations.** Start in validation-only mode. Prepare the scoped backend, approved secrets and any existing database binding. To create pullable revision images before provisioning, use the default-branch caller with `with: { publish_only: true }` and the registry credentials. This skips the entire release job. Use the explicit first-setup procedures in compute and routing, then verify service, DNS and HTTPS. Issue and verify a project token, prepare delivery and initialize the release state with the operator-only first plan. Enable the default-branch caller only after an unchanged replan. No shared Vault grants or automatic database allocations are part of onboarding.

**Provider changes.** Change the shared implementation here. Test offline with `bash packages/infra/tofu/hosting/check.sh`. For each isolated state, verify backups, prepare the destination alongside the source, rehearse the data transfer and review the plan before changing routing. Freeze writes for final reconciliation where needed. Verify identity, data, traffic and rollback before retiring any owner. Never apply an old plan after a transfer or remove unassigned data.
