![Hermes Agent](https://raw.githubusercontent.com/NousResearch/hermes-agent/main/assets/banner.png)

# hermes-signal

[![Docker Sandboxes kit v3](https://img.shields.io/badge/Docker_Sandboxes-sbx%2B_ready-2496ED?style=flat-square&logo=docker&logoColor=white)](https://docs.docker.com/ai/sandboxes/)
[![Docker Hardened Images](https://img.shields.io/badge/Docker_Hardened_Images-free_%26_open_source-2496ED?style=flat-square&logo=docker&logoColor=white)](https://www.docker.com/products/hardened-images/)
[![publish](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml/badge.svg)](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green?style=flat-square)](LICENSE)

**Run an always-on [Hermes Agent](https://hermes-agent.nousresearch.com/) you can text on Signal, in 60 seconds, on your sbx+ Included cloud sandbox.**

No VPS to rent or babysit. No API keys sitting on disk waiting for a prompt injection. No leaving your laptop lid open so cron jobs don't die. One command boots a locked-down 24/7 Hermes + Signal + Chromium stack in ~12 seconds, links to your phone with a QR code, and patches itself against CVEs while you sleep.

## The problem with DIY personal agents

Running an agent like Hermes or OpenClaw 24/7 usually forces a bad trade. Either you stick it on a spare machine that goes to sleep, or you rent a cloud VM and spend your weekends wiring up `systemd`, updating Python, `signal-cli`, and Chromium by hand, and hoping a prompt-injected web page never reads your `.env` or your Signal database.

`hermes-signal` fixes that by running the whole stack as a [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/) kit on **sbx+**:

- **Fits on your 2 GB Included cloud sandbox.** Boots in ~12 seconds (not 5 minutes). With all three containers up, it uses ~286 MB of RAM and 2.9 GB of your 9.9 GB root disk. Chromium starts on demand and shuts down after 5 minutes idle (~10 MB idle). Don't need browser tools? Pass `--no-browser` and skip it altogether.
- **Zero API keys inside the box.** Models come from Docker AI Models (`docker/inference`) through the host credential proxy. Even if an attacker takes over the agent's shell, there are no provider keys on disk to exfiltrate. Telemetry is answered **off**.
- **Note-to-Self firewall by default.** Scan one QR code to link Signal. A filtering proxy inside the Signal container drops every other DM, group, contact, and sync event in memory before Hermes ever sees a byte. Only your Note-to-Self thread gets through (switch to `--signal-mode all` if you run a dedicated bot number).
- **Real compartmentalization, proved live.** Hermes (DHI Python 3.14), `signal-cli` (DHI Java 25), and Chromium (DHI Debian 13) run in separate read-only, non-root, capability-free containers with zero shared secrets. Hermes's own code is immutable (`/opt/hermes-agent`), Signal identity keys are unreadable to the agent (uid `1001`), and host `iptables` drops direct internet so every packet goes through the sandbox egress proxy. `hermes-signal doctor` runs 26 live assertions from *inside* the containers to prove it.
- **Patches itself every night.** GitHub Actions checks daily for new Hermes releases and security updates across `sbx/shell` and all three Docker Hardened Images bases, smoke-tests amd64 + arm64, and publishes only green builds. Your sandbox auto-upgrades its containers at `00:30 PT`, and a separate locked-down `shell` schedule rotates the root VM at `01:00 PT` whenever `sbx/shell` moves forward, preserving your Signal link, skills, memories, and cron on your persistent cloud volume.

## Get it running in 60 seconds

### 24/7 on sbx+ Cloud (recommended)

One command creates your persistent cloud volume (`hermes-data`), boots `hermes-signal` on the 2 GB Included shape (`--ttl none`), and wires up the nightly root-VM rotator schedule (auto-detecting your Docker login from your local Docker credential store; pass `--no-rotator` to skip):

```bash
sbx login
curl -fsSL https://raw.githubusercontent.com/mcavage/hermes-signal/main/scripts/setup-cloud.sh | bash
```

Link Signal (scan the QR in **Signal → Settings → Linked devices**) and run the 26-point lockdown check:

```bash
sbx --cloud exec -it hermes-signal hermes-signal link +15551234567
sbx --cloud exec hermes-signal hermes-signal doctor
```

Open Signal, text **Note to Self**, and your agent is live.

### Or let your coding agent install it

This repo ships a standard [`agentskills.io`](https://agentskills.io) skill at [`skills/hermes-signal/SKILL.md`](skills/hermes-signal/SKILL.md). Point Claude Code, Codex, OpenCode, or Hermes at `github.com/mcavage/hermes-signal` and tell it to deploy, customize, or operate the stack for you.

### Local, Web Console, or custom flags

| Mode | Command |
|---|---|
| **Local sandbox** | `sbx run --name hermes-signal mcavage/hermes-signal:latest` |
| **Ephemeral cloud test** | `sbx --cloud run mcavage/hermes-signal:latest` |
| **Web Console** | **New → Add a public kit →** `mcavage/hermes-signal:latest` |
| **Skip Chromium (leaner)** | `curl -fsSL .../scripts/setup-cloud.sh \| bash -s -- --no-browser` |
| **Add your skills repo** | `curl -fsSL .../scripts/setup-cloud.sh \| bash -s -- --skills-repo https://github.com/<you>/skills` |
| **Custom update window** | `curl -fsSL .../scripts/setup-cloud.sh \| bash -s -- --update-time 02:00 --update-tz America/New_York` |

## What's actually running inside the sandbox

```
sandbox microVM (thin sbx/shell admin plane: ~1.2 MB over base, owns docker.sock)
 ├── hs-hermes   DHI Python 3.14 · immutable /opt/hermes-agent · read-only · no root · no Docker
 ├── hs-signal   DHI Java 25 · signal-cli + note-to-self proxy · owns Signal keys (uid 1001)
 └── hs-browser  DHI Debian 13 · on-demand Chromium · own sandbox ON · zero Hermes files
```

Be honest about boundaries: container isolation stops a prompt-injected agent from reading your Signal keys, modifying Hermes's binaries, hitting the internet directly, or touching Docker Cloud credentials (the rotator runs in a separate ephemeral `shell` sandbox). It does *not* stop a compromised agent from using the Note-to-Self API while running, editing its own `~/.hermes/config.yaml`, or reading cookies in the throwaway Chromium session (keep the browser logged out of sensitive accounts). See [`docs/security.md`](docs/security.md) for the full threat model.

## Docs

- **[Architecture & Hardening](docs/architecture.md)**: container topology, DHI bases, Docker Hub repos, daily CI smoke tests, running your own publisher.
- **[Operations & Configuration](docs/operations.md)**: kit arguments (`autoUpdateTime`, `browser`, `signalMode`, `skillsRepo`), cloud volumes, unattended root-VM rotation, Day-2 commands, backups, models, and skills.
- **[Security Model](docs/security.md)**: isolation boundaries, `note-to-self` proxy filtering, live `doctor` assertions, and what isn't covered.
- **[Agent Skill](skills/hermes-signal/SKILL.md)**: `agentskills.io` instructions for automated install and Day-2 ops.

## License

[MIT](LICENSE). Hermes Agent is by [Nous Research](https://nousresearch.com) (MIT); `signal-cli` by [AsamK](https://github.com/AsamK/signal-cli). Independent project, not affiliated with Nous Research, Signal Messenger, or Docker.
