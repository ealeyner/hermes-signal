#!/bin/bash
# Smoke-test a build of the four images the way the kit uses them (no Docker-in-Docker):
#   workload  thin sbx/shell admin plane: sub-second bootstrap, YAML Python for docker/inference, scripts
#   hermes    DHI Python 3.14 + immutable Hermes: answers telemetry, supervises the gateway
#   signal    DHI Java 25 + signal-cli: loads libsignal, reaches Signal, parks until linked
#   browser   DHI Debian 13 + native Chromium: self-contained, sandboxed headless launch
#
#   scripts/smoke.sh <workload> <hermes> <signal> <browser> [expected-hermes-release]
# Used by CI (.github/workflows/publish.yml); also runs locally on a built set.
set -euo pipefail

workload="${1:?usage: smoke.sh <workload> <hermes> <signal> <browser> [expected-hermes-release] [lightpanda]}"
hermes="${2:?}"; signal="${3:?}"; browser="${4:?}"; expect="${5:-}"; lightpanda="${6:-}"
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

echo "== signal image ($(docker run --rm --entrypoint java "$signal" -version 2>&1 | sed -n '1p'))"
out="$(docker run --rm "${RO[@]}" --tmpfs /data/signal-cli:rw,uid=1001,gid=1001,mode=0700 --entrypoint timeout "$signal" 45 /opt/hermes-signal/bin/signal-cli-run link -n ci-smoke 2>&1 || true)"
need "signal-cli link printed a device-link URI (libsignal loads, Signal is reachable)" grep -q '^sgnl://linkdevice' <<<"$out"
out="$(docker run --rm "${RO[@]}" --tmpfs /data/signal-cli:rw,uid=1001,gid=1001,mode=0700 --entrypoint timeout "$signal" 8 /opt/hermes-signal/bin/signal-container-entry 2>&1 || true)"
need "signal entrypoint parks until an account is linked" grep -q 'no account linked yet' <<<"$out"
out="$(docker run --rm "${RO[@]}" --tmpfs /data/signal-cli:rw,uid=1001,gid=1001,mode=0700 --entrypoint bash "$signal" -c 'mkdir -p /data/signal-cli/data; echo "{\"accounts\":[{\"path\":\"x\",\"number\":\"+15551234567\"}]}" > /data/signal-cli/data/accounts.json; signal-container-account')"
need "signal account lookup parses accounts.json" test "$out" = "+15551234567"
need "signal-proxy is valid Python" docker run --rm --entrypoint python3 "$signal" -c "import ast; ast.parse(open('/opt/hermes-signal/bin/signal-proxy').read())"

echo "== workload image: thin admin plane (no 3 GB seed)"
out="$(docker run --rm --entrypoint bash "$workload" -c '
  set -euo pipefail
  hermes-bootstrap 2>&1
  /opt/hermes-agent/app/.venv/bin/python -c "import yaml; print(\"yaml ok\")"
')"; echo "$out"
need "bootstrap prepared ~/.hermes cleanly" grep -q '^Hermes state directory ready:' <<<"$out"
need "hermes-python provides YAML for docker/inference" grep -q '^yaml ok$' <<<"$out"
need "no 3 GB seed left in workload image" docker run --rm --entrypoint bash "$workload" -c 'test ! -e /opt/hermes-seed'
need "admin scripts are present and valid" docker run --rm --entrypoint bash "$workload" -c 'for f in hermes-containers hermes-services hermes-signal hermes-autoupdate hermes-bootstrap; do bash -n /opt/hermes-signal/bin/$f; done && python3 -c "import ast; ast.parse(open(\"/opt/hermes-signal/bin/hs-cli-shim\").read())"'
need "autoupdate computes next 00:30 PT window" docker run --rm --entrypoint bash "$workload" -c 'out="$(/opt/hermes-signal/bin/hermes-autoupdate --next)"; echo "$out"; grep -Eq "^[0-9]+ [0-9]{4}-[0-9]{2}-[0-9]{2} 00:30:00 P[SD]T$" <<<"$out"'

echo "== hermes container: DHI Python 3.14 + immutable Hermes"
mkdir -p "$tmp/home"
docker run --rm -u root -v "$tmp/home:/home/agent/.hermes" --entrypoint sh "$workload" -c 'chown 1000:1000 /home/agent/.hermes && chmod 0700 /home/agent/.hermes'
docker run -d --name smoke-hermes "${RO[@]}" -v "$tmp/home:/home/agent/.hermes" \
  -v hs-smoke-cache:/home/agent/.cache -v hs-smoke-local:/home/agent/.local -v hs-smoke-config:/home/agent/.config \
  -e HERMES_KIT_AUTOUPDATE=true "$hermes" >/dev/null
status=""
for _ in $(seq 1 30); do
  status="$(docker exec smoke-hermes supervisorctl -c /etc/hermes-signal/supervisord-hermes.conf status 2>/dev/null || true)"
  grep -Eq '^hermes-gateway +(RUNNING|STARTING|EXITED|BACKOFF)' <<<"$status" && break; sleep 2
done
echo "$status"
version="$(docker exec smoke-hermes hermes --version 2>&1 | sed -n '1p')"; echo "installed: $version"
if [ -n "$expect" ] && ! grep -qF "${expect#v}" <<<"$version"; then
  echo "::warning::latest release is $expect but the packaged Hermes reports: $version"
fi
need "hermes-gateway supervised" grep -Eq '^hermes-gateway +(RUNNING|STARTING|EXITED|BACKOFF)' <<<"$status"
need "telemetry question answered (off)" docker exec smoke-hermes grep -q '^telemetry:' /home/agent/.hermes/config.yaml
need "gateway run --external-supervisor exists" grep -q -- '--external-supervisor' <<<"$(docker exec smoke-hermes hermes gateway run --help 2>&1)"
need "chat --oneshot exists" grep -q -- '--oneshot' <<<"$(docker exec smoke-hermes hermes chat --help 2>&1)"
need "acp subcommand exists" docker exec smoke-hermes hermes acp --help >/dev/null 2>&1
need "agent has no root, sudo or docker" bash -c "[ \"\$(docker exec smoke-hermes id -u)\" = 1000 ] && ! docker exec smoke-hermes sh -c 'command -v sudo docker' >/dev/null 2>&1"
docker rm -f smoke-hermes >/dev/null; docker volume rm -f hs-smoke-cache hs-smoke-local hs-smoke-config >/dev/null 2>&1 || true

echo "== browser image: self-contained Chromium Headless Shell on DHI Debian 13"
BR=(docker run --rm "${RO[@]}" --entrypoint bash "$browser" -c)
need "Chromium Headless Shell binary present" "${BR[@]}" 'test -x /usr/lib/chromium/chromium-headless-shell'
need "chromium-headless-shell --version runs" "${BR[@]}" '/usr/lib/chromium/chromium-headless-shell --version'
need "certutil (NSS proxy CA trust) present" "${BR[@]}" 'command -v certutil >/dev/null'
need "cdp-forward is valid Python" "${BR[@]}" "python3 -c \"import ast; ast.parse(open('/opt/hermes-signal/bin/cdp-forward').read())\""
need "browser entrypoint syntax is valid" "${BR[@]}" "bash -n /opt/hermes-signal/bin/browser-container-entry"
# Chromium with its own sandbox on needs the user namespaces the seccomp profile allows; some CI hosts
# (AppArmor-restricted userns) refuse them, so this is reported, not enforced (the sandbox check does it).
if docker run --rm --cap-drop ALL --security-opt no-new-privileges --security-opt "seccomp=$here/../base/etc/seccomp-chromium.json" \
     --read-only --tmpfs /tmp:rw,exec,nosuid,size=512m --shm-size 512m --entrypoint bash "$browser" \
     -c "/usr/lib/chromium/chromium-headless-shell --disable-gpu --user-data-dir=/tmp/p --dump-dom about:blank 2>&1 | grep -q '<html'"; then
  echo "ok    Chromium Headless Shell runs with its own sandbox on"
else
  echo "::warning::Chromium Headless Shell did not run with its sandbox on on this host (check on a real sandbox: hermes-containers check)"
fi

if [ -n "$lightpanda" ]; then
  echo "== lightpanda image: self-contained Lightpanda on DHI Debian 13"
  LP=(docker run --rm "${RO[@]}" --entrypoint bash "$lightpanda" -c)
  need "Lightpanda binary present" "${LP[@]}" 'test -x /usr/local/bin/lightpanda'
  need "lightpanda version runs" "${LP[@]}" 'LIGHTPANDA_DISABLE_TELEMETRY=true /usr/local/bin/lightpanda version'
  need "lightpanda entrypoint syntax is valid" "${LP[@]}" 'bash -n /opt/hermes-signal/bin/lightpanda-container-entry'
fi
echo "smoke test passed"
