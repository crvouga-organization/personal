# Upstream CLIProxyAPI, pinned by release and digest. The wrapper adds only the
# configuration template, the entrypoint that renders it from Vault-injected
# variables, and restic for encrypted backups of the provider sign-ins.
FROM restic/restic:0.20.0@sha256:93999df80d4ac6cb148e82d2ef1fe6a81996f17ff535e772723538211b31555a AS restic

FROM eceasy/cli-proxy-api:v8.0.55@sha256:afe1135e8d8752867b73d717c1ca8ed27c44bfe8c6e1a2bebf228dba98889eac
LABEL org.opencontainers.image.source=https://github.com/crvouga-organization/personal
LABEL org.opencontainers.image.description="CLIProxyAPI for chrisvouga.dev"
COPY --from=restic /usr/bin/restic /usr/local/bin/restic
COPY --chmod=0444 config.template.yaml /etc/cliproxy/config.template.yaml
COPY --chmod=0555 entrypoint.sh /usr/local/bin/cliproxy-entrypoint
# Railway mounts the volume at /data and starts the container as root (see the
# service's RAILWAY_RUN_UID) so the proxy can write to the root-owned mount.
EXPOSE 8317
ENTRYPOINT ["/bin/sh", "/usr/local/bin/cliproxy-entrypoint"]
CMD ["run"]
