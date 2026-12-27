# Vault field loss on 2026-11-08

At 18:33 UTC, the Vault deployment wrote version 148 of
`secret/personal/prd`. Its complete input map predated four operator additions.
The write removed two former service credentials, an encrypted backup
passphrase and the network API token. The immediate symptoms included failed
health checks and unavailable providers.

Version 147 contained the missing fields at the time. The mount retained ten
versions. Never assume that version is still available or restore a historical
document over the current one. Keep backup recovery material under separate
encryption even after the service that used it has been retired.

## Prevention and recovery

The foundation root manages the complete `TOFU_VAULT_INPUTS` document. The
Vault root checks required inputs and rejects undeclared additions absent
from the live configuration. It still writes a complete document. Omitted
optional fields can be lost.

1. Pause conflicting writes. Back up the current encrypted state and both
   documents. Recover missing values privately from a verified prior version
   or independent encrypted archive.
2. Start from the current input in the adopted foundation state. Preserve
   every unrelated field, administrator password and agent grant. Restore
   only fields still owned by this infrastructure. Declare new infrastructure
   keys in the inventory for their intended configurations.
3. Run `bun run check:vault-inputs` with the complete `TF_VAR_vault_inputs`
   and `VAULT_INPUTS_STRICT=true`. Review the encrypted foundation plan for
   the single bootstrap input update, then apply that saved plan.
4. Review the Vault plan for the intended changes in the affected document.
   Stop on any unrelated change. Apply only the reviewed saved plan using
   OpenTofu and verify the resulting keys and service health privately.

Never print values or plan JSON. Keep recovery material outside Git.
