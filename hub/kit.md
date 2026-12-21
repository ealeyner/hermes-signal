![Hermes Agent](https://raw.githubusercontent.com/NousResearch/hermes-agent/main/assets/banner.png)

# Hermes Agent + Signal, as a Docker Sandboxes kit

[![Docker Sandboxes kit v3](https://img.shields.io/badge/Docker_Sandboxes-kit_v3-2496ED?style=for-the-badge&logo=docker&logoColor=white)](https://docs.docker.com/ai/sandboxes/customize/)
[![Docker Hardened Images](https://img.shields.io/badge/Docker_Hardened_Images-free_%26_open_source-2496ED?style=for-the-badge&logo=docker&logoColor=white)](https://www.docker.com/products/hardened-images/)
[![Signal](https://img.shields.io/badge/Signal-ready-3A76F0?style=for-the-badge&logo=signal&logoColor=white)](https://signal.org)
[![Hermes Agent](https://img.shields.io/badge/Hermes_Agent-Nous_Research-FFD700?style=for-the-badge)](https://hermes-agent.nousresearch.com/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green?style=for-the-badge)](https://github.com/mcavage/hermes-signal/blob/main/LICENSE)

![amd64 | arm64](https://img.shields.io/badge/platforms-linux%2Famd64_%7C_linux%2Farm64-555)
![Docker Pulls](https://img.shields.io/docker/pulls/mcavage/hermes-signal)
[![publish](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml/badge.svg)](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml)

An always-on [Hermes Agent](https://hermes-agent.nousresearch.com/) you can text on **Signal**, running in a [Docker Sandbox](https://docs.docker.com/ai/sandboxes/). It uses **Docker AI Models**, so the sandbox holds none of your own provider keys, and Hermes, signal-cli and Chromium each run in their own locked-down container.

## Quick start

```bash
sbx login                                   # Docker AI Models bill to your Docker account
sbx run --name hermes mcavage/hermes-signal:latest
```

Cloud sandbox: `sbx --cloud run mcavage/hermes-signal:latest`. Web console: **New → add a public kit →** `mcavage/hermes-signal:latest`. Fits on the 2 GB **Included** shape (or larger). The first start pulls the container image into the sandbox's Docker engine, so give it a few minutes before the first `hermes` attach.

### Run it 24/7 (sbx+)

```bash
sbx --cloud volume create hermes-data
sbx --cloud run --type included --ttl none --name hermes-signal \
  -v hermes-data:/var/lib/hermes-signal \
  mcavage/hermes-signal:latest
```

`--type included` uses the 2 GB cloud sandbox included with your sbx+ plan and `--ttl none` removes the deadline (your account has to allow that). Mounting one cloud volume at `/var/lib/hermes-signal` persists your Signal keys directly and auto-saves/restores Hermes's compact user state (~3.5 MB, keeping the 3.6+ GB runtime on the sandbox disk) while keeping Signal keys isolated from `hs-hermes` (always `sbx --cloud stop` before deleting so the volume snapshots cleanly; `hermes-signal backup` / `restore` also creates a portable archive). `sbx` warns about kit storage; that's expected.

### Link Signal (once, inside the sandbox)

```bash
sbx exec -it hermes bash
hermes-signal link +15551234567                 # scan the QR: Signal → Settings → Linked devices
hermes-signal allow +15551234567,+15557654321   # who may talk to the bot
hermes-signal doctor                            # end-to-end health check
```

Use a **dedicated number** if you can. Linking your own account (and talking to the bot through *Note to Self*) works, but then the sandbox is a full second device on your account: it receives your messages from every conversation and can send as you. Without an allowlist, unknown senders get a pairing code.

## What you get

| | |
|---|---|
| **Lean & self-updating** | Thin workload image (<5 MB on top of `sbx/shell`) for fast boots. Hermes is packaged read-only on DHI Python 3.14; every day at 01:00 PT the sandbox checks for newer DHI container images, upgrades them automatically, and messages you on Signal if the root `sbx/shell` image moved forward. |
| **Isolated by default** | Up to three containers (hermes, signal-cli, optional Chromium): read-only root filesystem, no capabilities, non-root, no Docker socket, egress only through the sandbox proxy. Signal keys and Chromium never share a filesystem with the agent. `hermes-signal doctor` proves it from the inside. |
| **No personal keys** | Models come from Docker AI Models via `docker/inference`. Telemetry is answered **off**. |
| **Signal that works** | signal-cli 0.14 on DHI Java 25 (with the arm64 libsignal build), allowed through the network policy. |
| **Optional browser tools** | Native Chromium runs on demand in its own container with its own sandbox on and a throwaway profile, shutting down after 5 minutes idle. Pass `browser=false` to skip it for leaner pulls. |

## Kit arguments

Pass with `--kit-arg hermes-signal.<name>=<value>`.

| Argument | Default | Meaning |
|---|---|---|
| `autoUpdate` | `true` | Check daily (default `00:30` PT) for newer DHI container images (auto-upgrades containers) and notify on Signal if the root `sbx/shell` image moved forward (`false` to opt out) |
| `autoUpdateTime` | `00:30` | Daily time (`HH:MM`, 24h in `autoUpdateTz`) for in-place container updates |
| `autoUpdateTz` | `America/Los_Angeles` | IANA timezone for `autoUpdateTime` |
| `browser` | `true` | Run the isolated Chromium browser container (`false` skips pulling/running `hs-browser` for leaner pulls and lower memory) |
| `signalMode` | `note-to-self` | `note-to-self` drops all non-Note-to-Self messages/contacts/groups inside `hs-signal`; use `all` for a dedicated bot number |
| `skillsRepo` / `skillsRef` | empty | An [agentskills.io](https://agentskills.io) repo mounted into Hermes, fast-forwarded on each start if clean |

## Isolation

- Each container has its own image, built on a Docker Hardened Images base ([`mcavage/hermes-signal-runtime`](https://hub.docker.com/r/mcavage/hermes-signal-runtime)).
- **signal**: owns the keys. **hermes**: the agent (no Docker socket, no root, no capabilities, read-only system files). **browser**: Chromium with its own sandbox on, a throwaway profile, none of Hermes's files.
- Egress is firewalled to the sandbox proxy only, so the network policy and credential injection apply to all three.
- It doesn't hide cookies from Hermes (its `browser_cdp` tool can read them), and a compromised agent can still use the Signal API while the sandbox runs. Details in the [README](https://github.com/mcavage/hermes-signal#isolation-hermes-signal-and-the-browser-in-separate-containers).

## Tags

| Tag | |
|---|---|
| `latest` | Newest build |
| `YYYYMMDD` | Build date |
| `3.0.0` | Kit version (moves with rebuilds) |
| `fp-<hash>` | Content fingerprint: Hermes release + base images + this repo's files |

A scheduled GitHub Action checks every day (05:23 UTC) for security updates across `sbx/shell`, DHI Python/Debian/Java, and new Hermes releases. It smoke-tests amd64 and arm64 and **doesn't publish if the newest Hermes breaks the kit**.

## What it can reach

Hermes install and update hosts (GitHub, PyPI, npm, Nous, and the package mirrors its installer uses), Docker AI Models, `*.signal.org`, and Docker Hub for the sandbox's own image pull. Nothing else.

## Security notes

- The agent has a terminal. **Always set an allowlist** (`hermes-signal allow`) or use DM pairing.
- The Signal linked-device credentials live in the signal container's data directory on the sandbox's disk, out of the agent's reach, and go when the sandbox does. Revoke the sandbox any time from Signal → Settings → Linked devices.
- Message contents are never written to the logs.

## Links

- Source, issues and docs: **[github.com/mcavage/hermes-signal](https://github.com/mcavage/hermes-signal)**
- [`mcavage/hermes-signal-workload`](https://hub.docker.com/r/mcavage/hermes-signal-workload) (the workload kit this set is built from) · [`mcavage/hermes-signal-base`](https://hub.docker.com/r/mcavage/hermes-signal-base) (workload image) · [`mcavage/hermes-signal-runtime`](https://hub.docker.com/r/mcavage/hermes-signal-runtime) (the three container images)
- [Hermes Agent docs](https://hermes-agent.nousresearch.com/docs/) · [Docker Sandboxes kits](https://docs.docker.com/ai/sandboxes/customize/) · [signal-cli](https://github.com/AsamK/signal-cli)

*An independent project. Not affiliated with or endorsed by Nous Research, Signal Messenger or Docker. Hermes Agent banner © Nous Research (MIT).*
