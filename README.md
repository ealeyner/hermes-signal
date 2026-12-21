# hermes-signal

[![Docker Sandboxes kit v3](https://img.shields.io/badge/Docker_Sandboxes-sbx%2B-2496ED?style=flat-square&logo=docker&logoColor=white)](https://docs.docker.com/ai/sandboxes/)
[![Docker Hardened Images](https://img.shields.io/badge/Docker_Hardened_Images-dhi.io-2496ED?style=flat-square&logo=docker&logoColor=white)](https://www.docker.com/products/hardened-images/)
[![publish](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml/badge.svg)](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green?style=flat-square)](LICENSE)

**Text yourself on Signal. [Hermes Agent](https://hermes-agent.nousresearch.com/) texts back, even with your laptop shut.**

Open **Note to Self** on your phone and send: *"Check the latest Hermes Agent release and tell me what changed, then remind me tomorrow morning."* Your agent runs 24/7 in a hardened cloud microVM with a real terminal, on-demand Chromium, memories, cron, and skills, with **zero model API keys inside the box** and **zero access to the rest of your Signal chats**.

## Why hackers actually want this stack

Running an always-on personal agent (Hermes, OpenClaw, whatever) usually means picking between a sleeping laptop or a DIY VPS where a single prompt-injected web page can read your `.env`, dump your chat database, and call anywhere on the internet.

`hermes-signal` stacks five real isolation layers together on [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/) and [Docker Hardened Images](https://www.docker.com/products/hardened-images/) (`dhi.io`), and verifies them live from the inside:

1. **MicroVM + enforced egress allowlist ([`kit/hermes-signal.yaml`](kit/hermes-signal.yaml)).** The whole stack runs inside a dedicated sandbox microVM whose host proxy enforces an explicit domain allowlist (GitHub, PyPI, `*.signal.org`, Docker Hub, Docker AI Models). Host `iptables` rules in [`base/bin/hermes-containers`](base/bin/hermes-containers) drop all direct internet from every container so nothing bypasses the proxy.
2. **Three locked-down containers on Docker Hardened Images.**
   - `hs-hermes` (`dhi.io/python:3.14-debian13-dev`): Hermes packaged read-only at `/opt/hermes-agent/.venv`, so a prompt injection can't trojanize the agent's own binaries. No root, no `sudo`, no Docker socket, `--read-only`, `--cap-drop ALL`, `no-new-privileges`.
   - `hs-signal` (`dhi.io/eclipse-temurin:25-jdk-dev`): `signal-cli` running as uid `1001` with its own key directory that `hs-hermes` cannot see or mount.
   - `hs-browser` (`dhi.io/debian-base:trixie-dev`): native Chromium starting on demand (drops to ~10 MB after 5 min idle), zero Hermes files mounted, Chromium's own renderer sandbox kept **ON** via [`seccomp-chromium.json`](base/etc/seccomp-chromium.json). Pass `--kit-arg hermes-signal.browser=false` to skip it completely.
3. **In-memory Signal Note-to-Self firewall ([`base/bin/signal-proxy`](base/bin/signal-proxy)).** No second phone number required. The sandbox links as a secondary Signal device, and `signal-proxy` sits in front of `signal-cli`: every DM, group, contact, receipt, and attachment outside your own Note-to-Self thread is dropped in memory before Hermes ever sees a byte, and outbound sends are restricted to yourself. (Running a dedicated bot number? Flip `signalMode=all`.)
4. **Zero API keys in the sandbox.** Models come from Docker AI Models (`docker/inference`) via the host-side credential proxy. Nothing to paste into `.env`, nothing on disk for an attacker to exfiltrate. Telemetry is answered **off**.
5. **Nightly self-updates against CVEs.** GitHub Actions checks daily for new Hermes releases and DHI base refreshes across `sbx/shell`, Python 3.14, Debian 13, and Java 25, smoke-tests amd64 and arm64, and publishes only green builds. Your sandbox checks and rolls its container images nightly at `00:30 PT`. If the root `sbx/shell` VM moves forward, it alerts you on Signal, or an optional separate locked-down `shell` schedule rotates the VM at `01:00 PT` while keeping Docker Cloud credentials completely outside your Hermes sandbox.

### Runs on the sbx+ Included shape (tiny footprint)

[Docker lists sbx+ at $20/month](https://www.docker.com/pricing/#agents) (limited-time pricing), which includes **one always-on 2 GB cloud sandbox and $30/month in Docker AI Models credit** (extra compute and top-ups are billed separately). Measured on the 1 vCPU / 2 GiB shape (`--type micro`, same dimensions as `included`):

- **~11–12 seconds** to create the sandbox (thin admin plane: ~1.2 MB over `sbx/shell`; runtime containers pull in the background on first start).
- **286 MB RAM** used out of 1,994 MB with all three containers running idle.
- **2.9 GB disk** used out of 9.9 GB (70% free headroom).

## Start in 60 seconds

Prerequisites: Signal on your phone, the [`sbx` CLI](https://docs.docker.com/sandboxes-cli/install/) (0.45.0+), and an sbx+ account.

**1. Create the persistent volume and launch the sandbox.** The 89 MB cloud volume keeps your Signal link and saved Hermes state (skills, memories, cron, DBs) across rebuilds.

```bash
sbx login
sbx --cloud volume create hermes-data
sbx --cloud run --detach --type included --ttl none --name hermes-signal \
  -v hermes-data:/var/lib/hermes-signal mcavage/hermes-signal:latest
```

**2. Link Signal.** Use your E.164 phone number and scan the terminal QR in **Signal → Settings → Linked devices → Link new device**:

```bash
sbx --cloud exec -it hermes-signal hermes-signal link +15551234567
```

**3. Verify the lockdown and text Note to Self.**

```bash
sbx --cloud exec hermes-signal hermes-signal doctor
```

Real output from a live 1 vCPU / 2 GiB cloud sandbox (26 container checks + Hermes + Signal):

```text
Containers
   ok    hs-signal running / no capabilities / rootfs read-only / non-root / no docker socket
   ok    hs-hermes running / no capabilities / rootfs read-only / non-root / no docker socket
   ok    hs-browser running / no capabilities / rootfs read-only / non-root / no docker socket
   ok    hermes cannot read the Signal data
   ok    browser has none of Hermes's files
   ok    hermes drives the browser over DevTools
   ok    browser keeps Chromium's own sandbox on
   ok    direct internet from hermes is blocked
   ok    direct internet from signal is blocked
   ok    egress through the sandbox proxy works
Hermes
  ok    Hermes packaged in DHI container (Hermes Agent v1.0.8)
  ok    gateway RUNNING · HTTPS_PROXY verified · auto-update (00:30 America/Los_Angeles)
```

Open Signal, message **Note to Self**, and Hermes replies.

## Optional automation & other ways to run

- **One-command cloud setup + nightly root-VM rotator:** [`scripts/setup-cloud.sh`](scripts/setup-cloud.sh) runs the steps above and optionally configures a separate locked-down `sbx --cloud schedule` ([`scripts/setup-rotator.sh`](scripts/setup-rotator.sh)) at `01:00 PT` to rotate the root `sbx/shell` VM when its DHI base updates. Inspect first or pin with `--script-ref <commit-sha>`, or preview with `./scripts/setup-cloud.sh --dry-run` (pass `--no-rotator` to skip rotation).
- **Let your coding agent deploy it:** this repo ships an [`agentskills.io`](https://agentskills.io) skill at [`skills/hermes-signal/SKILL.md`](skills/hermes-signal/SKILL.md) for Claude Code, Codex, OpenCode, or Hermes.
- **Run locally:** `sbx run --name hermes-signal mcavage/hermes-signal:latest`
- **Web Console:** **New → Add a public kit →** `mcavage/hermes-signal:latest`
- **Leaner without Chromium:** pass `--kit-arg hermes-signal.browser=false` (or `--no-browser` to `setup-cloud.sh`).
- **Mount your skills repo:** pass `--kit-arg hermes-signal.skillsRepo=https://github.com/<you>/skills`.

## Honest boundaries

Container isolation stops a prompt-injected agent from reading your Signal identity keys, modifying Hermes's binaries, bypassing the egress proxy, or touching Docker Cloud credentials (the optional rotator runs in a separate ephemeral `shell` sandbox with no LLM and no Signal access). It does **not** stop a compromised agent from sending messages to your Note-to-Self thread while running, editing its own `~/.hermes/config.yaml`, or reading cookies in the throwaway Chromium session (keep the browser logged out of sensitive accounts). You can revoke the linked device anytime from your phone. Full threat model in [`docs/security.md`](docs/security.md).

## Docs

- **[Architecture & Hardening](docs/architecture.md)**: container topology, DHI bases, Docker Hub repos, daily CI smoke tests, running your own publisher.
- **[Operations & Configuration](docs/operations.md)**: kit arguments (`autoUpdateTime`, `browser`, `signalMode`, `skillsRepo`), cloud volumes, unattended root-VM rotation, Day-2 commands, backups, models, and skills.
- **[Security Model](docs/security.md)**: isolation boundaries, `signal-proxy` filtering rules, live `doctor` assertions, and what isn't covered.
- **[Verification & Testing](TESTING.md)**: smoke tests, kit validation, and live cloud benchmarks.
- **[Agent Skill](skills/hermes-signal/SKILL.md)**: `agentskills.io` instructions for automated setup and Day-2 operations.

## License

[MIT](LICENSE). Hermes Agent is by [Nous Research](https://nousresearch.com) (MIT); `signal-cli` by [AsamK](https://github.com/AsamK/signal-cli). Independent project, not affiliated with Nous Research, Signal Messenger, or Docker.
