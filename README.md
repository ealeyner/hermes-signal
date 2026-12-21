# hermes-signal

[![Docker Hardened Images](https://img.shields.io/badge/Docker_Hardened_Images-free_%26_open_source-2496ED?style=flat-square&logo=docker&logoColor=white)](https://www.docker.com/products/hardened-images/)
[![publish](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml/badge.svg)](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green?style=flat-square)](LICENSE)

**Your own 24/7 [Hermes Agent](https://hermes-agent.nousresearch.com/) you can text on Signal — locked down, self-updating, and running in a Docker Sandbox in ~12 seconds.**

Built on [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/) and [Docker Hardened Images](https://www.docker.com/products/hardened-images/), with Docker AI Models out of the box so **zero personal API keys ever enter the sandbox**.

---

## Why `hermes-signal`?

- **Text your agent privately on Signal.** Link in 30 seconds with a QR code. By default (`note-to-self`), a filtering proxy inside the Signal container drops every other chat, contact, and group before Hermes ever sees it — or switch to `all` for a dedicated bot number.
- **Boots in ~12 seconds and fits on a 2 GB Included cloud sandbox.** Thin workload image (~1 MB on top of `sbx/shell`), immutable DHI Python 3.14 Hermes container, on-demand Chromium that drops to ~10 MB idle, and ~70% free disk headroom.
- **Real compartmentalization, not honor-system prompts.** Hermes, `signal-cli`, and Chromium run in separate read-only, non-root, capability-free containers firewalled to the sandbox proxy. Your Signal identity keys and Chromium never share a filesystem with the agent.
- **Zero API keys in the sandbox.** Models come from Docker AI Models (`docker/inference`) via the host credential proxy. Telemetry is answered **off**.
- **Self-updating against CVEs every night.** CI rebuilds and smoke-tests amd64 + arm64 daily against the latest Hermes release and DHI bases. Running sandboxes auto-upgrade their container images daily at `00:30 PT` — and an optional one-command schedule rotates the root VM automatically at `01:00 PT`.

---

## Launch in 30 seconds

### 24/7 on Docker Cloud Sandboxes (recommended)

Creates a persistent cloud volume (`hermes-data`) for your Signal link + Hermes memories/skills/cron, launches `hermes-signal` on the 2 GB Included shape, and sets up the locked-down nightly root-VM rotator schedule at `01:00 PT` (auto-detecting your Docker login/PAT from your Docker credential store; pass `--no-rotator` to skip):

```bash
sbx login
curl -fsSL https://raw.githubusercontent.com/mcavage/hermes-signal/main/scripts/setup-cloud.sh | bash
```

Link Signal and verify all 26 lockdown checks:

```bash
sbx --cloud exec -it hermes-signal hermes-signal link +15551234567
sbx --cloud exec hermes-signal hermes-signal doctor
```

Because the rotator runs in a separate ephemeral `shell` sandbox with no LLM and no Signal access, Docker Cloud credentials never enter your Hermes sandbox. To add or update just the rotator later, run [`scripts/setup-rotator.sh`](scripts/setup-rotator.sh).

### Run locally or in the Web Console

| Where | Command |
|---|---|
| **Local** | `sbx run --name hermes mcavage/hermes-signal:latest` |
| **Cloud (ephemeral)** | `sbx --cloud run mcavage/hermes-signal:latest` |
| **Web Console** | **New → Add a public kit →** `mcavage/hermes-signal:latest` |
| **Leaner (no browser)** | Add `--no-browser` to `setup-cloud.sh` (or `--kit-arg hermes-signal.browser=false`) |

### Let your coding agent install it

This repo ships a standard [`agentskills.io`](https://agentskills.io) skill at [`skills/hermes-signal/SKILL.md`](skills/hermes-signal/SKILL.md). Point Claude Code, Codex, OpenCode, or Hermes at this repo and ask it to deploy, configure, or operate `hermes-signal`.

---

## How it's isolated

```
sandbox microVM (admin plane: thin sbx/shell, owns docker.sock)
 ├── hs-hermes   DHI Python 3.14 · immutable Hermes · read-only · no root · no Docker
 ├── hs-signal   DHI Java 25 · signal-cli + note-to-self proxy · owns Signal keys (uid 1001)
 └── hs-browser  DHI Debian 13 · on-demand Chromium · own sandbox ON · zero Hermes files (optional)
```

Every container has `--read-only`, `--cap-drop ALL`, `no-new-privileges`, memory/PID limits, and host firewall rules forcing all egress through the sandbox proxy.

---

## Documentation

- **[Architecture & Hardening](docs/architecture.md)** — container topology, DHI base breakdown, Docker Hub repos, daily CI & smoke tests, running your own publisher.
- **[Operations & Configuration](docs/operations.md)** — kit arguments (`autoUpdateTime`, `browser`, `signalMode`, `skillsRepo`), cloud volumes, unattended root-VM rotation, Day-2 commands, backups, models & skills.
- **[Security Model](docs/security.md)** — isolation boundaries, `note-to-self` proxy filtering, live `doctor` checks, and threat-model scope.
- **[Agent Skill](skills/hermes-signal/SKILL.md)** — `agentskills.io` instructions for automated install and Day-2 operations.

---

## License

[MIT](LICENSE). Hermes Agent is by [Nous Research](https://nousresearch.com) (MIT); `signal-cli` by [AsamK](https://github.com/AsamK/signal-cli). Independent project, not affiliated with Nous Research, Signal Messenger, or Docker.
