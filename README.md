# hermes-signal

[![Docker Hardened Images](https://img.shields.io/badge/Docker_Hardened_Images-free_%26_open_source-2496ED?style=flat-square&logo=docker&logoColor=white)](https://www.docker.com/products/hardened-images/)
[![publish](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml/badge.svg)](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green?style=flat-square)](LICENSE)

An always-on [Hermes Agent](https://hermes-agent.nousresearch.com/) you can text on **Signal**, as a [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/) kit. Runs locally or in the cloud, keeps itself up to date, and can run with the agent, Signal and the browser in separate locked-down containers.

- **Hermes that updates itself.** A normal git checkout on a persistent volume; `hermes update --yes` runs every 12 hours and the gateway restarts on the new code.
- **A supervised gateway.** No systemd needed: supervisord keeps `hermes gateway run --external-supervisor` and signal-cli running.
- **Signal that works.** signal-cli 0.14 (Java 25, arm64 libsignal included), linked as a secondary device.
- **Keys stay on the host.** Anthropic, OpenAI and OpenRouter credentials are injected by the sandbox proxy. Optional [Docker AI Models](#docker-ai-models) via `docker/inference`.
- **Optional container isolation.** Hermes, signal-cli and Chromium in three hardened containers; [details below](#isolation-hermes-and-signal-cli-in-separate-containers).
- **Fresh and tested.** Images are rebuilt every 12 hours on the latest Hermes release and `sbx/shell`, smoke-tested on amd64 and arm64, and only then published.

## Quick start

```bash
sbx secret set anthropic          # or openai / openrouter
sbx run --name hermes mcavage/hermes-signal:latest
```

| Where | How |
|---|---|
| Local | the command above (the first create takes a few minutes) |
| Cloud | `sbx --cloud secret set anthropic && sbx --cloud run mcavage/hermes-signal:latest` |
| Web console | New → add a public kit → `mcavage/hermes-signal:latest` |
| 24/7 on sbx+ | `sbx run --type included --ttl none --name hermes-24x7 --cloud mcavage/hermes-signal` |

Pick **Small (2 vCPU / 4 GB)** or larger. Add your skills with `--kit-arg hermes-signal.skillsRepo=https://github.com/<you>/skills`.

In cloud sandboxes `~/.hermes` lives on the sandbox's own disk (the `kit storage … is not provisioned for cloud sandboxes` warning is expected): it survives stop and resume, not deleting the sandbox.

## Link Signal

From the sandbox shell (`sbx exec -it hermes bash`):

```bash
hermes-signal link +15551234567                  # scan the QR: Signal → Settings → Linked devices
hermes-signal allow +15551234567,+15557654321    # who may talk to the bot
hermes-signal doctor                             # end-to-end health check
```

Use a **dedicated number** if you can. Linking your own account (and talking to the bot through *Note to Self*) works, but the sandbox then becomes a full second device on your account. Without an allowlist, unknown senders get a pairing code (`hermes pairing approve signal CODE`).

## Isolation: Hermes and signal-cli in separate containers

`--kit-arg hermes-signal.isolation=containers` runs the agent, Signal and the browser in three hardened containers inside the sandbox. Use it when the agent can be prompt-injected (any agent with a terminal and a chat channel can) and the Signal identity keys must stay out of its reach.

```
┌ sandbox (microVM, Docker engine) ─────────────────────────────────────────────────────┐
│  admin plane: the kit's hooks, `sbx exec` shell, `hermes` launcher. Owns docker.sock   │
│                                                                                        │
│  ┌ hs-hermes ────────────┐ http://signal:8080 ┌ hs-signal ─────────┐                   │
│  │ Hermes gateway, TUI,  │ ─────────────────▶ │ signal-cli daemon  │                   │
│  │ cron, auto-update     │                    │ uid 1001; owns the │                   │
│  │ ~/.hermes + workspace │                    │ identity keys (own │                   │
│  └───────────┬───────────┘                    │ volume, mode 0700) │                   │
│              │ DevTools (CDP) :9222           └────────────────────┘                   │
│  ┌ hs-browser ▼──────────┐                                                             │
│  │ Chromium, its OWN     │   all three: read-only rootfs · no capabilities ·           │
│  │ sandbox on, throwaway │   no-new-privileges · pids/memory limits · non-root         │
│  │ profile, none of      │   egress: ONLY the sandbox proxy (host firewall rules), so  │
│  │ Hermes's files        │   the sandbox network policy and credential injection apply │
│  └───────────────────────┘                                                             │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

- **Keys:** the agent's container has no Docker socket, no root and no capabilities, can't mount the Signal volume, and can reach only the proxy and `signal:8080`. Direct internet from the containers is dropped.
- **Browser:** Chromium runs apart from Hermes with its own sandbox on (a seccomp profile based on Docker's default allows exactly the namespaces it needs), a throwaway profile, and none of Hermes's files. Hermes drives it over DevTools (`BROWSER_CDP_URL`).
- **Design rule:** the admin plane (hooks, the launcher, `hermes-signal`, `hermes-containers`) owns the Docker socket, so it never executes anything the agent can write (`~/.hermes`, the workspace). Anything that must run Hermes code goes through `docker exec` in its container.
- **Not covered:** a compromised agent can still use the signal-cli API while the sandbox runs (it has no authentication), can read cookies of anything the browser is logged into (Hermes's `browser_cdp` tool exposes them), and can edit its own allowlist. Keep the browser logged out of anything sensitive and use a dedicated Signal number.

Operate it from the sandbox shell:

```bash
hermes-signal doctor              # includes the lockdown, checked from inside the containers
hermes-containers status | logs signal|hermes|browser | shell <name> | restart
hermes-signal upgrade             # pull the newest published image and recreate (state is in volumes)
```

`hermes` in the sandbox shell attaches your terminal to the hermes container, so `sbx run` and `hermes acp` work as usual. The first start pulls a ~3 GB image into the sandbox's Docker engine; the agent has no `sudo`/`apt` inside its container.

## Configuration

Pass with `--kit-arg hermes-signal.<name>=<value>`.

| Argument | Default | |
|---|---|---|
| `isolation` | `none` | `containers`: separate hardened containers (above) |
| `autoUpdate` | `true` | run `hermes update --yes` every 12 hours |
| `channel` | `stable` | Hermes release channel for the first install (`main` runs the upstream installer) |
| `browser` | `true` | include Hermes's Chromium (`false` runs the upstream installer without it) |
| `provider`, `model` | empty | pin `model.provider` / `model.default` on every start (empty: choose from bound credentials) |
| `skillsRepo`, `skillsRef` | empty | an [agentskills.io](https://agentskills.io) repo mounted into Hermes and fast-forwarded on each start if clean |
| `base`, `runtime` | published images | base image refs for source builds |

### Docker AI Models

`--kit docker/inference` points Hermes at Docker-hosted models (`provider: custom:docker-managed`); the kit leaves that choice alone. It works in both isolation modes.

## Day 2

| Task | Command |
|---|---|
| Update Hermes now | `hermes update` (or wait; it runs every 12 h) · `hermes update --check` |
| Follow `main` | `hermes update --set-channel main` |
| Status / logs | `hermes-signal status` · `hermes-signal logs gateway\|signal\|bootstrap\|autoupdate` |
| Restart | `hermes gateway restart` · `hermes-signal restart signal` |
| New signal-cli | rebuilt images carry it; `hermes-signal upgrade` (containers) or `hermes-signal update-cli <ver> <sha256>` (no isolation, amd64) |
| Change kit behaviour | edit the descriptor → rebuild → create a **new** sandbox (a restart doesn't re-read the kit) |

## Skills

`skillsRepo` mounts a skills repo (agentskills.io `SKILL.md` format) via Hermes's `skills.external_dirs`. `hermes-skills-sync` clones it to `~/.hermes/external-skills/` and fast-forwards it on each start, but only if the checkout is clean: Hermes can patch external skills in place, in which case the sync stops and tells you to review `git diff`. Skills Hermes writes itself live separately in `~/.hermes/skills/`.

## Updates and releases

| What | How | Cadence |
|---|---|---|
| Hermes in a running sandbox | `hermes-autoupdate` runs `hermes update --yes`; the gateway exits 75 and supervisord relaunches it on the new code | every 12 h; retries hourly after a failure |
| Published images | `.github/workflows/publish.yml`: latest Hermes release → rebuild on the current `sbx/shell` digest → smoke test on amd64 and arm64 → publish → `kit-tck validate` | every 12 h (05:23 and 17:23 UTC), on pushes, on demand |

Tags on `mcavage/hermes-signal` and `mcavage/hermes-signal-base`: `latest`, `YYYYMMDD`, the kit version, and `fp-<hash>` (a fingerprint of the Hermes release, base digest and repo files; unchanged inputs mean no publish). `hermes-signal-base:runtime` is the same image without the Hermes seed, used by the isolation containers. A Hermes release that breaks the kit stops the publish.

## How it's built

```
base/                 image: sbx/shell (Docker Hardened Images, Debian 13) + Java 25 + signal-cli
                      + supervisord + Chromium libraries + kit scripts + a Hermes seed
  bin/                scripts (/opt/hermes-signal/bin)
  etc/                supervisord configs, shell profile, seccomp profile, Python wrapper
kit/                  the kit: descriptor + a tiny Dockerfile on the base
hub/                  Docker Hub overview pages
scripts/              smoke tests, Hub description sync
.github/workflows/    publish (images) and hub-readme (overview pages)
```

- **Hermes seed.** The image carries the current stable Hermes at `/opt/hermes-seed`; the first create copies it into the `~/.hermes` volume (about 14 s, against about 5 min for the upstream installer). From then on Hermes owns and updates its checkout. `channel=main` and `browser=false` skip the seed.
- **Process model.** `hermes-services` starts supervisord (or the containers) from the kit's startup hook. The gateway runs with `--external-supervisor`: after an update or `/restart` it exits 75 and is relaunched; exit 78 (no platform configured yet) parks it.
- **Credentials.** `hermes-cred-resolve` reconciles the proxy's credential placeholders with Hermes's provider auto-detection at every start, so an unbound provider isn't picked by mistake.
- **Egress.** Everything goes through the sandbox proxy. signal-cli's JVM gets proxy flags derived from `HTTPS_PROXY`; Signal's own TLS is tunnelled, not intercepted.

## Run your own publisher

Fork, then add `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN` (repo read/write) as Actions secrets, and `DOCKERHUB_NAMESPACE` as a variable if it differs from the username. Optionally add `DOCKERHUB_ADMIN_TOKEN` (admin scope) so `hub-readme.yml` can sync the overview pages. Make the Hub repos public if you want the web console to launch them.

By hand:

```bash
docker buildx build base/ --platform linux/amd64,linux/arm64 -t docker.io/<you>/hermes-signal-base:dev --push
docker buildx build kit/ -f kit/hermes-signal.yaml \
  --build-arg base=docker.io/<you>/hermes-signal-base:dev \
  --platform linux/amd64,linux/arm64 -t docker.io/<you>/hermes-signal:dev --push
```

Smoke-test a built base image with `scripts/smoke.sh <image>`; in a sandbox with isolation on, `hermes-containers check` runs the lockdown checks.

## Security notes

- Model API keys never enter the sandbox; the proxy injects them.
- The Signal linked-device credentials do live in the sandbox (`~/.hermes/signal-cli`, or the signal container with isolation on). Treat the sandbox as a device on your account, and revoke it any time from Signal → Settings → Linked devices.
- The agent has a terminal. Always set an allowlist or use DM pairing.
- Message contents are never written to the logs (`--no-receive-stdout`).

## License

[MIT](LICENSE). Hermes Agent is by [Nous Research](https://nousresearch.com) (MIT); signal-cli by [AsamK](https://github.com/AsamK/signal-cli). An independent project, not affiliated with Nous Research, Signal Messenger or Docker.
