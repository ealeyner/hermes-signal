#!/bin/bash
# One-command setup for a 24/7 hermes-signal Cloud Sandbox (plus optional
# unattended root-VM rotation schedule).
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
DRY_RUN=0

die() { echo "setup-cloud: $*" >&2; exit 1; }

while [ "$#" -gt 0 ]; do
  case "$1" in
    --name)        SANDBOX_NAME="${2:?--name requires a value}"; shift 2 ;;
    --volume)      SANDBOX_VOLUME="${2:?--volume requires a value}"; shift 2 ;;
    --no-volume)   SANDBOX_VOLUME="none"; shift ;;
    --type)        SANDBOX_TYPE="${2:?--type requires a value}"; shift 2 ;;
    --ttl)         SANDBOX_TTL="${2:?--ttl requires a value}"; shift 2 ;;
    --kit)         SANDBOX_KIT="${2:?--kit requires a value}"; shift 2 ;;
    --no-browser)  BROWSER="false"; shift ;;
    --signal-mode) SIGNAL_MODE="${2:?--signal-mode requires note-to-self|all}"; shift 2 ;;
    --skills-repo) SKILLS_REPO="${2:?--skills-repo requires a URL}"; shift 2 ;;
    --skills-ref)  SKILLS_REF="${2:?--skills-ref requires a ref}"; shift 2 ;;
    --update-time) UPDATE_TIME="${2:?--update-time requires HH:MM}"; shift 2 ;;
    --update-tz|--tz) UPDATE_TZ="${2:?--update-tz requires an IANA timezone}"; shift 2 ;;
    --with-rotator) WITH_ROTATOR=1; ROTATOR_EXPLICIT=1; shift ;;
    --no-rotator)   WITH_ROTATOR=0; shift ;;
    --dry-run)     DRY_RUN=1; shift ;;
    -h|--help)
      sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *) die "unknown option: $1 (see --help)" ;;
  esac
done

[[ "$UPDATE_TIME" =~ ^([01][0-9]|2[0-3]):([0-5][0-9])$ ]] \
  || die "--update-time must be 24-hour HH:MM (got '$UPDATE_TIME')"
up_h=$((10#${BASH_REMATCH[1]}))
up_m=$((10#${BASH_REMATCH[2]}))
rot_total=$(( (up_h * 60 + up_m + 30) % 1440 ))
ROTATE_TIME="$(printf '%02d:%02d' $((rot_total / 60)) $((rot_total % 60)))"

if [ "$DRY_RUN" != 1 ]; then
  command -v sbx >/dev/null 2>&1 || die "sbx CLI not found (install from https://docs.docker.com/sandboxes-cli/install/)"
fi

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
else
  echo "Launching cloud sandbox '$SANDBOX_NAME' ..."
  sbx "${run_args[@]}"
fi

# 3. Set up the daily root-VM rotator schedule (on by default; --no-rotator skips).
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
  [ "$ROTATOR_EXPLICIT" = 0 ] && rot_args+=(--optional)
  [ "$DRY_RUN" = 1 ] && rot_args+=(--dry-run)

  here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
  if [ -n "$here" ] && [ -x "$here/setup-rotator.sh" ]; then
    "$here/setup-rotator.sh" "${rot_args[@]}"
  else
    curl -fsSL https://raw.githubusercontent.com/mcavage/hermes-signal/main/scripts/setup-rotator.sh \
      | bash -s -- "${rot_args[@]}"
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
