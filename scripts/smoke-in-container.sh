#!/bin/bash
# Runs inside the base image as the agent user (see smoke.sh).
set -euo pipefail

need() {
  local msg="$1"; shift
  if "$@"; then printf 'ok    %s\n' "$msg"; else printf 'FAIL  %s\n' "$msg" >&2; exit 1; fi
}

echo "== platform: $(uname -m), $(java -version 2>&1 | head -n1)"
need "/tmp is world-writable and sticky" test "$(stat -c %a /tmp)" = 1777

echo "== signal-cli: libsignal loads and Signal is reachable"
out="$(timeout 40 signal-cli-run link -n ci-smoke 2>&1 || true)"
need "signal-cli link printed a device-link URI" grep -q '^sgnl://linkdevice' <<<"$out"

echo "== Hermes: first-create path (copies the seed baked into the image)"
out="$(hermes-bootstrap 2>&1)"; echo "$out"
need "bootstrap used the seed baked into the image" grep -q '^Seeded:' <<<"$out"
version="$(hermes --version 2>&1 | head -n1)"
echo "installed: $version"
if [ -n "${EXPECT_HERMES:-}" ] && ! grep -qF "${EXPECT_HERMES#v}" <<<"$version"; then
  echo "::warning::latest release is $EXPECT_HERMES but the installer produced: $version"
fi

echo "== the seeded checkout can update itself (network)"
hermes update --check 2>&1 | tail -n 5 || true

echo "== Hermes CLI surface the kit depends on"
need "gateway run --external-supervisor" grep -q -- '--external-supervisor' <<<"$(hermes gateway run --help 2>&1)"
need "update --yes" grep -q -- '--yes' <<<"$(hermes update --help 2>&1)"
need "chat --oneshot" grep -q -- '--oneshot' <<<"$(hermes chat --help 2>&1)"

echo "== supervisord brings up the kit's programs"
hermes-services start
sleep 8
status="$(hermes-services status || true)"   # exits 3 while signal-cli is parked
echo "$status"
need "hermes-autoupdate RUNNING" grep -Eq '^hermes-autoupdate +RUNNING' <<<"$status"
need "hermes-gateway supervised" grep -Eq '^hermes-gateway +(RUNNING|EXITED|STOPPED|BACKOFF)' <<<"$status"
need "signal-cli supervised (parked until linked)" grep -Eq '^signal-cli +(RUNNING|EXITED)' <<<"$status"
echo "smoke test passed"
