# Compute operator

Use this root only from a private operator workspace. It owns the Railway project, the service identities, their complete variable collections and the custom domains of public services. The release state owns image, deployment settings and region updates. Variable collection changes can restart a service. Check them independently of image rollouts.

## Existing project

1. Pause changes. Back up each encrypted operator snapshot with its lineage and serial. Store the corresponding keys separately. Restore the original local compute state, never the release bucket. Verify its resource IDs and the current image revision independently. Do not run the old and central roots against the same state concurrently.
2. Supply the existing key as `TF_VAR_state_passphrase` and the Railway operator token as `TF_VAR_railway_token`. Use OpenTofu 1.13.0, disable tracing, set `umask 077` and give each project and root a separate private `TF_DATA_DIR`. Set `PRIVATE` to an absolute private directory outside Git. Keep plans and their JSON representations out of logs. The same rules apply to [routing](../routing/README.md), [apex](../apex/README.md), [database](../database/README.md) and [restore](../restore/README.md).
3. Validate the application’s original file against the [shared schema](../hosting.schema.json) and pass the decoded document as `TF_VAR_manifest`. Keep the original `$schema` string. Set `TF_VAR_repository` to the full owner/name, `TF_VAR_project_name` to the current project name and `TF_VAR_image_owner` and `TF_VAR_image_tag` to the existing Docker Hub namespace and full deployed Git revision. The image prefix is the repository basename. Stop if any image, environment, binding or variable differs.
4. Leave `TF_VAR_initialize` unset. Supply `TF_VAR_existing` with `project_id`, `environment_id` and `services`. Key that map by manifest service name, including for one service. Each entry needs `service_id` and `variable_names` containing every approved runtime variable name. Include `domain_id` only for a manifest hostname. For a private service, keep its separate binding with [private routing](../routing/private/README.md).
5. Supply the manifest’s referenced values in the protected `TF_VAR_app_secrets` map. For database consumers, supply the verified TLS role connection in `TF_VAR_database_url` and map service names to their existing runtime variable names in `TF_VAR_database_env`. For enabled telemetry supply the protected `TF_VAR_otel` object with `endpoint`, `headers` and `resource_attributes`. Check the resulting full collection before any change.

From this directory, use the restored path and a fresh plan.

```sh
tofu init -input=false -lockfile=readonly -backend-config="path=$PRIVATE/compute.tfstate"
tofu plan -input=false -parallelism=1 -detailed-exitcode -out="$PRIVATE/compute.tfplan"
```

Expect exit code zero for an unchanged snapshot. The outputs remain `project_id`, `services` and, where configured, sensitive `database_url`. An image refresh after a release may require a separate reviewed refresh-only plan. Check the active revision before accepting it. Back up the resulting state and test an independent restore.

The old addresses remain `railway_project.this` and, under `module.service["<name>"]` or `module.internal_service["<name>"]`, `railway_service.this` and `railway_variable_collection.this`. Only the public module has `railway_custom_domain.this`. The import blocks use the original production environment and the sorted variable names. During deliberate recovery require imports of exactly the verified IDs with zero provider changes. Stop on aliases, legacy resources, unrelated state, missing data, replacements or unexpected actions. Never initialize a new project to recover missing state.

## First setup for a new public project

1. Verify a new, empty state path and unused names. Confirm that no older owner or allocation exists. Use a new independent state key of at least 32 characters and a published, publicly pullable image for each service. Supply the same runtime inputs as above. Require a hostname on every service. Staged aliases remain outside this root.
2. Leave `TF_VAR_existing` unset. Explicitly set `TF_VAR_initialize` to a JSON object with `repository` and `project_name` matching the inputs. Run the same init and plan commands. Expect exit code two and only creation of one project plus one service, variable collection and domain per manifest service. Reject drift, moves, imports, updates, removals or unrelated changes. Apply only that reviewed plan with `tofu apply -parallelism=1 "$PRIVATE/compute.tfplan"`.
3. Capture the sensitive `initialization` output directly into private operator storage. Verify its service and domain IDs and the DNS answers. Retain its `routes` for [first DNS setup](../routing/README.md). Use its `existing` object as `TF_VAR_existing` and unset `TF_VAR_initialize`. Replan from the same state. Review and apply only removal of the temporary output, then require a zero-change plan. Never reapply the initial plan after an interruption. Inspect the state and original IDs before resuming.
4. Verify the routing records, TLS, service health and deployment identity before enabling scoped releases. Keep all operator credentials out of application workflows.

## Offline tests

Run `tofu init -backend=false -input=false -lockfile=readonly`, `tofu validate` and `tofu test` with a synthetic state key. For existing resources the test fixtures link the production definitions without the import blocks because OpenTofu 1.13 mock providers cannot import. Fresh setup tests run against the root itself. No live state is required.
