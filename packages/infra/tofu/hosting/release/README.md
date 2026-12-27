# Release operations

The [shared workflow](../../../../../.github/workflows/hosting.yml) uses this root for routine updates. Operators can run the same checks from a private copy of the hosting directory. Disable tracing and set `umask 077`. Supply the same protected inputs as the release step, including the current full revision, exact caller name, image namespace, scoped credential and state key. Copy the tracked manifest unchanged to `release/hosting.json`. Generate the identical backend JSON from the workflow, verifying the account, bucket and `app.tfstate` key against the project recovery record.

## Routine verification

Run from the release directory. Require the current revision to return zero changes. Keep plan output and JSON private.

```bash
set -euo pipefail
tofu init -input=false -lockfile=readonly -backend-config=backend.backend.json
tofu plan -input=false -lock-timeout=15m -parallelism=1 -detailed-exitcode -out=app.tfplan
tofu show -json app.tfplan | jq -e -f review.jq >/dev/null
tofu show -json app.tfplan | python3 -I ../verify.py dns
tofu show -json app.tfplan | python3 -I ../verify.py deployment
```

A new image can change only the image and deployment settings in place. Check the exact addresses, service IDs, health settings and revision. Use the workflow to roll out changes. To roll back application code, revert the change on the caller's default branch through its normal checks and release that revision. Verify data compatibility before any rollback. For an interrupted deployment, inspect state, active images and traffic before deciding whether another release is needed.

## Initial release

Only for a newly provisioned project with verified compute and routing, an independently confirmed empty release backend and no prior release state. Missing state for an existing service requires [recovery](../recovery/README.md). Keep automatic releases disabled. Use the same initialization and plan as above, expecting exit code two. Use this separate review in place of routine review.

```bash
digest=$(sha256sum hosting.json | cut -d' ' -f1)
tofu show -json app.tfplan | jq -e --slurpfile manifest hosting.json --arg digest "$digest" -f review-first.jq >/dev/null
tofu show -json app.tfplan | python3 -I ../verify.py dns
```

Review only the three expected rollout operations per service, the two outputs and the approved deployment settings. The first plan may restart a service. After approval apply that exact saved plan with `tofu apply -input=false -lock-timeout=15m -parallelism=1 app.tfplan`. Run the deployment readback above, back up the encrypted state and verify an independent restore. Require a clean routine plan before enabling the caller.
