#!/bin/bash
# Rotate a long-running hermes-signal cloud sandbox when its root workload image
# (sbx/shell DHI base) moves forward.
#
# Designed to run OUTSIDE the Hermes sandbox — either in a dedicated scheduled
# `shell` sandbox (`sbx --cloud schedule create shell ...`) in your own Docker
# Sandboxes account, or from your own machine/cron — so the Hermes sandbox
# itself never holds Docker Cloud credentials.
#
# Container images (hs-hermes, hs-signal, hs-browser) already auto-upgrade in
# place daily at 00:30 PT (configurable via autoUpdateTime/autoUpdateTz) via
# `hermes-autoupdate`. Run this rotator 30 minutes later (default 01:00 PT) so
# it never collides with an in-progress container upgrade.
#   1. Checks whether WORKLOAD_IMAGE inside the running sandbox differs from
#      Docker Hub's current :latest digest (no-op if unchanged).
#   2. Runs `hermes-signal save` to flush Hermes user state to /var/lib/hermes-signal.
#   3. Stops the sandbox and waits for it to reach `stopped` so the cloud volume
#      snapshots cleanly.
#   4. Removes the stopped sandbox and recreates it detached with the same name,
#      volume, shape, TTL, and kit args on the newest kit.
#
# Configuration via environment variables (all optional except DOCKER_* in CI):
#   SANDBOX_NAME      Name of the cloud sandbox to rotate (default: hermes-signal)
#   SANDBOX_VOLUME    Cloud volume mounted at /var/lib/hermes-signal (default: hermes-data; set "none" for no volume)
#   SANDBOX_KIT       Kit reference to launch (default: mcavage/hermes-signal:latest)
#   SANDBOX_TYPE      Cloud shape (default: included; or micro/small/medium/large/xl)
#   SANDBOX_TTL       Sandbox TTL (default: none)
#   SANDBOX_KIT_ARGS  Optional space-separated kit args, e.g.
#                     "hermes-signal.browser=false hermes-signal.signalMode=all"
#   SANDBOX_ALLOW_NETWORK  Optional space-separated extra hosts the sandbox may reach
#   DOCKER_USERNAME   Docker Hub username (needed for non-interactive CI/schedule login)
#   DOCKER_PAT        Docker Personal Access Token (needed for CI/schedule login)
#   FORCE_ROTATE      Set to 1 to rotate even if the root image digest is unchanged
set -euo pipefail

SANDBOX_NAME="${SANDBOX_NAME:-hermes-signal}"
SANDBOX_VOLUME="${SANDBOX_VOLUME:-hermes-data}"
SANDBOX_KIT="${SANDBOX_KIT:-mcavage/hermes-signal:latest}"
SANDBOX_TYPE="${SANDBOX_TYPE:-included}"
SANDBOX_TTL="${SANDBOX_TTL:-none}"
SANDBOX_KIT_ARGS="${SANDBOX_KIT_ARGS:-}"
SANDBOX_ALLOW_NETWORK="${SANDBOX_ALLOW_NETWORK:-}"
FORCE_ROTATE="${FORCE_ROTATE:-0}"

log() { printf '%s rotate: %s\n' "$(date -u +%FT%TZ)" "$*"; }
die() { echo "rotate: $*" >&2; exit 1; }

ensure_sbx() {
  if command -v sbx >/dev/null 2>&1; then
    return 0
  fi
  local arch url tmp bin
  case "$(uname -m)" in
    x86_64|amd64)  arch=amd64 ;;
    aarch64|arm64) arch=arm64 ;;
    *) die "unsupported architecture: $(uname -m)" ;;
  esac
  tmp="$(mktemp -d /tmp/sbx-install.XXXXXX)"
  url="https://github.com/docker/sbx-releases/releases/latest/download/DockerSandboxes-linux-${arch}.tar.gz"
  log "downloading sbx CLI (${arch}) from $url"
  curl -fsSL --retry 3 "$url" | tar -xz -C "$tmp"
  bin="$(find "$tmp" -type f -name sbx -perm -u+x | head -n 1)"
  [ -n "$bin" ] || die "sbx binary not found in release archive"
  mkdir -p /tmp/sbx-bin
  cp "$bin" /tmp/sbx-bin/sbx
  chmod 0755 /tmp/sbx-bin/sbx
  rm -rf "$tmp"
  export PATH="/tmp/sbx-bin:$PATH"
  log "installed $(sbx --version 2>&1 | head -n1)"
}

remote_digest() {
  local repo="$1" tag="$2" r tok
  r="${repo#docker.io/}"
  [[ "$r" == */* ]] || r="library/$r"
  tok="$(curl -fsSL --max-time 15 \
    "https://auth.docker.io/token?service=registry.docker.io&scope=repository:${r}:pull" \
    | python3 -c 'import json, sys; print(json.load(sys.stdin).get("token", ""))')"
  [ -n "$tok" ] || return 1
  curl -fsSI --max-time 15 \
    -H "Authorization: Bearer $tok" \
    -H "Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json" \
    "https://registry-1.docker.io/v2/${r}/manifests/${tag}" \
    | awk 'tolower($1) == "docker-content-digest:" { gsub("\r", "", $2); print $2; exit }'
}

ensure_sbx

if [ -n "${DOCKER_USERNAME:-}" ] && [ -n "${DOCKER_PAT:-}" ]; then
  printf '%s\n' "$DOCKER_PAT" | sbx login --username "$DOCKER_USERNAME" --password-stdin >/dev/null
fi

if ! sbx --cloud inspect "$SANDBOX_NAME" >/dev/null 2>&1; then
  log "sandbox '$SANDBOX_NAME' not found in cloud account; nothing to rotate."
  exit 0
fi

# Determine whether rotation is needed.
if [ "$FORCE_ROTATE" != "1" ]; then
  wref="$(sbx --cloud exec "$SANDBOX_NAME" sh -c 'sed -n "s/^WORKLOAD_IMAGE=//p" /etc/hermes-signal/images 2>/dev/null | head -n1' 2>/dev/null || true)"
  if [ -n "$wref" ] && [[ "$wref" == *@sha256:* ]]; then
    cur_d="${wref#*@}"
    repo="${wref%%@*}"; repo="${repo%:*}"
    new_d="$(remote_digest "$repo" latest || true)"
    [ -n "$new_d" ] || die "could not query latest digest for $repo:latest"
    if [ "$new_d" = "$cur_d" ]; then
      log "$SANDBOX_NAME is already on the latest root image (${cur_d:0:19}); nothing to rotate."
      exit 0
    fi
    log "root workload image moved forward: ${cur_d:0:19} -> ${new_d:0:19}"
  else
    # Fallback: check marker written by hermes-autoupdate at 01:00 PT.
    if ! sbx --cloud exec "$SANDBOX_NAME" test -s /var/lib/hermes-signal-state/root-update-available >/dev/null 2>&1; then
      log "no root update pending for $SANDBOX_NAME; nothing to rotate."
      exit 0
    fi
    log "root-update-available marker present on $SANDBOX_NAME"
  fi
else
  log "FORCE_ROTATE=1 set; rotating $SANDBOX_NAME unconditionally"
fi

# 1. Flush compact Hermes state onto /var/lib/hermes-signal before stopping.
log "saving Hermes state inside $SANDBOX_NAME ..."
sbx --cloud exec "$SANDBOX_NAME" /opt/hermes-signal/bin/hermes-signal save \
  || log "warning: hermes-signal save returned non-zero (continuing)"

# 2. Stop cleanly and wait until stopped so the cloud volume snapshots cleanly.
log "stopping $SANDBOX_NAME ..."
sbx --cloud stop "$SANDBOX_NAME"
stopped=0
for _ in $(seq 1 60); do
  status="$(sbx --cloud inspect "$SANDBOX_NAME" --json 2>/dev/null \
    | python3 -c 'import json, sys; d=json.load(sys.stdin); print((d.get("status") or d.get("state") or "").lower())' 2>/dev/null || true)"
  if [ "$status" = "stopped" ]; then
    stopped=1
    break
  fi
  sleep 3
done
[ "$stopped" = 1 ] || die "$SANDBOX_NAME did not reach stopped state within 3 minutes (last status: ${status:-unknown}); aborting before rm to protect volume snapshot"

# 3. Remove the old sandbox.
log "removing stopped sandbox $SANDBOX_NAME ..."
sbx --cloud rm --force "$SANDBOX_NAME"

# 4. Recreate detached on the latest kit with the same volume, shape, TTL, and kit args.
args=(--cloud run --detach --type "$SANDBOX_TYPE" --ttl "$SANDBOX_TTL" --name "$SANDBOX_NAME")
[ -n "$SANDBOX_VOLUME" ] && [ "$SANDBOX_VOLUME" != "none" ] && args+=(-v "${SANDBOX_VOLUME}:/var/lib/hermes-signal")
if [ -n "$SANDBOX_KIT_ARGS" ]; then
  for kv in $SANDBOX_KIT_ARGS; do
    args+=(--kit-arg "$kv")
  done
fi
if [ -n "$SANDBOX_ALLOW_NETWORK" ]; then
  for host in $SANDBOX_ALLOW_NETWORK; do
    args+=(--allow-network "$host")
  done
fi
args+=("$SANDBOX_KIT")

log "creating fresh sandbox: sbx ${args[*]}"
sbx "${args[@]}"

# Verify the new sandbox is reachable and report its new root digest.
new_wref="$(sbx --cloud exec "$SANDBOX_NAME" sh -c 'sed -n "s/^WORKLOAD_IMAGE=//p" /etc/hermes-signal/images 2>/dev/null | head -n1' 2>/dev/null || true)"
log "rotation complete: $SANDBOX_NAME is up (${new_wref:-unknown})"
