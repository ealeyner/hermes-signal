# hermes-signal

[![Docker Hardened Images](https://img.shields.io/badge/Docker_Hardened_Images-free_%26_open_source-2496ED?style=flat-square&logo=docker&logoColor=white)](https://www.docker.com/products/hardened-images/)
[![publish](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml/badge.svg)](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green?style=flat-square)](LICENSE)

An always-on [Hermes Agent](https://hermes-agent.nousresearch.com/) you can text on **Signal**, as a [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/) kit. It runs locally or in the cloud, keeps itself up to date, uses Docker AI Models (no personal API keys in the sandbox), and runs Hermes, signal-cli and Chromium in separate locked-down containers.

- **Hermes that updates itself.** A normal git checkout on a persistent volume; `hermes update --yes` runs daily at 01:00 Pacific, briefly suspending services during the update so it fits in a 2 GB sandbox.
- **Signal that works.** signal-cli 0.14 (Java 25, arm64 libsignal included), linked as a secondary device, in its own container.
- **No personal keys.** Models come from Docker AI Models via the `docker/inference` mixin, which the kit set bundles. The sandbox holds none of your provider keys.
- **Isolated by default.** Hermes, signal-cli and Chromium each get their own image and a read-only, capability-free, non-root container, firewalled to the sandbox proxy. The Signal keys aren't in the agent's reach. [Details below](#isolation-hermes-signal-and-the-browser-in-separate-containers).
- **On Docker Hardened Images.** Each container's image is built `FROM` a [DHI](https://www.docker.com/products/hardened-images/) base (free; `dhi.io`) and installs Docker's hardened system packages where they exist ([details](#whats-hardened-and-whats-not)).
- **Fresh and tested.** Images are rebuilt every 12 hours on the latest Hermes release and `sbx/shell`, smoke-tested on amd64 and arm64, and only then published.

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
| `autoUpdate` | `true` | run `hermes update --yes` daily at 01:00 Pacific, suspending services during the update |
| `channel` | `stable` | Hermes release channel for the first install (`main` runs the upstream installer instead of the baked-in seed) |
| `browser` | `true` | include Hermes's Chromium (`false` runs the upstream installer without it) |
| `signalMode` | `note-to-self` | `note-to-self` filters `hs-signal` so Hermes only ever sees/sends Note-to-Self messages and cannot read other chats, contacts, or groups; set `all` for a dedicated bot number |
| `skillsRepo`, `skillsRef` | empty | an [agentskills.io](https://agentskills.io) repo mounted into Hermes and fast-forwarded on each start if clean |

## Day 2

| Task | Command |
|---|---|
| Update Hermes now | `hermes-signal update` (suspends services during the update; runs automatically at 01:00 PT) · `hermes update --check` |
| Follow `main` | `hermes update --set-channel main` |
| Status / logs | `hermes-signal status` · `hermes-signal logs gateway\|signal\|browser\|bootstrap\|autoupdate` |
| Restart | `hermes gateway restart` · `hermes-signal restart signal\|browser\|gateway\|all` |
| New signal-cli or base image | `hermes-signal upgrade` |
| Backup / migrate state + Signal keys | `hermes-signal backup` → `sbx --cloud cp` → `hermes-signal restore <archive.tar.gz>` |
| Change kit behaviour | edit the descriptor → rebuild → create a **new** sandbox (a restart doesn't re-read the kit) |

## Skills

`skillsRepo` mounts a skills repo (agentskills.io `SKILL.md` format) via Hermes's `skills.external_dirs`. `hermes-skills-sync` clones it to `~/.hermes/external-skills/` and fast-forwards it on each start, but only if the checkout is clean: Hermes can patch external skills in place, in which case the sync stops and tells you to review `git diff`. Skills Hermes writes itself live separately in `~/.hermes/skills/`.

## Updates and releases

| What | How | Cadence |
|---|---|---|
| Hermes in a running sandbox | admin-plane `hermes-autoupdate` checks for a new release, then suspends browser, signal-cli and gateway while `hermes update --yes` runs inside `hs-hermes` and brings them back up | daily at 01:00 PT (retries hourly up to 2× on failure) |
| Published images | `.github/workflows/publish.yml`: latest Hermes release → rebuild on the current `sbx/shell` digest → smoke test on amd64 and arm64 → publish → `kit-tck validate` | every 12 h (05:23 and 17:23 UTC), on pushes, on demand |

Four Docker Hub repos: `mcavage/hermes-signal` (the kit set to run: workload + `docker/inference`), `mcavage/hermes-signal-workload` (the workload kit it's built from), `mcavage/hermes-signal-base` (the workload image the sandbox itself runs) and `mcavage/hermes-signal-runtime` (the three container images, tagged `hermes`, `signal` and `browser`). Tags: `latest`, `YYYYMMDD`, the version, and `fp-<hash>` (a fingerprint of the Hermes release, base digest and repo files; unchanged inputs mean no publish). A Hermes release that breaks the kit stops the publish.

## How it's built

```
base/                 the images
  Dockerfile          workload: sbx/shell (Docker Hardened Images) + admin scripts + a Hermes seed
  Dockerfile.hermes   container: dhi.io/debian-base + agent tools, supervisor
  Dockerfile.signal   container: dhi.io/eclipse-temurin (Java 25) + signal-cli
  Dockerfile.browser  container: dhi.io/debian-base + Chromium's libraries
  bin/ etc/           scripts, supervisord config, seccomp profile, Python wrapper
kit/                  the workload kit: descriptor + a tiny Dockerfile on the base
kit-set/              the set people run: workload + docker/inference
hub/                  Docker Hub overview pages
scripts/              smoke tests, Hub description sync
.github/workflows/    publish (images + kits) and hub-readme (overview pages)
```

- **Hermes seed.** The image carries the current stable Hermes at `/opt/hermes-seed`; the first create copies it into the `~/.hermes` volume (about 14 s, against about 5 min for the upstream installer). From then on Hermes owns and updates its checkout.
- **Process model.** The kit's startup hook starts the three containers in the background. In the hermes container supervisord runs the gateway with `--external-supervisor`: after an update or `/restart` it exits 75 and is relaunched; exit 78 (no platform configured yet) parks it.
- **Egress.** Everything goes through the sandbox proxy. signal-cli's JVM gets proxy flags derived from `HTTPS_PROXY`; Signal's own TLS is tunnelled, not intercepted.

## What's hardened and what's not

| | |
|---|---|
| **Workload image** (what the sandbox itself runs) | Docker's `sbx/shell` template, built on Docker Hardened Images (Debian 13), plus the kit's scripts and a Hermes seed. |
| **hermes, signal, browser container images** | `FROM dhi.io/debian-base:trixie-dev` (hermes, browser) and `dhi.io/eclipse-temurin:25-jdk-dev` (signal), pinned by digest. `apt` prefers Docker's hardened system packages (`+dhi` builds) and falls back to Debian for packages not in the hardened set (for example `supervisor`). |
| **Not hardened** | signal-cli and the aarch64 libsignal library (checksum-pinned downloads), and Hermes with its toolchain (Python, Node, Chromium), which Hermes's installer fetches into the volume. |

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
