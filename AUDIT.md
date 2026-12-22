# Audit against Docker Sandboxes (December 2026)

> **Historical note:** The audit log below records initial v3.0.0 kit conformance checks (pre-container-only / pre-Lightpanda / pre-sidecars). For current architecture, security controls, and test coverage see [`docs/architecture.md`](docs/architecture.md), [`docs/security.md`](docs/security.md), [`docs/sidecars.md`](docs/sidecars.md), and [`TESTING.md`](TESTING.md).

Checked against: `sbx` v0.57.0 (v0.56.0 installed locally), Kit spec v3.0.0-m.14 and its `docker/sandbox-kit:3` frontend, the Kits docs, the capability-support page, and Hermes v1.0.7.

## Result

The kit conforms to the current v3 spec. `sbx kit validate ./kit` builds and validates it with the m.14 frontend. The audit found two real bugs, both fixed, and a few things only a real sandbox can confirm.

## Fixed

| Finding | Why it matters | Fix |
|---|---|---|
| **Startup hook env is deny-by-default.** `lifecycle@1` gives a hook only the env it declares plus `PATH/HOME/HOSTNAME/TERM/PWD`, not the image's `ENV`. The startup hook didn't list `SSL_CERT_FILE` or `REQUESTS_CA_BUNDLE`. | supervisord, and so the gateway, would run without the CA bundle. Python then wouldn't trust the sandbox proxy CA, and proxied model calls and `hermes update` would fail TLS. The install hook already listed them; the startup hook didn't. | `hermes-services start` exports the CA vars before starting supervisord, the hook declares them, and `hermes-signal doctor` checks the gateway process has them. |
| **The skills-sync startup hook had no proxy env.** | `git pull` at every start went direct, which a cloud sandbox with an enforced network policy may block. | Hook now declares the proxy and CA vars. |
| `hermes-signal.dockerfile` / `args.base` defaulted to `REPLACE_NAMESPACE`, which isn't a valid image name. | `docker buildx` warned `InvalidDefaultArgInFrom`, and a source build with no `--kit-arg base=` failed. | Real default `docker.io/mcavage/hermes-signal-base:latest`. **Change the namespace if your Hub account isn't `mcavage`.** |
| `BASE_IMAGE=docker.io/sbx/shell:latest` floats. `sbx/shell` was re-pushed (1.1.0) while this audit ran. | Unreviewed base changes in a published image. | CI resolves the digest, pins it, and rebuilds daily on the new one after the smoke test passes. |

## Checked and fine

| Area | Status |
|---|---|
| Descriptor grammar, `# syntax=docker/sandbox-kit:3` (floating `:3` = m.14) | Valid. |
| `sbx@1` (no config), `/bin/bash`, `/bin/sh`, `agent` user, `BASH_ENV` file | Provided by `sbx/shell`; `BASH_ENV=/etc/sandbox-persistent.sh` is a shipped file. |
| `credential@1`, `SBX_CRED_<SERVICE>_MODE` | The MODE vars aren't in the spec, but Docker's own `hermes-agent` and `codex-mixin` kits use them the same way. |
| Install/runtime network phases are exclusive (m.14 clarification) | The install list is a superset of what the install hooks fetch. Runtime list covers providers, Signal and update hosts. |
| `agent-context@1` and `@2` both declared, both optional | Matches Docker's own examples. The spec says a runtime must accept only one; sbx did (the kit validates). If a runtime accepted both, composition would be refused, so don't make either required. |
| `agent-sessions@1` | Declaration only in sbx ("accepted, not executed"). `@2` needs `{{.Prompt}}` in `resume`/`continue`; not worth switching until sbx runs these. |
| `volume@1` (local: kept across `sbx rm`; cloud: plain disk), `long-running@1` (local only, optional), `resources@1` | Match the support table. |
| Kit size limit (64 MiB, kit only; base is exempt) | Kit layer is a few KB. Console needs kit and base public. |
| Hermes CLI the kit relies on: `gateway run --external-supervisor` (exit 75 = restart), `update --yes/--check`, `chat --oneshot`, installer flags | Confirmed in the docs, and by `scripts/smoke.sh` against v1.0.7. |
| signal-cli 0.14.11 and libsignal 0.108.8 pins | Both are the latest bundled pair; the build checks they match. |

## Found later

- **`docker/inference` mixin failed on this kit** (`Hermes managed setup needs its YAML library`): its Hermes adapter needs `hermes_yaml` (ruamel), which only lives in Hermes's PM environment, and looks for Python at `/opt/hermes-agent/app/.venv/bin/python`. Fixed with a wrapper at that path (`base/etc/hermes-python`). Verified: the mixin applies, `config.yaml` gets `custom:docker-managed`, `hermes-cred-resolve` leaves it alone. A live model call wasn't made (no sbx-login binding here).
- The kit now also `provides` `hermes-agent`, the name the mixin's `integrates` list matches.
- The seeded published image installs in a real sandbox in ~14 s (`Install Hermes into ~/.hermes`), versus ~5 min for the upstream installer.

## Container isolation (`isolation=containers`), verified in real sandboxes

Cloud sandbox created from the published kit, plus a local sandbox with the same scripts:

- Three containers (hermes, signal, browser), each read-only, `cap_drop ALL`, no-new-privileges, non-root, no Docker socket; `hermes-containers check` runs 26 checks from inside and all pass.
- Direct internet from the containers is dropped by host firewall rules (curl times out); egress through the sandbox proxy works (cloud proxy is a virtual IP, local is a named gateway; both handled).
- A model call from the locked-down Hermes container through the credential proxy returned a reply. Chromium renders pages (in the browser container, with its own sandbox on: renderers have seccomp filters). `hermes-signal link` prints the QR from the signal container. `docker/inference` configures Hermes through the container.
- Things found and fixed on the way: signal-cli reads an env var named `SIGNAL_CLI_CONFIG`; Docker tmpfs mounts are `noexec` by default (breaks libsignal's native library); Hermes's Chromium had no shared libraries in the image (browser tools never worked, in either mode); Docker creates missing bind sources as root; cloud creation has a startup deadline shorter than the first image pull, so the start runs in the background and the launcher waits.
- Security rule enforced in code: the admin plane (hooks, launcher, `hermes-signal`) never executes anything from the volume the agent can write; once the hermes container has ever started (marker in the signal data directory, which the agent can't reach), even `docker/inference`'s adapter runs via `docker exec`.
- Not covered: a compromised agent can still use the unauthenticated signal-cli API while the sandbox runs; the allowlist lives in Hermes's own config; container escape needs a kernel/runc bug, which is the actual boundary.

## Open: needs a real sandbox

1. **A real sandbox on the published, seeded image.** The seed copy into a real `~/.hermes` volume is only tested in plain Docker so far.
2. **Startup hooks run alongside the agent locally**, so the TUI can start a moment before supervisord. The `hermes` shim handles the gateway subcommands; nothing else depends on the order.
4. **Cloud:** credentials and network policy are "limited" there, and `agent-skills`, `long-running`, `host-mount` aren't supported (the kit doesn't require them).
5. **Real Signal link** and a **real cross-version `hermes update`** (the daily job exercises the latter).

## Verified in this audit (arm64 Mac, Docker Desktop, sbx v0.56)

- **Real `sbx create ./kit`** (local, base without the Hermes seed so the installer ran under the real install-phase network policy): both startup hooks ran, Hermes v1.0.7 installed, `hermes-cred-resolve` read the real `SBX_CRED_*_MODE` vars, the gateway process had `HTTPS_PROXY` and `SSL_CERT_FILE`, `chat.signal.org` was reachable through the egress proxy, and `hermes chat --oneshot` completed a model call through the credential proxy.

- Base image builds natively for linux/arm64 (libsignal aarch64 path included).
- `scripts/smoke.sh`: `signal-cli link` prints a device-link URI (JNI loads, Signal reachable); Hermes v1.0.7 installs with the kit's flags; supervisord runs `hermes-autoupdate`, the gateway, and parks signal-cli.
- Seeded base (Hermes baked in, ~6 GB uncompressed) passes the same smoke test, including `hermes update --check` on the copied checkout.
- Not run locally: the amd64 build, a real sandbox on the *seeded* image (a local source build exports the whole 6 GB image and Docker Desktop dropped the connection; a published image doesn't have that problem), a Signal link, and the GitHub Actions workflow itself (`actionlint` is clean).
