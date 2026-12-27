This package owns cloud resources through OpenTofu in `tofu/`, plus read-only inventory, build, health and documentation adapters. Do not add application schemas, physical-machine configurations, provisioning scripts or reconciliation controllers here.

See `tofu/README.md` for roots, encrypted state and migration rules. Shared hosting is frozen. The legacy workflow supports validation and manual retirement of adopted hosting only (see `app/README.md`). Each project owns its infrastructure. The `services` root hosts only this repository's services.
