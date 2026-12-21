#!/bin/bash
# One-command setup for a 24/7 hermes-signal Cloud Sandbox + nightly root-VM
# rotation schedule.
#
# Validates prerequisites and resolves credentials UP FRONT before creating any
# cloud volume, sandbox, or schedule.
#
# Usage:
#   scripts/setup-cloud.sh [options]
#   curl -fsSL https://raw.githubusercontent.com/mcavage/hermes-signal/main/scripts/setup-cloud.sh | bash -s -- [options]
#
# Options (all have sensible defaults):
#   --name NAME           Sandbox name (default: hermes-signal)
#   --volume VOL          Persistent cloud volume name, or "none" (default: hermes-data)
#   --type SHAPE          Cloud shape (default: included; or micro/small/medium/large/xl)
#   --ttl TTL             Sandbox TTL (default: none)
#   --kit REF             Kit reference (default: mcavage/hermes-signal:latest)
#   --no-browser          Disable the Chromium container for leaner pulls/RAM
#   --signal-mode MODE    note-to-self (default) | all
#   --skills-repo URL     Optional agentskills.io Git repo URL
#   --skills-ref REF      Optional branch/tag for --skills-repo
#   --update-time HH:MM   Daily container auto-update time, 24h (default: 00:30)
#   --update-tz TZ        IANA timezone for updates (default: America/Los_Angeles)
#   --no-rotator          Skip setting up the nightly root-VM rotator schedule
#                         (enabled by default, 30 min after --update-time)
#   --no-wait             Return immediately after sandbox create without waiting
#                         for the first-boot container image pulls to finish
#   --dry-run             Print commands without executing
set -euo pipefail

SANDBOX_NAME="${SANDBOX_NAME:-hermes-signal}"
SANDBOX_VOLUME="${SANDBOX_VOLUME:-hermes-data}"
SANDBOX_TYPE="${SANDBOX_TYPE:-included}"
SANDBOX_TTL="${SANDBOX_TTL:-none}"
SANDBOX_KIT="${SANDBOX_KIT:-mcavage/hermes-signal:latest}"
BROWSER="true"
SIGNAL_MODE="note-to-self"
SKILLS_REPO=""
SKILLS_REF=""
UPDATE_TIME="00:30"
UPDATE_TZ="America/Los_Angeles"
WITH_ROTATOR=1
ROTATOR_EXPLICIT=0
WAIT_READY=1
DRY_RUN=0
DETECTED_USER_SRC=""

die() { echo "setup-cloud: $*" >&2; exit 1; }

# Auto-detect the signed-in Docker username from ~/.docker/config.json or
# Docker's credential helpers. Deliberately does NOT auto-grab a Docker Desktop
# CLI PAT (those are repo-scoped and lack `sandbox:use`); the rotator should
# receive a least-privilege PAT with "No repository access" + "Allow Cloud Sandboxes access".
detect_docker_user() {
  command -v python3 >/dev/null 2>&1 || return 0
  local cfg="${DOCKER_CONFIG:-$HOME/.docker}/config.json"
  local out u="" src=""
  out="$(python3 - "$cfg" <<'PY' 2>/dev/null || true
import base64, json, os, shutil, subprocess, sys

cfg_path = sys.argv[1]
cfg = {}
if os.path.isfile(cfg_path):
    try:
        cfg = json.load(open(cfg_path))
    except Exception:
        cfg = {}

extra_dirs = [
    "/usr/local/bin",
    "/opt/homebrew/bin",
    os.path.expanduser("~/.docker/bin"),
    "/Applications/Docker.app/Contents/Resources/bin",
]
search_path = os.environ.get("PATH", "") + ":" + ":".join(extra_dirs)

def find_helper(store):
    return shutil.which(f"docker-credential-{store}", path=search_path) if store else None

servers = [
    "https://index.docker.io/v1/",
    "https://index.docker.io/v1/access-token",
    "https://index.docker.io/v1/refresh-token",
    "docker.io",
    "dhi.io",
]
cred_helpers = cfg.get("credHelpers") or {}
default_store = cfg.get("credsStore") or ""
stores = []
for st in [default_store, "desktop", "osxkeychain", "secretservice", "pass", "wincred"]:
    if st and st not in stores:
        stores.append(st)

for srv in servers:
    st_list = ([cred_helpers[srv]] if srv in cred_helpers else []) + stores
    for st in st_list:
        helper = find_helper(st)
        if not helper:
            continue
        p = subprocess.run([helper, "get"], input=srv + "\n", text=True, capture_output=True)
        if p.returncode == 0 and p.stdout.strip():
            try:
                u = (json.loads(p.stdout).get("Username") or "").strip()
                if u:
                    print(u)
                    print(f"docker-credential-{st}")
                    raise SystemExit(0)
            except Exception:
                pass

auths = cfg.get("auths") or {}
for srv in servers + list(auths.keys()):
    entry = auths.get(srv)
    if not isinstance(entry, dict):
        continue
    auth = entry.get("auth") or ""
    if auth:
        try:
            raw = base64.b64decode(auth).decode("utf-8", errors="ignore")
            if ":" in raw:
                u = raw.split(":", 1)[0].strip()
                if u:
                    print(u)
                    print(cfg_path)
                    raise SystemExit(0)
        except Exception:
            pass
PY
)"
  {
    IFS= read -r u || true
    IFS= read -r src || true
  } <<<"$out"
  if [ -z "${DOCKER_USERNAME:-}" ] && [ -n "$u" ]; then
    DOCKER_USERNAME="$u"
    DETECTED_USER_SRC="$src"
  fi
  # macOS fallback (works even with standalone `sbx` and no Docker Desktop /
  # docker-credential-* installed; metadata-only lookup, never prompts Keychain).
  if [ -z "${DOCKER_USERNAME:-}" ] && command -v security >/dev/null 2>&1; then
    u="$(security find-internet-password -s index.docker.io 2>/dev/null \
      | sed -n 's/^[[:space:]]*"acct"<blob>="\([^"]*\)"/\1/p' | head -n1 || true)"
    if [ -n "$u" ]; then
      DOCKER_USERNAME="$u"
      DETECTED_USER_SRC="macOS Keychain (index.docker.io)"
    fi
  fi
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --name)           SANDBOX_NAME="${2:?--name requires a value}"; shift 2 ;;
    --volume)         SANDBOX_VOLUME="${2:?--volume requires a value}"; shift 2 ;;
    --no-volume)      SANDBOX_VOLUME="none"; shift ;;
    --type)           SANDBOX_TYPE="${2:?--type requires a value}"; shift 2 ;;
    --ttl)            SANDBOX_TTL="${2:?--ttl requires a value}"; shift 2 ;;
    --kit)            SANDBOX_KIT="${2:?--kit requires a value}"; shift 2 ;;
    --no-browser)     BROWSER="false"; shift ;;
    --signal-mode)    SIGNAL_MODE="${2:?--signal-mode requires note-to-self|all}"; shift 2 ;;
    --skills-repo)    SKILLS_REPO="${2:?--skills-repo requires a URL}"; shift 2 ;;
    --skills-ref)     SKILLS_REF="${2:?--skills-ref requires a ref}"; shift 2 ;;
    --update-time)    UPDATE_TIME="${2:?--update-time requires HH:MM}"; shift 2 ;;
    --update-tz|--tz) UPDATE_TZ="${2:?--update-tz requires an IANA timezone}"; shift 2 ;;
    --with-rotator)   WITH_ROTATOR=1; ROTATOR_EXPLICIT=1; shift ;;
    --no-rotator)     WITH_ROTATOR=0; shift ;;
    --no-wait)        WAIT_READY=0; shift ;;
    --dry-run)        DRY_RUN=1; shift ;;
    -h|--help)
      sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *) die "unknown option: $1 (see --help)" ;;
  esac
done

# --- Preflight: validate everything BEFORE creating any cloud resources ---
case "$SIGNAL_MODE" in
  note-to-self|all) ;;
  *) die "--signal-mode must be 'note-to-self' or 'all' (got '$SIGNAL_MODE')" ;;
esac

[[ "$UPDATE_TIME" =~ ^([01][0-9]|2[0-3]):([0-5][0-9])$ ]] \
  || die "--update-time must be 24-hour HH:MM (got '$UPDATE_TIME')"
up_h=$((10#${BASH_REMATCH[1]}))
up_m=$((10#${BASH_REMATCH[2]}))
rot_total=$(( (up_h * 60 + up_m + 30) % 1440 ))
ROTATE_TIME="$(printf '%02d:%02d' $((rot_total / 60)) $((rot_total % 60)))"

if [ "$DRY_RUN" != 1 ]; then
  command -v sbx >/dev/null 2>&1 || die "sbx CLI not found (install from https://docs.docker.com/sandboxes-cli/install/)"
  sbx --cloud ls >/dev/null 2>&1 || die "not signed in to Docker Cloud Sandboxes (run: sbx login)"
fi

if [ "$WITH_ROTATOR" = 1 ]; then
  detect_docker_user
  if [ "$DRY_RUN" != 1 ]; then
    if [ -z "${DOCKER_USERNAME:-}" ] || [ -z "${DOCKER_PAT:-}" ]; then
      if [ -r /dev/tty ] && [ -w /dev/tty ]; then
        echo "Preflight: nightly root-VM rotator ('rotate-${SANDBOX_NAME}' at ${ROTATE_TIME} ${UPDATE_TZ}) needs a least-privilege Docker PAT."
        echo "  Create one at: https://app.docker.com/settings/personal-access-tokens"
        echo "  Scope: \"No repository access\" + \"Allow Cloud Sandboxes access\" (sandbox:use)"
        [ -n "${DOCKER_USERNAME:-}" ] && echo "  Docker username: ${DOCKER_USERNAME} (detected from ${DETECTED_USER_SRC:-env})"
        [ "$ROTATOR_EXPLICIT" = 0 ] && echo "  Press Enter with an empty token to skip the rotator and still create the sandbox."
        if [ -z "${DOCKER_USERNAME:-}" ]; then
          read -r -p "  Docker username: " DOCKER_USERNAME </dev/tty
        fi
        if [ -n "${DOCKER_USERNAME:-}" ] && [ -z "${DOCKER_PAT:-}" ]; then
          read -r -s -p "  Docker PAT (dckr_pat_...): " DOCKER_PAT </dev/tty
          echo >/dev/tty
        fi
      elif [ "$ROTATOR_EXPLICIT" = 1 ]; then
        die "set DOCKER_USERNAME and DOCKER_PAT (with sandbox:use scope) in the environment for non-interactive --with-rotator"
      fi
      if [ -z "${DOCKER_USERNAME:-}" ] || [ -z "${DOCKER_PAT:-}" ]; then
        if [ "$ROTATOR_EXPLICIT" = 1 ]; then
          die "DOCKER_USERNAME and DOCKER_PAT are required for --with-rotator"
        fi
        echo "Preflight: skipping rotator schedule (run scripts/setup-rotator.sh anytime to enable it)."
        WITH_ROTATOR=0
      fi
    fi
  fi
fi

# --- Execute: all checks and inputs resolved; now provision ---
KIT_ARGS=()
[ "$BROWSER"     != "true" ]                && KIT_ARGS+=("hermes-signal.browser=${BROWSER}")
[ "$SIGNAL_MODE" != "note-to-self" ]        && KIT_ARGS+=("hermes-signal.signalMode=${SIGNAL_MODE}")
[ -n "$SKILLS_REPO" ]                       && KIT_ARGS+=("hermes-signal.skillsRepo=${SKILLS_REPO}")
[ -n "$SKILLS_REF" ]                        && KIT_ARGS+=("hermes-signal.skillsRef=${SKILLS_REF}")
[ "$UPDATE_TIME" != "00:30" ]               && KIT_ARGS+=("hermes-signal.autoUpdateTime=${UPDATE_TIME}")
[ "$UPDATE_TZ"   != "America/Los_Angeles" ] && KIT_ARGS+=("hermes-signal.autoUpdateTz=${UPDATE_TZ}")

# 1. Create the persistent cloud volume if requested and not already present.
if [ -n "$SANDBOX_VOLUME" ] && [ "$SANDBOX_VOLUME" != "none" ]; then
  if [ "$DRY_RUN" = 1 ]; then
    echo "sbx --cloud volume create $SANDBOX_VOLUME   # (skipped if it already exists)"
  elif ! sbx --cloud volume inspect "$SANDBOX_VOLUME" >/dev/null 2>&1; then
    echo "Creating persistent cloud volume '$SANDBOX_VOLUME' ..."
    sbx --cloud volume create "$SANDBOX_VOLUME"
  else
    echo "Reusing existing cloud volume '$SANDBOX_VOLUME'."
  fi
fi

# 2. Launch the cloud sandbox detached.
run_args=(--cloud run --detach --type "$SANDBOX_TYPE" --ttl "$SANDBOX_TTL" --name "$SANDBOX_NAME")
[ -n "$SANDBOX_VOLUME" ] && [ "$SANDBOX_VOLUME" != "none" ] && run_args+=(-v "${SANDBOX_VOLUME}:/var/lib/hermes-signal")
if [ "${#KIT_ARGS[@]}" -gt 0 ]; then
  for kv in "${KIT_ARGS[@]}"; do
    run_args+=(--kit-arg "$kv")
  done
fi
run_args+=("$SANDBOX_KIT")

if [ "$DRY_RUN" = 1 ]; then
  printf 'sbx'
  printf ' %q' "${run_args[@]}"
  echo
  if [ "$WAIT_READY" = 1 ]; then
    echo "sbx --cloud exec $SANDBOX_NAME /opt/hermes-signal/bin/hermes-containers ensure"
  fi
else
  echo "Launching cloud sandbox '$SANDBOX_NAME' ..."
  sbx "${run_args[@]}"
  if [ "$WAIT_READY" = 1 ]; then
    echo "Waiting for DHI containers to pull and start (first boot takes ~2-3 min) ..."
    sbx --cloud exec "$SANDBOX_NAME" /opt/hermes-signal/bin/hermes-containers ensure
  fi
fi

# 3. Set up the daily root-VM rotator schedule using the preflight-resolved creds.
if [ "$WITH_ROTATOR" = 1 ]; then
  rot_args=(
    --name "$SANDBOX_NAME"
    --volume "$SANDBOX_VOLUME"
    --type "$SANDBOX_TYPE"
    --ttl "$SANDBOX_TTL"
    --kit "$SANDBOX_KIT"
    --time "$ROTATE_TIME"
    --timezone "$UPDATE_TZ"
  )
  if [ "${#KIT_ARGS[@]}" -gt 0 ]; then
    for kv in "${KIT_ARGS[@]}"; do
      rot_args+=(--kit-arg "$kv")
    done
  fi
  [ "$DRY_RUN" = 1 ] && rot_args+=(--dry-run)

  here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
  if [ -n "$here" ] && [ -x "$here/setup-rotator.sh" ]; then
    DOCKER_USERNAME="${DOCKER_USERNAME:-}" DOCKER_PAT="${DOCKER_PAT:-}" "$here/setup-rotator.sh" "${rot_args[@]}"
  else
    DOCKER_USERNAME="${DOCKER_USERNAME:-}" DOCKER_PAT="${DOCKER_PAT:-}" \
      curl -fsSL https://raw.githubusercontent.com/mcavage/hermes-signal/main/scripts/setup-rotator.sh \
      | DOCKER_USERNAME="${DOCKER_USERNAME:-}" DOCKER_PAT="${DOCKER_PAT:-}" bash -s -- "${rot_args[@]}"
  fi
fi

echo
echo "Next steps:"
echo "  1. Link Signal:   sbx --cloud exec -it $SANDBOX_NAME hermes-signal link +15551234567"
echo "  2. Check health:  sbx --cloud exec $SANDBOX_NAME hermes-signal doctor"
echo "  3. Chat in TUI:   sbx --cloud attach $SANDBOX_NAME"
if [ "$WITH_ROTATOR" != 1 ]; then
  echo "  4. (Optional) Unattended root-VM rotation at $ROTATE_TIME $UPDATE_TZ:"
  echo "     curl -fsSL https://raw.githubusercontent.com/mcavage/hermes-signal/main/scripts/setup-rotator.sh | bash"
fi
