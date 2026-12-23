This package owns cloud resources through OpenTofu in `tofu/`, plus read-only inventory, build, health and documentation adapters. Do not add application schemas, physical-machine configurations, provisioning scripts or reconciliation controllers here.

See `tofu/README.md` for roots, encrypted state and migration rules. Application repositories host themselves through the generic `app` root and the reusable app workflow (see `app/README.md`); the `services` root hosts only this repository's own services.
