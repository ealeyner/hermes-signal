# Security Model

## Core principles

1. **Zero provider or cloud credentials in the sandbox.** Models route through Docker Sandboxes' host-side credential proxy (`docker/inference`). Unattended root-VM rotation (if enabled) runs in a *separate* ephemeral `shell` sandbox with no LLM and no Signal access, so the Hermes sandbox never holds a Docker PAT.
2. **Compartmentalized containers.** The agent (`hs-hermes`) has no root, no `sudo`, no Docker socket, no Linux capabilities (`--cap-drop ALL`), `no-new-privileges`, a read-only root filesystem, and an immutable Hermes runtime (`/opt/hermes-agent`).
3. **Key & browser isolation.** Signal identity keys live in `/var/lib/hermes-signal/signal-cli` (uid `1001`, mounted only into `hs-signal`). Chromium runs in `hs-browser` with zero Hermes files mounted, a throwaway tmpfs profile, and Chromium's own renderer sandbox ON (`seccomp-chromium.json`).
4. **Note-to-Self firewall by default.** In the default `signalMode=note-to-self`, `signal-proxy` inside `hs-signal` drops every message, contact, group, sync event, receipt, and attachment outside your own Note-to-Self thread *before* Hermes ever sees it.
5. **Proxy-only egress.** Host `iptables` rules (`DOCKER-USER` / `INPUT`) drop direct internet traffic from all containers and permit only inter-container traffic and the sandbox egress proxy, ensuring the kit's network policy and credential proxy apply uniformly.
6. **Admin-plane boundary.** The sandbox host owns `docker.sock` and never executes code from `~/.hermes` or the workspace. `docker/inference`'s adapter runs on the host's system `python3` + `PyYAML`, never touching agent-writable files.
7. **No message logging.** `signal-cli` runs with `--no-receive-stdout` and scrubbed logs so message contents are never written to container logs.

## Verify from the inside

Run `hermes-signal doctor` (or `hermes-containers check`) to execute all 26 live lockdown assertions from inside the running containers — verifying read-only rootfs, dropped capabilities, non-root UIDs, missing Docker socket, blocked direct internet, working proxy egress, Signal/browser filesystem isolation, and Chromium seccomp renderer sandboxing.

## What is not covered

- **Signal API during runtime:** A compromised agent can still call the allowed subset of `http://signal:8080` while the sandbox runs (in `note-to-self` mode this is restricted to Note-to-Self only; in `all` mode use a dedicated bot number and an allowlist).
- **Agent-writable config:** `~/.hermes/.env` and `~/.hermes/config.yaml` are writable by the agent, so a compromised agent can edit its own Hermes config or allowlist.
- **Browser cookies:** Hermes's `browser_cdp` tool can read cookies from any site logged into the throwaway Chromium session (which resets after 5m idle). Keep the browser logged out of sensitive accounts.
- **Kernel/runc boundary:** Container isolation assumes no kernel or container-runtime escape.
- **Signal device revocation:** Treat a linked sandbox as a secondary device on your Signal account; revoke it anytime from **Signal → Settings → Linked devices**.
