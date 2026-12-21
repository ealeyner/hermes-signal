---
name: hermes-signal
description: Install, configure, link Signal, set up unattended root-VM rotation, and operate a 24/7 Hermes Agent + Signal Docker Sandbox (`mcavage/hermes-signal`). Use when a user asks to install, deploy, update, rotate, back up, or troubleshoot `hermes-signal` in Docker Sandboxes (local or cloud).
---

# hermes-signal

Deploy and operate [`mcavage/hermes-signal`](https://github.com/mcavage/hermes-signal) — an always-on Hermes Agent you can text on Signal, running in a Docker Sandbox with isolated Docker Hardened Images containers (`hs-hermes` on DHI Python 3.14, `hs-signal` on DHI Java 25, optional `hs-browser` on DHI Debian 13 Chromium) and Docker AI Models (`docker/inference`, zero personal provider keys in the sandbox).

## Prerequisites

1. Verify `sbx` is installed and signed in (`sbx --version` and `sbx --cloud ls` for cloud).
2. If not installed, direct the user to `https://docs.docker.com/sandboxes-cli/install/` and `sbx login`.

## 1. Install / Deploy a 24/7 Cloud Sandbox

Use `scripts/setup-cloud.sh` (from a local checkout or via `curl` from `mcavage/hermes-signal`). All parameters default to sensible values (`name=hermes-24x7`, `volume=hermes-data`, `type=included`, `ttl=none`, `kit=mcavage/hermes-signal:latest`, `browser=true`, `signalMode=note-to-self`, `autoUpdateTime=00:30`, `autoUpdateTz=America/Los_Angeles`).

```bash
# Default 24/7 cloud deployment (included 2 GB shape + persistent 89 MB cloud volume)
curl -fsSL https://raw.githubusercontent.com/mcavage/hermes-signal/main/scripts/setup-cloud.sh | bash

# Example with overrides (leaner without browser, custom update time, external skills repo)
curl -fsSL https://raw.githubusercontent.com/mcavage/hermes-signal/main/scripts/setup-cloud.sh | bash -s -- \
  --name hermes-24x7 \
  --no-browser \
  --update-time 02:00 \
  --update-tz America/New_York \
  --skills-repo https://github.com/<user>/skills
```

- Pass `--dry-run` first if the user wants to preview the exact `sbx` commands.
- For a **local** sandbox instead of cloud: `sbx run --name hermes mcavage/hermes-signal:latest`.
- Note: on Cloud, `sbx` prints `warning: kit storage at /home/agent/.hermes is not provisioned for cloud sandboxes` — this is expected; Signal keys and compact Hermes state live on the `-v hermes-data:/var/lib/hermes-signal` cloud volume.

## 2. Optional: Unattended Root-VM Rotation

Container images (`hs-hermes`, `hs-signal`, `hs-browser`) already auto-upgrade in place daily at `autoUpdateTime` (default `00:30 PT`). To also rotate the root `sbx/shell` VM hands-free when a new DHI base publishes — without ever putting Docker Cloud credentials inside the Hermes sandbox — run `scripts/setup-rotator.sh` (or pass `--with-rotator` to `setup-cloud.sh`).

**Credential safety rules:**
- NEVER commit, log, or echo `DOCKER_PAT`.
- Ask the user to run `scripts/setup-rotator.sh` interactively (it prompts with `read -rsp` and cleans up its `0600` temp env file on exit) OR provide `DOCKER_USERNAME` / `DOCKER_PAT` via their own environment.

```bash
# Sets up a locked-down `sbx --cloud schedule` on `shell` at 01:00 PT (30 min after 00:30 PT container updates)
curl -fsSL https://raw.githubusercontent.com/mcavage/hermes-signal/main/scripts/setup-rotator.sh | bash

# If the user customized sandbox name, shape, update time, or kit args:
curl -fsSL https://raw.githubusercontent.com/mcavage/hermes-signal/main/scripts/setup-rotator.sh | bash -s -- \
  --name my-hermes \
  --time 02:30 \
  --timezone America/New_York \
  --kit-arg hermes-signal.browser=false
```

- Test the schedule immediately: `sbx --cloud schedule run rotate-hermes-24x7`
- Check run history: `sbx --cloud schedule runs rotate-hermes-24x7`

## 3. Link Signal & Verify Health

Linking Signal requires the user to scan a QR code from their phone (Signal → Settings → Linked devices → Link new device), so give the user the exact interactive command to run:

```bash
sbx --cloud exec -it hermes-24x7 hermes-signal link +15551234567
```

After linking, verify everything end-to-end:

```bash
sbx --cloud exec hermes-24x7 hermes-signal doctor
```

- In the default `note-to-self` mode, `hs-signal` drops all non-Note-to-Self chats/contacts/groups before Hermes ever sees them, and `SIGNAL_ALLOWED_USERS` defaults to the linked number.
- For a dedicated bot number, deploy with `--signal-mode all` and configure `hermes-signal allow +1...,+1...`.

## 4. Day-2 Operations

| Task | Command (replace `hermes-24x7` with sandbox name) |
|---|---|
| Health & lockdown check | `sbx --cloud exec hermes-24x7 hermes-signal doctor` |
| Status & pending root-VM notice | `sbx --cloud exec hermes-24x7 hermes-signal status` |
| Check/apply container image updates now | `sbx --cloud exec hermes-24x7 hermes-signal update` |
| Force-pull & recreate containers | `sbx --cloud exec hermes-24x7 hermes-signal upgrade` |
| Flush Hermes state to cloud volume | `sbx --cloud exec hermes-24x7 hermes-signal save` |
| Portable backup (Hermes state + Signal keys) | `sbx --cloud exec hermes-24x7 hermes-signal backup /tmp/backup.tar.gz && sbx --cloud cp hermes-24x7:/tmp/backup.tar.gz ./backup.tar.gz` |
| Logs | `sbx --cloud exec hermes-24x7 hermes-signal logs [gateway\|signal\|browser\|autoupdate\|bootstrap]` |
| Safe manual recreate (preserves cloud volume) | `sbx --cloud exec hermes-24x7 hermes-signal save && sbx --cloud stop hermes-24x7` (wait until stopped) `&& sbx --cloud rm --force hermes-24x7` then re-run `setup-cloud.sh` |
