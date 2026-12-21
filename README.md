# hermes-signal

[![Docker Sandboxes kit v3](https://img.shields.io/badge/Docker_Sandboxes-sbx%2B-2496ED?style=flat-square&logo=docker&logoColor=white)](https://docs.docker.com/ai/sandboxes/)
[![Docker Hardened Images](https://img.shields.io/badge/Docker_Hardened_Images-dhi.io-2496ED?style=flat-square&logo=docker&logoColor=white)](https://www.docker.com/products/hardened-images/)
[![publish](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml/badge.svg)](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green?style=flat-square)](LICENSE)

**Text yourself on Signal. [Hermes Agent](https://hermes-agent.nousresearch.com/) texts back, even with your laptop shut.**

Open **Note to Self** on your phone: *"Check the latest Hermes release, summarize what changed, and set a schedule to brief me every morning."* Your agent runs 24/7 in a hardened cloud microVM with a real terminal, on-demand Chromium, memories, cron, and skills. Up and running in a couple minutes.

## Why this beats a DIY VPS

Running an always-on agent (Hermes, OpenClaw, whatever) usually means a sleeping laptop or a hand-rolled VPS where one prompt-injected page can read your `.env`, dump your chats, and call anywhere on the internet. This stack locks every layer down by default:

- **Signal Note-to-Self firewall ([`signal-proxy`](base/bin/signal-proxy)).** No second phone number needed. Link as a secondary device, and `signal-proxy` drops every other DM, group, contact, and attachment in memory before Hermes ever sees a byte (flip `signalMode=all` for a dedicated bot number).
- **MicroVM + enforced egress allowlist ([`kit/hermes-signal.yaml`](kit/hermes-signal.yaml)).** Runs inside a Docker Sandbox microVM whose host proxy allows only explicit domains (GitHub, PyPI, `*.signal.org`, Docker Hub, model endpoints). Direct internet from every container is blocked.
- **Three read-only containers on [Docker Hardened Images](https://www.docker.com/products/hardened-images/).** Hermes (`dhi.io/python:3.14`), `signal-cli` (`dhi.io/eclipse-temurin:25`), and on-demand Chromium (`dhi.io/debian-base:trixie`, its own renderer sandbox **ON**) run non-root with `--read-only`, `--cap-drop ALL`, `no-new-privileges`, and no Docker socket. Hermes's binaries are immutable; Signal keys live in a container Hermes cannot see.
- **Zero API keys on disk.** Uses Docker AI Models (`docker/inference`) by default, or bring your own frontier keys via `sbx secret set`. The host proxy injects auth on egress, so nothing sits in `.env` for a prompt injection to steal. Telemetry is off.
- **Self-updating against CVEs.** Daily CI rebuilds and smoke-tests amd64 + arm64 on fresh DHI bases. Containers roll nightly at `00:30 PT`; an optional separate `shell` schedule rotates the root VM at `01:00 PT` using a least-privilege `sandbox:use` token that never touches the Hermes sandbox.
- **Runs on sbx+ Included.** [Docker lists sbx+ at $20/month](https://www.docker.com/pricing/#agents) (limited-time), including an always-on 2 GB cloud sandbox and $30/month in model credits. Idles at ~286 MB RAM with 70% free disk (skip Chromium with `browser=false` to go even leaner).

## Launch in ~2 minutes

Prerequisites: Signal on your phone, the [`sbx` CLI](https://docs.docker.com/sandboxes-cli/install/) (0.45.0+), and an sbx+ account.

**1. Start the cloud sandbox** (creates a persistent 89 MB volume for your Signal link + Hermes memories/skills/cron, then pulls fresh DHI containers on first boot):

```bash
sbx login
sbx --cloud volume create hermes-data
sbx --cloud run --detach --type included --ttl none --name hermes-signal \
  -v hermes-data:/var/lib/hermes-signal mcavage/hermes-signal:latest
```

**2. Link your phone** (scan the terminal QR in **Signal → Settings → Linked devices → Link new device**):

```bash
sbx --cloud exec -it hermes-signal hermes-signal link +15551234567
```

**3. Verify all 26 lockdown checks from inside the containers:**

```bash
sbx --cloud exec hermes-signal hermes-signal doctor
```

Open Signal, message **Note to Self**, and Hermes replies.

## Shortcut scripts & other ways to run

- **Guided one-command setup + nightly root-VM rotator:** [`scripts/setup-cloud.sh`](scripts/setup-cloud.sh) preflights everything, creates the volume + sandbox, waits for containers, verifies `doctor`, and optionally sets up the `01:00 PT` rotator ([`scripts/setup-rotator.sh`](scripts/setup-rotator.sh)). Preview with `./scripts/setup-cloud.sh --dry-run` (pass `--no-rotator` or `--no-browser` as needed).
- **Let your coding agent deploy it:** ships an [`agentskills.io`](https://agentskills.io) skill at [`skills/hermes-signal/SKILL.md`](skills/hermes-signal/SKILL.md) for Claude Code, Codex, OpenCode, or Hermes.
- **Run locally:** `sbx run --name hermes-signal mcavage/hermes-signal:latest`
- **Web Console:** **New → Add a public kit →** `mcavage/hermes-signal:latest`
- **Add your skills repo:** `--kit-arg hermes-signal.skillsRepo=https://github.com/<you>/skills`

## Honest boundaries

Container isolation stops a prompt-injected agent from reading your Signal keys, modifying Hermes's binaries, bypassing the egress proxy, or accessing Docker Cloud credentials. It does **not** stop a compromised agent from texting your Note-to-Self thread while running, editing its own `~/.hermes/config.yaml`, or reading cookies in the throwaway Chromium session (keep it logged out of sensitive accounts). Revoke the linked device anytime from your phone. Full threat model in [`docs/security.md`](docs/security.md).

## Docs

[Architecture & Hardening](docs/architecture.md) · [Operations & Configuration](docs/operations.md) · [Security Model](docs/security.md) · [Verification & Testing](TESTING.md) · [Agent Skill](skills/hermes-signal/SKILL.md) · [MIT License](LICENSE)
