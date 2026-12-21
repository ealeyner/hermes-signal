# hermes-signal

[![Docker Hardened Images](https://img.shields.io/badge/Docker_Hardened_Images-free_%26_open_source-2496ED?style=flat-square&logo=docker&logoColor=white)](https://www.docker.com/products/hardened-images/)
[![publish](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml/badge.svg)](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green?style=flat-square)](LICENSE)

An always-on [Hermes Agent](https://hermes-agent.nousresearch.com/) you can text on **Signal**, as a [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/) kit. It runs locally or in the cloud, keeps itself up to date, uses Docker AI Models (no personal API keys in the sandbox), and runs Hermes, signal-cli and Chromium in separate locked-down containers.

- **Lean & fast to boot.** The workload image adds <5 MB on top of `sbx/shell` (no multi-GB seed copy on create). Hermes itself is packaged read-only on `dhi.io/python:3.14-debian13-dev`, while user state stays in `~/.hermes`.
- **Daily security & image auto-upgrades.** CI checks daily for security updates across `sbx/shell`, DHI Python/Debian/Java, and Hermes releases. Every day at 01:00 Pacific, the sandbox checks for newer `hermes`, `signal`, and `browser` images, pulls and rolls them automatically, and messages you on Signal if the root `sbx/shell` VM image has moved forward.
- **Signal that works.** signal-cli 0.14 (DHI Java 25, arm64 libsignal included), linked as a secondary device, in its own container.
- **No personal keys.** Models come from Docker AI Models via the `docker/inference` mixin, which the kit set bundles. The sandbox holds none of your provider keys.
- **Isolated by default.** Hermes, signal-cli and optional Chromium each get their own DHI-based image and a read-only, capability-free, non-root container, firewalled to the sandbox proxy. The Signal keys and Chromium never share a filesystem with the agent. [Details below](#isolation-hermes-signal-and-the-browser-in-separate-containers).
- **On Docker Hardened Images.** Each container's image is built `FROM` a [DHI](https://www.docker.com/products/hardened-images/) base (free; `dhi.io`) and installs Docker's hardened system packages where they exist ([details](#whats-hardened-and-whats-not)).
- **Fresh and tested.** Images are checked every day against the latest Hermes release, `sbx/shell`, and DHI bases, smoke-tested on amd64 and arm64, and only then published.

## Quick start

```bash
sbx login                                   # Docker AI Models bill to your Docker account
sbx run --name hermes mcavage/hermes-signal:latest
```

| Where | How |
|---|---|
| Local | the command above |
| Cloud | `sbx --cloud run mcavage/hermes-signal:latest` |
| Web console | New → add a public kit → `mcavage/hermes-signal:latest` |
| 24/7 on sbx+ | `sbx run --type included --ttl none --name hermes-24x7 --cloud mcavage/hermes-signal` |

Add your skills with `--kit-arg hermes-signal.skillsRepo=https://github.com/<you>/skills`. The first start pulls the container image into the sandbox's Docker engine, so give it a few minutes before the first `hermes` attach.

In cloud sandboxes `~/.hermes` and the Signal data live on the sandbox's own disk by default (the `kit storage … is not provisioned for cloud sandboxes` warning is expected): they survive stop and resume, and go when the sandbox is deleted. Cloud sandboxes allow one 89 MB managed volume (`-v`); mount it at `/var/lib/hermes-signal` so Signal keys live on it directly and Hermes's compact user state (~3.5 MB: skills, memories, cron, scripts, config, `.env`, DBs) auto-saves to it every 30 min and auto-restores on recreate — while the 3.6+ GB runtime stays on the sandbox's 9.9 GB root disk:

```bash
sbx --cloud volume create hermes-data
sbx --cloud run --type included --ttl none --name hermes-24x7 \
  -v hermes-data:/var/lib/hermes-signal \
  mcavage/hermes-signal:latest
```

Cloud volumes save a snapshot when the sandbox exits, so always run `sbx --cloud stop hermes-24x7` before removing and recreating it (and `hermes-signal save` flushes state immediately if needed). You can also take a portable ~10–15 MB backup of Hermes state + Signal keys (excluding disposable caches) any time with `hermes-signal backup` and restore it into a new sandbox with `hermes-signal restore <archive.tar.gz>`.

### Unattended root VM rotation (optional)

Your container images (`hs-hermes`, `hs-signal`, `hs-browser`) already auto-upgrade in place every day at **00:30 PT** (configurable via `autoUpdateTime` and `autoUpdateTz`). When the root VM image (`sbx/shell` DHI base) moves forward, the sandbox alerts you on Signal. If you also want the root VM itself rotated hands-free — without ever putting Docker Cloud credentials inside your Hermes sandbox — create a separate, locked-down `shell` schedule in your own Docker Sandboxes account at **01:00 PT** (30 minutes after container auto-updates finish, so they never collide; adjust `--cron` and `--timezone` if you customized `autoUpdateTime`/`autoUpdateTz`):

```bash
# Store your Docker username/PAT in a local env file (never commit it)
cat > /tmp/rotate.env <<'EOF'
DOCKER_USERNAME=<your-docker-username>
DOCKER_PAT=<your-docker-pat>
SANDBOX_NAME=hermes-24x7
SANDBOX_VOLUME=hermes-data
SANDBOX_TYPE=included
SANDBOX_TTL=none
SANDBOX_KIT=mcavage/hermes-signal:latest
# Optional: preserve any custom kit args (space-separated)
# SANDBOX_KIT_ARGS="hermes-signal.autoUpdateTime=00:30 hermes-signal.autoUpdateTz=America/Los_Angeles"
EOF

sbx --cloud schedule create shell \
  --name rotate-hermes \
  --cron "0 1 * * *" \
  --timezone America/Los_Angeles \
  --type micro \
  --env-file /tmp/rotate.env \
  --allow-network raw.githubusercontent.com:443 \
  --allow-network github.com:443 \
  --allow-network objects.githubusercontent.com:443 \
  --allow-network release-assets.githubusercontent.com:443 \
  --allow-network api.sandboxes-cloud.docker.com:443 \
  --allow-network hub.docker.com:443 \
  --allow-network api.docker.com:443 \
  --allow-network login.docker.com:443 \
  --allow-network auth.docker.io:443 \
  --allow-network registry-1.docker.io:443 \
  --command 'curl -fsSL https://raw.githubusercontent.com/mcavage/hermes-signal/main/scripts/rotate-cloud-sandbox.sh | bash'

rm -f /tmp/rotate.env
```

On nights when `sbx/shell` hasn't changed, [`scripts/rotate-cloud-sandbox.sh`](scripts/rotate-cloud-sandbox.sh) exits in ~2 seconds without touching your sandbox. When a newer root image is published, it runs `hermes-signal save`, stops the sandbox and waits until `stopped` (so `/var/lib/hermes-signal` snapshots cleanly), removes it, and recreates it detached with the same name, volume, and kit args. Because it runs in an ephemeral `shell` sandbox with no LLM and no Signal access, your Hermes sandbox stays completely credential-free. (Pin the URL to a commit SHA instead of `main` if you want immutable script pinning.)

## Link Signal

From the sandbox shell (`sbx exec -it hermes bash`):

```bash
hermes-signal link +15551234567                  # scan the QR: Signal → Settings → Linked devices
hermes-signal allow +15551234567,+15557654321    # who may talk to the bot
hermes-signal doctor                             # end-to-end health check
```

Use a **dedicated number** if you can. Linking your own account (and talking to the bot through *Note to Self*) works, but the sandbox then becomes a full second device on your account. Without an allowlist, unknown senders get a pairing code (`hermes pairing approve signal CODE`). The Signal data lives on the sandbox's disk and is deleted with it; `hermes-signal reset` forgets the link sooner.

## Isolation: Hermes, Signal and the browser in separate containers

The agent can be prompt-injected (any agent with a terminal and a chat channel can), so the Signal identity keys and the browser never share a filesystem with it.

```
┌ sandbox (microVM, Docker engine) ─────────────────────────────────────────────────────┐
│  admin plane: the kit's hooks, `sbx exec` shell, `hermes` launcher. Owns docker.sock   │
│                                                                                        │
│  ┌ hs-hermes ────────────┐ http://signal:8080 ┌ hs-signal ─────────┐                   │
│  │ Hermes gateway, TUI,  │ ─────────────────▶ │ signal-cli daemon  │                   │
│  │ cron                  │                    │ uid 1001; owns the │                   │
│  │ ~/.hermes + workspace │                    │ identity keys, on  │                   │
│  └───────────┬───────────┘                    │ the sandbox disk   │                   │
│              │ DevTools (CDP) :9222           └────────────────────┘                   │
│  ┌ hs-browser ▼──────────┐                                                             │
│  │ Chromium (on-demand,  │   all three: read-only rootfs · no capabilities ·           │
│  │ stops after 5m idle), │   no-new-privileges · pids/memory limits · non-root         │
│  │ own sandbox on, none  │   egress: ONLY the sandbox proxy (host firewall rules), so  │
│  │ of Hermes's files     │   the sandbox network policy and credential injection apply │
│  └───────────────────────┘                                                             │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

- **Keys:** the agent's container has no Docker socket, no root and no capabilities, can't read the Signal data, and can reach only the proxy, `signal:8080` and the browser. Direct internet from the containers is dropped.
- **Browser:** Chromium runs apart from Hermes with its own sandbox on (a seccomp profile based on Docker's default allows exactly the namespaces it needs), a throwaway profile, and none of Hermes's files. Hermes drives it over DevTools (`BROWSER_CDP_URL`).
- **Design rule:** the admin plane (hooks, the launcher, `hermes-signal`, `hermes-containers`) owns the Docker socket, so it never executes anything the agent can write (`~/.hermes`, the workspace). Anything that must run Hermes code goes through `docker exec` in its container.
- **Not covered:** a compromised agent can still use the signal-cli API while the sandbox runs (it has no authentication), can read cookies of anything the browser is logged into (Hermes's `browser_cdp` tool exposes them), and can edit its own allowlist. Keep the browser logged out of anything sensitive and use a dedicated Signal number.

Operate it from the sandbox shell:

```bash
hermes-signal doctor              # includes the lockdown, checked from inside the containers
hermes-containers status | logs signal|hermes|browser | shell <name> | restart
hermes-signal upgrade             # pull the newest published image and recreate (Hermes's state is in the volume)
```

`hermes` in the sandbox shell attaches your terminal to the hermes container, so `sbx run` and `hermes acp` work as usual. The agent has no `sudo`/`apt` inside its container. The three images total about 1.9 GB on disk (about 0.7 GB each to pull) and the sandbox's Docker engine has room for one set at a time (`upgrade` removes the old ones first).

## Models and keys

The sandbox holds none of your own provider keys. `docker/inference` (bundled in the kit set) points Hermes at Docker AI Models (`provider: custom:docker-managed`) and a proxy-managed `sbx login` credential. To use something else, run `hermes model` inside the container (a key you enter there lives in the sandbox, in `~/.hermes/.env`; the network policy allows Nous Portal and OpenRouter-style hosts but not the major provider APIs by default).

Hermes asks "Help improve Hermes?" on first use; the kit answers it **off** so nothing is collected or sent (`hermes setup telemetry` changes it).

## Configuration

Pass with `--kit-arg hermes-signal.<name>=<value>`.

| Argument | Default | |
|---|---|---|
| `autoUpdate` | `true` | check daily (default `00:30` PT) for newer DHI container images (auto-upgrades containers) and notify on Signal if the root `sbx/shell` image moved forward |
| `autoUpdateTime` | `00:30` | daily time (`HH:MM`, 24h in `autoUpdateTz`) for in-place container updates (default `00:30` so an optional `01:00` root-VM rotator never collides) |
| `autoUpdateTz` | `America/Los_Angeles` | IANA timezone for `autoUpdateTime` |
| `browser` | `true` | run the isolated Chromium browser container (`false` skips pulling/running `hs-browser` for leaner pulls and lower memory) |
| `signalMode` | `note-to-self` | `note-to-self` filters `hs-signal` so Hermes only ever sees/sends Note-to-Self messages and cannot read other chats, contacts, or groups; set `all` for a dedicated bot number |
| `skillsRepo`, `skillsRef` | empty | an [agentskills.io](https://agentskills.io) repo mounted into Hermes and fast-forwarded on each start if clean |

## Day 2

| Task | Command |
|---|---|
| Check & apply image updates now | `hermes-signal update` (auto-runs daily at 01:00 PT; upgrades containers and checks root `sbx/shell`) |
| Force-pull & recreate containers | `hermes-signal upgrade` |
| Status / logs | `hermes-signal status` · `hermes-signal logs gateway\|signal\|browser\|bootstrap\|autoupdate` |
| Restart | `hermes gateway restart` · `hermes-signal restart signal\|browser\|gateway\|all` |
| Backup / migrate state + Signal keys | `hermes-signal backup` → `sbx --cloud cp` → `hermes-signal restore <archive.tar.gz>` |
| Change kit behaviour | edit the descriptor → rebuild → create a **new** sandbox (a restart doesn't re-read the kit) |

## Skills

`skillsRepo` mounts a skills repo (agentskills.io `SKILL.md` format) via Hermes's `skills.external_dirs`. `hermes-skills-sync` clones it to `~/.hermes/external-skills/` and fast-forwards it on each start, but only if the checkout is clean: Hermes can patch external skills in place, in which case the sync stops and tells you to review `git diff`. Skills Hermes writes itself live separately in `~/.hermes/skills/`.

## Updates and releases

| What | How | Cadence |
|---|---|---|
| Container images in a running sandbox | admin-plane `hermes-autoupdate` checks Docker Hub digests for `hermes`, `signal`, and `browser` (if enabled), upgrades changed containers in place, and notifies on Signal if the root `sbx/shell` image moved forward | daily at 01:00 PT (retries hourly up to 2× on failure) |
| Published images | `.github/workflows/publish.yml`: check daily for security updates across `sbx/shell`, DHI Python 3.14 / Debian 13 / Java 25, and the latest Hermes release → smoke test on amd64 and arm64 → publish → `kit-tck validate` | daily at 05:23 UTC, on pushes, on demand |

Four Docker Hub repos: `mcavage/hermes-signal` (the kit set to run: workload + `docker/inference`), `mcavage/hermes-signal-workload` (the workload kit it's built from), `mcavage/hermes-signal-base` (the workload image the sandbox itself runs) and `mcavage/hermes-signal-runtime` (the three container images, tagged `hermes`, `signal` and `browser`). Tags: `latest`, `YYYYMMDD`, the version, and `fp-<hash>` (a fingerprint of the Hermes release, base digest and repo files; unchanged inputs mean no publish). A Hermes release that breaks the kit stops the publish.

## How it's built

```
base/                 the images
  Dockerfile          workload: thin admin plane (<5 MB on top of sbx/shell; no 3 GB seed)
  Dockerfile.hermes   container: dhi.io/python:3.14-debian13-dev + immutable Hermes Agent + supervisor
  Dockerfile.signal   container: dhi.io/eclipse-temurin:25-jdk-dev + signal-cli
  Dockerfile.browser  container: dhi.io/debian-base:trixie-dev + native Chromium
  bin/ etc/           scripts, supervisord config, seccomp profile, Python wrapper
kit/                  the workload kit: descriptor + a tiny Dockerfile on the base
kit-set/              the set people run: workload + docker/inference
hub/                  Docker Hub overview pages
scripts/              smoke tests, Hub description sync
.github/workflows/    publish (images + kits) and hub-readme (overview pages)
```

- **Thin workload image.** `base/Dockerfile` adds <5 MB on top of `sbx/shell:latest` (just `qrencode`, `python3-yaml`, and admin scripts), so `sbx create` stays fast even on cold pulls and never copies gigabytes on boot. Hermes itself is packaged read-only in `runtime:hermes` on DHI Python 3.14, and user state lives in `~/.hermes`.
- **Process model.** The kit's startup hook starts the active containers in the background. In the hermes container supervisord runs the gateway with `--external-supervisor`: exit 78 (no platform configured yet) parks it cleanly.
- **Egress.** Everything goes through the sandbox proxy. signal-cli's JVM gets proxy flags derived from `HTTPS_PROXY`; Signal's own TLS is tunnelled, not intercepted.

## What's hardened and what's not

| | |
|---|---|
| **Workload image** (what the sandbox itself runs) | Docker's `sbx/shell` template, built on Docker Hardened Images (Debian 13), plus ~5 MB of admin scripts and `qrencode`/`python3-yaml`. |
| **hermes, signal, browser container images** | `FROM dhi.io/python:3.14-debian13-dev` (hermes), `FROM dhi.io/eclipse-temurin:25-jdk-dev` (signal), and `FROM dhi.io/debian-base:trixie-dev` (browser), all pinned by digest and rebuilt daily for security updates. `apt` prefers Docker's hardened system packages (`+dhi` builds) and falls back to Debian where needed (for example `chromium`). |
| **Not hardened** | signal-cli and the aarch64 libsignal library (checksum-pinned downloads), and Hermes's Python package dependencies installed from PyPI into `/opt/hermes-agent/.venv`. |

Building needs a free Docker login for `dhi.io`; running the published images does not.

## Run your own publisher

Fork, then add `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN` (repo read/write; also used to log in to `dhi.io`) as Actions secrets, and `DOCKERHUB_NAMESPACE` as a variable if it differs from the username. Optionally add `DOCKERHUB_ADMIN_TOKEN` (admin scope) so `hub-readme.yml` can sync the overview pages. Make the Hub repos public: the web console and the in-sandbox image pull both need that.

Smoke-test a build with `scripts/smoke.sh <workload> <hermes> <signal> <browser>`; in a sandbox, `hermes-containers check` runs the lockdown checks.

## Security notes

- The sandbox holds none of your provider keys.
- The Signal linked-device credentials live in the signal container's data directory on the sandbox's disk (deleted with the sandbox). Treat the sandbox as a device on your account, and revoke it any time from Signal → Settings → Linked devices.
- The agent has a terminal. Always set an allowlist or use DM pairing.
- Message contents are never written to the logs (`--no-receive-stdout`).

## License

[MIT](LICENSE). Hermes Agent is by [Nous Research](https://nousresearch.com) (MIT); signal-cli by [AsamK](https://github.com/AsamK/signal-cli). An independent project, not affiliated with Nous Research, Signal Messenger or Docker.
