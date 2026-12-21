#!/bin/bash
# Smoke-test a build of the four images the way the kit uses them (no Docker-in-Docker):
#   workload  seeds Hermes into a volume (the first-create path)
#   hermes    starts from that volume, answers telemetry, supervises the gateway
#   signal    signal-cli loads libsignal and reaches Signal; the entrypoint parks until linked
#   browser   Hermes's Chromium resolves all its libraries and (where the host allows) runs
#
#   scripts/smoke.sh <workload> <hermes> <signal> <browser> [expected-hermes-release]
# Used by CI (.github/workflows/publish.yml); also runs locally on a built set.
set -euo pipefail

workload="${1:?usage: smoke.sh <workload> <hermes> <signal> <browser> [expected-hermes-release]}"
hermes="${2:?}"; signal="${3:?}"; browser="${4:?}"; expect="${5:-}"
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
# Files the containers created are owned by uid 1000, not the CI user: remove them as root in a container.
cleanup() {
  docker rm -f smoke-hermes >/dev/null 2>&1 || true
  docker run --rm -u root -v "$tmp:/t" --entrypoint sh "$workload" -c 'rm -rf /t/home' >/dev/null 2>&1 || true
  rm -rf "$tmp" 2>/dev/null || true
}
trap cleanup EXIT

need() {
  local msg="$1"; shift
  if "$@"; then printf 'ok    %s\n' "$msg"; else printf 'FAIL  %s\n' "$msg" >&2; exit 1; fi
}
RO=(--read-only --tmpfs /tmp:rw,exec,nosuid,size=512m --cap-drop ALL --security-opt no-new-privileges)

echo "== signal image ($(docker run --rm --entrypoint java "$signal" -version 2>&1 | head -n1))"
out="$(docker run --rm "${RO[@]}" --tmpfs /data/signal-cli:rw,uid=1001,gid=1001,mode=0700 --entrypoint timeout "$signal" 45 /opt/hermes-signal/bin/signal-cli-run link -n ci-smoke 2>&1 || true)"
need "signal-cli link printed a device-link URI (libsignal loads, Signal is reachable)" grep -q '^sgnl://linkdevice' <<<"$out"
out="$(docker run --rm "${RO[@]}" --tmpfs /data/signal-cli:rw,uid=1001,gid=1001,mode=0700 --entrypoint timeout "$signal" 8 /opt/hermes-signal/bin/signal-container-entry 2>&1 || true)"
need "signal entrypoint parks until an account is linked" grep -q 'no account linked yet' <<<"$out"
out="$(docker run --rm "${RO[@]}" --tmpfs /data/signal-cli:rw,uid=1001,gid=1001,mode=0700 --entrypoint bash "$signal" -c 'mkdir -p /data/signal-cli/data; echo "{\"accounts\":[{\"path\":\"x\",\"number\":\"+15551234567\"}]}" > /data/signal-cli/data/accounts.json; signal-container-account')"
need "signal account lookup parses accounts.json" test "$out" = "+15551234567"
need "signal-proxy is valid Python" docker run --rm --entrypoint python3 "$signal" -c "import ast; ast.parse(open('/opt/hermes-signal/bin/signal-proxy').read())"

echo "== workload image: first create seeds the volume"
out="$(docker run --rm --entrypoint bash "$workload" -c 'hermes-bootstrap 2>&1')"; echo "$out"
need "bootstrap used the seed baked into the image" grep -q '^Seeded:' <<<"$out"
need "admin scripts are present" docker run --rm --entrypoint bash "$workload" -c 'for f in hermes-containers hermes-services hermes-signal hermes-autoupdate; do bash -n /opt/hermes-signal/bin/$f; done'
need "autoupdate computes next 01:00 PT window" docker run --rm --entrypoint bash "$workload" -c 'out="$(/opt/hermes-signal/bin/hermes-autoupdate --next)"; echo "$out"; grep -Eq "^[0-9]+ [0-9]{4}-[0-9]{2}-[0-9]{2} 01:00:00 P[SD]T$" <<<"$out"'
cid="$(docker create "$workload")"; mkdir -p "$tmp/home"
docker cp "$cid:/opt/hermes-seed/." "$tmp/home/"; docker rm "$cid" >/dev/null
chmod -R a+rwX "$tmp/home"

echo "== hermes container: starts from the seeded volume"
docker run -d --name smoke-hermes "${RO[@]}" -v "$tmp/home:/home/agent/.hermes" \
  -v hs-smoke-cache:/home/agent/.cache -v hs-smoke-local:/home/agent/.local -v hs-smoke-config:/home/agent/.config \
  -e HERMES_KIT_AUTOUPDATE=true "$hermes" >/dev/null
status=""
for _ in $(seq 1 30); do
  status="$(docker exec smoke-hermes supervisorctl -c /etc/hermes-signal/supervisord-hermes.conf status 2>/dev/null || true)"
  grep -Eq '^hermes-gateway +(RUNNING|STARTING|EXITED|BACKOFF)' <<<"$status" && break; sleep 2
done
echo "$status"
version="$(docker exec smoke-hermes hermes --version 2>&1 | head -n1)"; echo "installed: $version"
if [ -n "$expect" ] && ! grep -qF "${expect#v}" <<<"$version"; then
  echo "::warning::latest release is $expect but the seeded Hermes reports: $version"
fi
need "hermes-gateway supervised" grep -Eq '^hermes-gateway +(RUNNING|STARTING|EXITED|BACKOFF)' <<<"$status"
need "telemetry question answered (off)" grep -q '^telemetry:' "$tmp/home/config.yaml"
need "gateway run --external-supervisor exists" grep -q -- '--external-supervisor' <<<"$(docker exec smoke-hermes hermes gateway run --help 2>&1)"
need "update --yes exists" grep -q -- '--yes' <<<"$(docker exec smoke-hermes hermes update --help 2>&1)"
need "chat --oneshot exists" grep -q -- '--oneshot' <<<"$(docker exec smoke-hermes hermes chat --help 2>&1)"
need "agent has no root, sudo or docker" bash -c "[ \"\$(docker exec smoke-hermes id -u)\" = 1000 ] && ! docker exec smoke-hermes sh -c 'command -v sudo docker' >/dev/null 2>&1"
docker rm -f smoke-hermes >/dev/null; docker volume rm -f hs-smoke-cache hs-smoke-local hs-smoke-config >/dev/null 2>&1 || true

echo "== browser image: Chromium's libraries resolve and it runs"
chrome_in='f=$(find /opt/hermes-tools/chromium-*/ -maxdepth 3 -type f -name chrome | head -n1); echo "$f"'
BR=(docker run --rm "${RO[@]}" -v "$tmp/home/tools:/opt/hermes-tools:ro" --entrypoint bash "$browser" -c)
chrome="$("${BR[@]}" "$chrome_in")"
need "Chromium found in the mounted tools" test -n "$chrome"
missing="$("${BR[@]}" "ldd $chrome 2>&1 | grep -c 'not found' || true")"
need "no unresolved shared libraries" test "$missing" = 0
need "chrome --version runs" "${BR[@]}" "$chrome --version"
need "cdp-forward is valid Python" "${BR[@]}" "python3 -c \"import ast; ast.parse(open('/opt/hermes-signal/bin/cdp-forward').read())\""
need "browser entrypoint syntax is valid" "${BR[@]}" "bash -n /opt/hermes-signal/bin/browser-container-entry"
# Chromium with its own sandbox on needs the user namespaces the seccomp profile allows; some CI hosts
# (AppArmor-restricted userns) refuse them, so this is reported, not enforced (the sandbox check does it).
if docker run --rm --cap-drop ALL --security-opt no-new-privileges --security-opt "seccomp=$here/../base/etc/seccomp-chromium.json" \
     --read-only --tmpfs /tmp:rw,exec,nosuid,size=512m --shm-size 512m -v "$tmp/home/tools:/opt/hermes-tools:ro" --entrypoint bash "$browser" \
     -c "$chrome --headless=new --disable-gpu --user-data-dir=/tmp/p --dump-dom about:blank 2>&1 | grep -q '<html'"; then
  echo "ok    Chromium runs headless with its own sandbox on"
else
  echo "::warning::Chromium did not run with its sandbox on on this host (check on a real sandbox: hermes-containers check)"
fi
echo "smoke test passed"
