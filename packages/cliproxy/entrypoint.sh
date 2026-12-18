#!/bin/sh
# CLIProxyAPI on Railway. Railway delivers the keys as variables and mounts the
# volume at /data. This script renders the configuration from them, restores
# provider sign-ins into an empty volume from the encrypted restic repository,
# backs the volume up there every hour, and runs the proxy in the foreground.
#
#   entrypoint.sh             run the service (the image's default)
#   entrypoint.sh render T O  render template T to O (used by the tests)
set -eu
umask 077

DATA="${CLIPROXY_DATA:-/data}"
TEMPLATE="${CLIPROXY_TEMPLATE:-/etc/cliproxy/config.template.yaml}"
PROXY="${CLIPROXY_BINARY:-/CLIProxyAPI/CLIProxyAPI}"
INTERVAL="${CLIPROXY_BACKUP_INTERVAL_SECONDS:-3600}"
# Snapshots this service writes. The former manager's checkpoints use host
# cliproxy-primary and tag cliproxy-checkpoint-v1; they are only ever read.
HOST=cliproxy-railway
TAG=cliproxy-railway-v1

log() { printf '{"level":"%s","msg":"%s"}\n' "$1" "$2" >&2; }
fail() {
  log error "$1"
  exit 1
}

# Write template $1 to $2 with each __NAME_KEY__ placeholder replaced by a YAML
# single-quoted value. Values never pass through a shell expansion or argv.
render() {
  [ "${#CLIPROXY_FLEET_CLIENT_API_KEY}" -ge 32 ] || fail 'CLIPROXY_FLEET_CLIENT_API_KEY must be at least 32 characters'
  [ "${#CLIPROXY_FLEET_MANAGEMENT_KEY}" -ge 32 ] || fail 'CLIPROXY_FLEET_MANAGEMENT_KEY must be at least 32 characters'
  [ "$CLIPROXY_FLEET_CLIENT_API_KEY" != "$CLIPROXY_FLEET_MANAGEMENT_KEY" ] || fail 'The client and management keys must differ'
  # Plain index/substr: gsub would read & and backslashes in a value.
  awk '
    function quote(value,    out, i, c) {
      out = ""
      for (i = 1; i <= length(value); i++) {
        c = substr(value, i, 1)
        out = out (c == "\047" ? "\047\047" : c)
      }
      return "\047" out "\047"
    }
    function put(line, token, value,    at) {
      while ((at = index(line, token)) > 0)
        line = substr(line, 1, at - 1) value substr(line, at + length(token))
      return line
    }
    {
      line = put($0, "__CLIENT_KEY__", quote(ENVIRON["CLIPROXY_FLEET_CLIENT_API_KEY"]))
      print put(line, "__MANAGEMENT_KEY__", quote(ENVIRON["CLIPROXY_FLEET_MANAGEMENT_KEY"]))
    }
  ' "$1" >"$2.tmp"
  if grep -q '__[A-Z]*_KEY__' "$2.tmp"; then
    rm -f "$2.tmp"
    fail 'Unreplaced configuration token'
  fi
  mv "$2.tmp" "$2"
}

backups_enabled() { [ "${CLIPROXY_BACKUP:-on}" != off ]; }

restic_environment() {
  for name in CLIPROXY_FLEET_RESTIC_PASSWORD S3_ENDPOINT S3_BUCKET S3_REGION S3_ACCESS_KEY_ID S3_SECRET_ACCESS_KEY; do
    eval "value=\${$name:-}"
    [ -n "$value" ] || fail "$name is required for backups (set CLIPROXY_BACKUP=off only outside production)"
  done
  case "$S3_ENDPOINT" in https://*) ;; *) fail 'S3_ENDPOINT must use TLS' ;; esac
  password_file="$DATA/.restic-password"
  printf '%s' "$CLIPROXY_FLEET_RESTIC_PASSWORD" >"$password_file"
  export RESTIC_PASSWORD_FILE="$password_file"
  export RESTIC_REPOSITORY="s3:${S3_ENDPOINT%/}/$S3_BUCKET/cliproxy-fleet/restic"
  export AWS_ACCESS_KEY_ID="$S3_ACCESS_KEY_ID" AWS_SECRET_ACCESS_KEY="$S3_SECRET_ACCESS_KEY" AWS_DEFAULT_REGION="$S3_REGION"
  export RESTIC_CACHE_DIR="$DATA/.restic-cache"
}

restic_run() { restic -o s3.bucket-lookup=path "$@"; }

has_credentials() { ls "$DATA/auths"/*.json >/dev/null 2>&1; }

# Copy provider credentials from a restored tree into the volume. $1 holds
# auths/ and, when present, static/management.html.
adopt() {
  [ -d "$1/auths" ] || return 1
  for file in "$1/auths"/*.json "$1/auths"/*.cds "$1/auths/kv.db"; do
    [ -f "$file" ] && cp "$file" "$DATA/auths/"
  done
  if [ -f "$1/static/management.html" ]; then
    mkdir -p "$DATA/static"
    cp "$1/static/management.html" "$DATA/static/"
  fi
  has_credentials
}

# On a volume this service never initialized, restore the newest snapshot:
# its own first, otherwise the former manager's last checkpoint.
restore() {
  [ -f "$DATA/.initialized" ] && return 0
  if has_credentials; then
    touch "$DATA/.initialized"
    return 0
  fi
  # An unreachable repository must stop a first start: starting empty would
  # make the next backup the newest snapshot and lose every sign-in.
  restic_run cat config >/dev/null 2>&1 || fail 'The restic repository is unreachable or the password is wrong'
  target="$DATA/.restore"
  rm -rf "$target"
  mkdir -p "$target"
  if snapshot_exists "$HOST" "$TAG"; then
    restic_run restore latest --host "$HOST" --tag "$TAG" --target "$target" --verify >/dev/null 2>&1 ||
      fail 'Restoring the latest Railway snapshot failed'
    adopt "$target$DATA" || fail 'The latest Railway snapshot holds no provider credentials'
    log info 'Restored provider sign-ins from the latest Railway snapshot'
  elif snapshot_exists cliproxy-primary cliproxy-checkpoint-v1; then
    restic_run restore latest --host cliproxy-primary --tag cliproxy-checkpoint-v1 --target "$target" --verify >/dev/null 2>&1 ||
      fail 'Restoring the former manager checkpoint failed'
    state=$(find "$target" -type d -path '*/payload/state/runtime' | head -n 1)
    { [ -n "$state" ] && adopt "$state"; } || fail 'The former manager checkpoint holds no provider credentials'
    log info 'Restored provider sign-ins from the former manager checkpoint'
  else
    log warn 'No snapshot to restore; starting with no provider sign-ins'
  fi
  rm -rf "$target"
  touch "$DATA/.initialized"
}

# `--latest 1` answers [] when nothing matches; the positional `latest` makes
# restic 0.20 exit 1 instead, which would stop every first start.
snapshot_exists() {
  found=$(restic_run snapshots --json --latest 1 --group-by host --host "$1" --tag "$2" 2>/dev/null) ||
    fail 'Listing snapshots failed'
  [ "$found" != '[]' ] && [ -n "$found" ]
}

# Hourly encrypted snapshot of the sign-ins, then retention for this host only.
# A failed run is logged and retried at the next interval; the proxy keeps
# serving.
backup_loop() {
  runs=0
  while :; do
    sleep "$INTERVAL" </dev/null >/dev/null 2>&1
    runs=$((runs + 1))
    if restic_run backup --host "$HOST" --tag cliproxy-fleet --tag "$TAG" \
      --exclude '*.lock' --exclude 'logs' "$DATA/auths" "$DATA/static" >/dev/null 2>&1; then
      log info 'Backup saved'
    else
      log error 'Backup failed'
      continue
    fi
    prune=''
    [ $((runs % 24)) -eq 0 ] && prune='--prune'
    restic_run forget --host "$HOST" --tag "$TAG" --group-by host \
      --keep-last 48 --keep-daily 7 --keep-weekly 5 --keep-monthly 12 $prune >/dev/null 2>&1 ||
      log error 'Backup retention failed'
  done
}

main() {
  mkdir -p "$DATA/auths" "$DATA/static"
  render "$TEMPLATE" "$DATA/config.yaml"
  if backups_enabled; then
    restic_environment
    restore
    backup_loop &
    backup=$!
  else
    log warn 'Backups are off'
    touch "$DATA/.initialized"
    backup=''
  fi
  unset CLIPROXY_FLEET_CLIENT_API_KEY CLIPROXY_FLEET_MANAGEMENT_KEY CLIPROXY_FLEET_RESTIC_PASSWORD S3_SECRET_ACCESS_KEY
  cd "$DATA"
  export HOME="$DATA" MANAGEMENT_STATIC_PATH="$DATA/static" TZ=UTC
  # Not exec: the backup loop is a child of this shell. Forward the stop
  # signal so the proxy drains, then exit with its status.
  "$PROXY" -config "$DATA/config.yaml" &
  proxy=$!
  trap 'kill -TERM "$proxy" 2>/dev/null' TERM INT
  status=0
  wait "$proxy" || status=$?
  # wait returns early when the trap fires; wait again for the real exit.
  kill -0 "$proxy" 2>/dev/null && { wait "$proxy" || status=$?; }
  [ -n "$backup" ] && kill "$backup" 2>/dev/null
  exit "$status"
}

case "${1:-run}" in
  render) render "$2" "$3" ;;
  run) main ;;
  *) fail "Unknown command: $1" ;;
esac
