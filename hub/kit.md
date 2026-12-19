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

An always-on [Hermes Agent](https://hermes-agent.nousresearch.com/) that you can text on **Signal**, running inside a [Docker Sandbox](https://docs.docker.com/ai/sandboxes/). Your model API keys stay on the host and are injected by the sandbox proxy, so the agent never sees them.

## Quick start

```bash
# 1. Give the sandbox proxy a model key (any of: anthropic, openai, openrouter)
sbx secret set anthropic

# 2. Run it
sbx run --name hermes mcavage/hermes-signal:latest
```

Cloud sandbox: `sbx --cloud secret set anthropic && sbx --cloud run mcavage/hermes-signal:latest`.
Web console: **New → add a public kit →** `mcavage/hermes-signal:latest`. Pick **Small (2 vCPU / 4 GB)** or larger.

### Run it 24/7 (sbx+)

```bash
sbx run --type included --ttl none --name hermes-24x7 --cloud mcavage/hermes-signal
```

`--type included` uses the cloud sandbox that comes with your sbx+ plan and `--ttl none` removes the deadline (your account has to allow that). Then `sbx --cloud exec -it hermes-24x7 bash` and link Signal as below. `sbx` warns that `~/.hermes` isn't provisioned as a volume in cloud sandboxes; that's expected. Cloud has its own small, experimental [persistent volumes](https://docs.docker.com/sandboxes-cli/cloud/usage/#use-persistent-volumes) (about 100 MiB, snapshotted on exit), which the kit doesn't use automatically. So `~/.hermes` lives on the sandbox's own disk: it survives stop and resume, but deleting the sandbox deletes your Hermes state and Signal link. To keep just the Signal link, attach a volume over the account store (untested): `sbx --cloud volume create hermes-signal-account`, then add `--volume hermes-signal-account:/home/agent/.hermes/signal-cli` to the run command and `chown` it to `agent` once.

### Docker AI Models instead of your own key

Add the `docker/inference` kit: `sbx run --kit docker/inference mcavage/hermes-signal:latest` (or `sbx --cloud run --kit docker/inference ...`). It configures Hermes to use Docker-hosted models.

Add your own skills repo with `--kit-arg hermes-signal.skillsRepo=https://github.com/<you>/skills`.

### Link Signal (once, inside the sandbox)

```bash
sbx exec -it hermes bash
hermes-signal link +15551234567                 # scan the QR: Signal → Settings → Linked devices
hermes-signal allow +15551234567,+15557654321   # who may talk to the bot
hermes-signal doctor                            # end-to-end health check
```

Use a **dedicated number** if you can. Linking your own account (and talking to the bot through *Note to Self*) works, but then the sandbox is a full second device on your account: it receives your messages from every conversation and can send as you. See Security notes. Without an allowlist, unknown senders get a pairing code instead of an answer.

## What you get

| | |
|---|---|
| **Hermes that updates itself** | Lives on a persistent volume as a normal git checkout. A fresh sandbox starts on the release CI last tested, then runs `hermes update --yes` every 12 hours. The gateway restarts itself on the new code. |
| **A supervised gateway** | There is no systemd in a sandbox, so supervisord runs `hermes gateway run --external-supervisor` and `signal-cli`, and restarts them when Hermes asks (exit 75). |
| **Signal that works** | signal-cli 0.14 with Java 25 (and the arm64 libsignal build), allowed through the network policy, with JVM proxy settings derived for you. |
| **Credentials done right** | Proxy-managed Anthropic, OpenAI and OpenRouter keys, reconciled with Hermes's provider auto-detection so the gateway doesn't route to a provider you didn't bind. |
| **State that survives** | `~/.hermes` is a volume: config, sessions, memories, skills, the Signal account, and Hermes itself. |
| **Browser tools** | Hermes's Chromium is included. |

## Kit arguments

Pass with `--kit-arg hermes-signal.<name>=<value>`.

| Argument | Default | Meaning |
|---|---|---|
| `isolation` | `none` | `containers`: Hermes, signal-cli and Chromium in separate locked-down containers (see below) |
| `autoUpdate` | `true` | Run `hermes update --yes` about every 12 hours (`false` to opt out) |
| `channel` | `stable` | Hermes release channel for the first install (`stable` or `main`; `main` skips the baked-in copy) |
| `browser` | `true` | Include Hermes's Chromium (`false` skips the baked-in copy and runs the upstream installer) |
| `provider` / `model` | empty | Pin `model.provider` / `model.default` on every start (empty = auto-pick from bound keys) |
| `skillsRepo` / `skillsRef` | empty | An [agentskills.io](https://agentskills.io) repo mounted into Hermes, fast-forwarded on each start if clean |

## Tags

| Tag | |
|---|---|
| `latest` | Newest build |
| `YYYYMMDD` | Build date |
| `1.1.0` | Kit version (moves with rebuilds) |
| `fp-<hash>` | Content fingerprint: Hermes release + base image + this repo's files |

A scheduled GitHub Action rebuilds twice a day (05:23 and 17:23 UTC) when Hermes, the `sbx/shell` base, or this repo changed. It installs the newest Hermes on amd64 and arm64 and checks signal-cli and the CLI flags the kit depends on, and **doesn't publish if the newest Hermes breaks the kit**.

## Built on Docker Hardened Images

The base layer is Docker's `sbx/shell` sandbox template, which is built on [Docker Hardened Images](https://www.docker.com/products/hardened-images/) (Debian 13): minimal, with a signed supply chain and near-zero known CVEs. DHI has been free and open source (Apache 2.0) since December 2025, so no subscription or `dhi.io` login is needed to use this kit. The hardening covers that base; Java, signal-cli and Hermes are added on top of it and get rebuilt on the newest base every 12 hours.

## Isolation: separate, locked-down containers

`--kit-arg hermes-signal.isolation=containers` runs Hermes, signal-cli and Chromium in **three containers** inside the sandbox, so the Signal identity keys never share a filesystem with the agent:

- **signal**: owns the keys. **hermes**: the agent (no Docker socket, no root, no capabilities, read-only system files). **browser**: Chromium with its own sandbox on, a throwaway profile, none of Hermes's files.
- Egress is firewalled to the sandbox proxy only, so the network policy and credential injection apply to all three. `hermes-signal doctor` proves the lockdown from the inside (26 checks).
- It doesn't hide cookies from Hermes (its `browser_cdp` tool can read them), and a compromised agent can still use the Signal API while the sandbox runs. Details in the [README](https://github.com/mcavage/hermes-signal#isolation-hermes-and-signal-cli-in-separate-containers).

## What it can reach

Hermes install and update hosts (GitHub, PyPI, npm, Nous, and the package mirrors its installer uses), your model providers (Anthropic, OpenAI, OpenRouter, Nous, models.dev), and `*.signal.org`. Provider keys are never inside the sandbox; the proxy adds them to requests on the way out.

## Security notes

- The agent has a terminal. **Always set an allowlist** (`hermes-signal allow`) or use DM pairing.
- **Model API keys stay on the host; the Signal linked-device credentials don't.** They live in `~/.hermes/signal-cli` inside the sandbox, readable by the agent. A prompt-injected agent could read them, stream your incoming messages from the local signal-cli daemon, or send as the linked account. Use a dedicated number, keep the allowlist tight, and revoke the sandbox any time from your phone (Settings → Linked devices). Message contents are never written to the logs.
- Everything here is declared in the kit descriptor, so a change to what it can reach or use shows up in a diff.

## Links

- Source, issues and docs: **[github.com/mcavage/hermes-signal](https://github.com/mcavage/hermes-signal)**
- Base image: [`mcavage/hermes-signal-base`](https://hub.docker.com/r/mcavage/hermes-signal-base)
- [Hermes Agent docs](https://hermes-agent.nousresearch.com/docs/) · [Docker Sandboxes kits](https://docs.docker.com/ai/sandboxes/customize/) · [signal-cli](https://github.com/AsamK/signal-cli)

*An independent project. Not affiliated with or endorsed by Nous Research, Signal Messenger or Docker. Hermes Agent banner © Nous Research (MIT).*
