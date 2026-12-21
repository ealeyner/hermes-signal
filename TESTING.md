# Verification & Testing (v3.0.0)

## Automated CI verification

Every push and daily scheduled build in [`.github/workflows/publish.yml`](.github/workflows/publish.yml) runs on both `linux/amd64` (`ubuntu-24.04`) and `linux/arm64` (`ubuntu-24.04-arm`):

1. Builds all four images from digest-pinned bases (`sbx/shell`, `dhi.io/python:3.14-debian13-dev`, `dhi.io/eclipse-temurin:25-jdk-dev`, `dhi.io/debian-base:trixie-dev`).
2. Runs [`scripts/smoke.sh`](scripts/smoke.sh) against all four images before pushing:
   - **signal:** Java 25, `libsignal` native library loads on both architectures, `signal-cli link` connects to Signal and emits a `sgnl://linkdevice` URI, entrypoint parks when unlinked, `signal-proxy` Python syntax valid.
   - **workload:** thin admin plane (~1.2 MB over `sbx/shell`, no `/opt/hermes-seed`), `hermes-bootstrap` prepares `~/.hermes` sub-second, `/opt/hermes-agent/app/.venv/bin/python` imports `yaml` for `docker/inference`, all admin scripts pass `bash -n`, `hermes-autoupdate --next` computes the `00:30 PT` window.
   - **hermes:** DHI Python 3.14, `hermes-gateway` supervised under `supervisord`, telemetry answered off, `--external-supervisor` / `--oneshot` / `acp` flags present, uid `1000` with no root/`sudo`/`docker`.
   - **browser:** native Debian 13 `/usr/bin/chromium`, `cdp-forward` valid Python, headless launch with Chromium's own sandbox under `base/etc/seccomp-chromium.json`.
3. Publishes multi-arch manifests, builds `hermes-signal-workload` and `hermes-signal`, and validates both with `kit-tck validate`.

## Live cloud verification (2026-12-21, v3.0.0)

Verified end-to-end on Docker Cloud Sandboxes (`--type micro`, 1 vCPU / 2 GiB — same dimensions as the sbx+ `included` shape) from published `mcavage/hermes-signal:latest` with zero extra flags:

- **Create time:** 11–12s (`sbx --cloud run --detach --type micro mcavage/hermes-signal:latest`).
- **Disk usage (all 3 containers pulled & running):** 2.9 GB / 9.9 GB (30% used, 7.0 GB free).
- **Memory usage (all 3 containers idle):** 286 MB / 1,994 MB (1,708 MB available).
- **Lockdown & health (`hermes-signal doctor`):** 26/26 container lockdown checks passed (read-only rootfs, `cap_drop ALL`, non-root, no Docker socket, direct internet dropped for `hs-hermes` and `hs-signal`, proxy egress working, `hs-browser` Chromium renderer seccomp sandbox active over DevTools, `hs-hermes` running `Hermes Agent v1.0.8` on DHI Python 3.14, `gateway RUNNING` with `HTTPS_PROXY`, `auto-update` scheduled for `00:30 America/Los_Angeles`).
- **Live inference (`hermes chat --oneshot`):** completed via Docker AI Models (`docker/inference` host proxy, zero API keys in sandbox).
- **Auto-updater (`hermes-autoupdate --now`):** queried Docker Hub Registry v2 manifest digests through the sandbox proxy for all runtime containers and the root `WORKLOAD_IMAGE`.

## Running tests locally

### Smoke-test a local build (amd64 or arm64)

Requires `docker login dhi.io` (free Docker account) to pull `dhi.io/*` bases:

```bash
docker buildx build base/ --load -t workload-test
docker buildx build base/ -f base/Dockerfile.hermes --build-arg HERMES_RELEASE=v1.0.8 --load -t hermes-test
docker buildx build base/ -f base/Dockerfile.signal --load -t signal-test
docker buildx build base/ -f base/Dockerfile.browser --load -t browser-test
scripts/smoke.sh workload-test hermes-test signal-test browser-test v1.0.8
```

### Validate kit descriptors

```bash
sbx kit validate ./kit
sbx kit validate ./kit-set
sbx kit inspect ./kit-set
```

### Dry-run cloud setup and rotator scripts

```bash
shellcheck -x scripts/setup-cloud.sh scripts/setup-rotator.sh scripts/rotate-cloud-sandbox.sh
scripts/setup-cloud.sh --dry-run
scripts/setup-cloud.sh --dry-run --no-rotator
```

### Live cloud smoke test (`--type micro`, 1 vCPU / 2 GiB)

```bash
sbx --cloud run --detach --type micro --name hermes-smoke mcavage/hermes-signal:latest
sbx --cloud exec hermes-smoke hermes-containers ensure
sbx --cloud exec hermes-smoke hermes-signal doctor
sbx --cloud exec hermes-smoke hermes chat --oneshot --query "Reply with just PONG"
sbx --cloud rm --force hermes-smoke
```
