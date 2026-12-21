# Architecture & Hardening

## Container isolation

Any agent with a terminal and a messaging channel can be prompt-injected. `hermes-signal` separates the agent, your Signal identity keys, and Chromium into distinct, locked-down containers inside a single Docker Sandbox microVM:

```
┌ sandbox (microVM, thin admin plane: <5 MB on top of sbx/shell) ───────────────────────┐
│  admin plane: kit hooks, `sbx exec` shell, `hermes` launcher, `hermes-autoupdate`     │
│                                                                                        │
│  ┌ hs-hermes ────────────┐ http://signal:8080 ┌ hs-signal ───────────┐                │
│  │ DHI Python 3.14       │ ─────────────────▶ │ DHI Java 25          │                │
│  │ immutable Hermes at   │   (filtered by     │ signal-cli + proxy   │                │
│  │ /opt/hermes-agent;    │    signal-proxy)   │ uid 1001; owns keys  │                │
│  │ ~/.hermes + workspace │                    │ on sandbox/cloud vol │                │
│  └───────────┬───────────┘                    └──────────────────────┘                │
│              │ DevTools (CDP) :9222 (optional; browser=false disables)                │
│  ┌ hs-browser ▼──────────┐                                                             │
│  │ DHI Debian 13 +       │   All containers: read-only rootfs · --cap-drop ALL ·      │
│  │ native Chromium       │   no-new-privileges · pids/memory limits · non-root        │
│  │ (on-demand, stops     │   Egress: ONLY the sandbox proxy (host iptables rules),    │
│  │ after 5m idle, own    │   so network policy and credential injection apply to all  │
│  │ sandbox ON, zero      │                                                             │
│  │ Hermes files mounted) │                                                             │
│  └───────────────────────┘                                                             │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

- **Thin workload image (~288 MB compressed, ~1.2 MB over `sbx/shell`):** `base/Dockerfile` installs only `qrencode`, `PyYAML` (for `docker/inference`'s Hermes adapter), and ~20 KB of admin-plane scripts. No multi-GB seed copy on boot — cloud creates finish in ~10–12 seconds even on 1 vCPU / 2 GiB.
- **Immutable Hermes runtime:** `hs-hermes` is built `FROM dhi.io/python:3.14-debian13-dev` with Hermes Agent installed read-only at `/opt/hermes-agent/.venv`. Only user state (`config.yaml`, `.env`, skills, memories, cron, SQLite DBs) is writable in `~/.hermes`.
- **Self-contained optional browser:** `hs-browser` is built `FROM dhi.io/debian-base:trixie-dev` with native multi-arch `chromium-headless-shell` (`/usr/lib/chromium/chromium-headless-shell`), imports the sandbox egress proxy CA into NSS, mounts zero files from `~/.hermes`, keeps Chromium's own renderer sandbox ON via `base/etc/seccomp-chromium.json`, and shuts down after 5 minutes idle (~10 MB idle RAM). Set `--kit-arg hermes-signal.browser=false` to skip it completely.
- **Process model:** The startup hook launches active containers in the background. Inside `hs-hermes`, `supervisord` runs the Hermes gateway with `--external-supervisor` (exit 78 parks cleanly until Signal is linked).

## Docker Hub images & repo layout

Four public Docker Hub repositories (multi-arch `linux/amd64` + `linux/arm64`):

| Repo | Role |
|---|---|
| `mcavage/hermes-signal` | **The kit set to run** (`hermes-signal-workload` + `docker/inference`) |
| `mcavage/hermes-signal-workload` | Workload kit only (bring your own model mixin) |
| `mcavage/hermes-signal-base` | Thin workload image (`sbx/shell` + admin plane) |
| `mcavage/hermes-signal-runtime` | Container images tagged `hermes`, `signal`, and `browser` |

Tags: `latest`, `YYYYMMDD`, the kit version (`3.0.0`), and `fp-<hash>` (content fingerprint of Hermes release + base image digests + repo files).

```
base/                 Dockerfiles (workload + hermes/signal/browser), admin scripts, seccomp
kit/                  workload kit descriptor (v3) + tiny image-pinning Dockerfile
kit-set/              runnable kit set: workload + docker/inference
scripts/              setup-cloud.sh, setup-rotator.sh, rotate-cloud-sandbox.sh, smoke.sh
skills/               agentskills.io skill (skills/hermes-signal/SKILL.md)
docs/                 architecture, operations, security
hub/                  Docker Hub overview pages
.github/workflows/    daily publish + smoke tests + kit-tck validation
```

## What's hardened and what's not

| Layer | Base & details |
|---|---|
| **Workload image** | `docker.io/sbx/shell` (DHI Debian 13), pinned by digest, + `qrencode`, `PyYAML`, and admin scripts. |
| **`hs-hermes`** | `dhi.io/python:3.14-debian13-dev`, pinned by digest. `apt` prefers `+dhi` hardened packages. |
| **`hs-signal`** | `dhi.io/eclipse-temurin:25-jdk-dev` (Java 25), pinned by digest. |
| **`hs-browser`** | `dhi.io/debian-base:trixie-dev`, pinned by digest, + Debian 13 `chromium-headless-shell` (`+dhi` shared libs) + `libnss3-tools`. |
| **Not hardened** | `signal-cli` and the aarch64 `libsignal` binary (SHA-256 checksum-pinned downloads), and Hermes's PyPI wheels installed into `/opt/hermes-agent/.venv`. |

Building locally requires a free Docker login to `dhi.io`; running the published images does not.

## Daily build & publish pipeline

`.github/workflows/publish.yml` runs every day at `05:23 UTC` (plus on pushes to `main` and manual dispatch):

1. Resolves latest `NousResearch/hermes-agent` release and current digests of `sbx/shell`, `dhi.io/python:3.14-debian13-dev`, `dhi.io/debian-base:trixie-dev`, and `dhi.io/eclipse-temurin:25-jdk-dev`.
2. Skips publishing if the content fingerprint `fp-<hash>` is already published.
3. Builds all four images natively on `ubuntu-24.04` (`amd64`) and `ubuntu-24.04-arm` (`arm64`).
4. Runs `scripts/smoke.sh` on both architectures (verifying `signal-cli`, `hermes-bootstrap`, `hermes-python`, `hs-hermes` gateway + CLI flags + non-root lockdown, and `hs-browser` sandboxed headless Chromium). A broken upstream release stops the publish.
5. Publishes multi-arch manifests, builds the workload kit and kit set, and validates both with `kit-tck validate`.

## Run your own publisher

Fork the repo, then configure Actions secrets/variables:

- Secret `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN` (repo read/write; also used for `dhi.io` login).
- Variable `DOCKERHUB_NAMESPACE` (optional, if different from `DOCKERHUB_USERNAME`).
- Secret `DOCKERHUB_ADMIN_TOKEN` (optional, for `hub-readme.yml`).

Make the four Docker Hub repos public so both the web console and the in-sandbox Docker engine can pull anonymously.
