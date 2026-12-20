#!/bin/bash
# Runs inside the base image as the agent user (see smoke.sh). Exercises the same
# entrypoints the three containers use, without Docker-in-Docker.
set -euo pipefail

need() {
  local msg="$1"; shift
  if "$@"; then printf 'ok    %s\n' "$msg"; else printf 'FAIL  %s\n' "$msg" >&2; exit 1; fi
}

echo "== platform: $(uname -m), $(java -version 2>&1 | head -n1)"
need "/tmp is world-writable and sticky" test "$(stat -c %a /tmp)" = 1777

echo "== signal container: libsignal loads and Signal is reachable"
export HS_SIGNAL_DATA=/tmp/smoke-signal
out="$(timeout 40 signal-cli-run link -n ci-smoke 2>&1 || true)"
need "signal-cli link printed a device-link URI" grep -q '^sgnl://linkdevice' <<<"$out"
rm -rf "$HS_SIGNAL_DATA"
( HERMES_SIGNAL_ROLE=signal-container timeout 8 signal-container-entry 2>&1 || true ) | tee /tmp/signal-entry.out >/dev/null
need "signal-container-entry parks until an account is linked" grep -q 'no account linked yet' /tmp/signal-entry.out

echo "== first create: seed baked into the image is copied into the volume"
out="$(hermes-bootstrap 2>&1)"; echo "$out"
need "bootstrap used the seed baked into the image" grep -q '^Seeded:' <<<"$out"
echo "installed: $(HERMES_SIGNAL_ROLE=hermes-container hermes --version 2>&1 | head -n1)"

echo "== Hermes CLI surface the kit depends on"
export HERMES_SIGNAL_ROLE=hermes-container
need "gateway run --external-supervisor" grep -q -- '--external-supervisor' <<<"$(hermes gateway run --help 2>&1)"
need "update --yes" grep -q -- '--yes' <<<"$(hermes update --help 2>&1)"
need "chat --oneshot" grep -q -- '--oneshot' <<<"$(hermes chat --help 2>&1)"

echo "== hermes container: entry seeds nothing twice, answers telemetry, supervises the gateway"
hermes-container-entry >/tmp/hermes-entry.out 2>&1 &
sleep 20
status="$(supervisorctl -c /etc/hermes-signal/supervisord-hermes.conf status 2>&1 || true)"
echo "$status"
need "hermes-autoupdate RUNNING" grep -Eq '^hermes-autoupdate +RUNNING' <<<"$status"
need "hermes-gateway supervised" grep -Eq '^hermes-gateway +(RUNNING|STARTING|EXITED|BACKOFF)' <<<"$status"
need "telemetry question answered (off)" grep -q '^telemetry:' "$HERMES_HOME/config.yaml"

echo "== browser container: Chromium is installed and its libraries resolve"
chrome="$(find "$HERMES_HOME"/tools/chromium-*/ -maxdepth 3 -type f -name chrome 2>/dev/null | head -n1)"
need "chrome --version runs" "$chrome" --version
need "cdp-forward compiles" python3 -m py_compile /opt/hermes-signal/bin/cdp-forward
echo "smoke test passed"
