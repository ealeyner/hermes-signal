# Pluggable Sidecar Containers

`hermes-signal` lets you plug additional isolated containers into the sandbox (for example, Google Workspace via `gog`, Microsoft 365 / `o365`, or private MCP servers) while preserving the same security boundary as `hs-signal` and `hs-browser`:

- Credentials stay on `/var/lib/hermes-signal/sidecars/<name>` (uid-isolated, persisted on the cloud volume, **never mounted in `hs-hermes`**).
- Every sidecar runs read-only, non-root, `--cap-drop ALL`, `no-new-privileges`, and egress-firewalled to the sandbox proxy on `hs-net`.
- Sidecar configs are **root-owned** — never stored in `~/.hermes`, so a prompt-injected agent cannot define or modify containers.

## Where sidecar configs live

`hermes-containers` loads `*.conf` files from two root-owned directories (if the same name appears in both, `/var/lib/hermes-signal/sidecars.d` wins):

| Directory | Purpose | Survives cloud VM recreate? |
|---|---|---|
| `/etc/hermes-signal/sidecars.d/<name>.conf` | Shipped by an `sbx` mixin kit at build time | Yes (in kit image) |
| `/var/lib/hermes-signal/sidecars.d/<name>.conf` | Managed via `hermes-signal sidecar add/remove` | Yes (on persistent cloud volume) |

Names must match `^[a-z][a-z0-9-]{0,31}$` and cannot collide with built-in names (`hermes`, `signal`, `browser`, `lightpanda`, `all`).

## Security & `.conf` format

Configs under `/var/lib/hermes-signal/sidecars.d/` are stored `0640 root:agent` (writable only by root, never mounted into `hs-hermes` or any other container). Every sidecar receives `HS_ALLOWED_CLIENT_IP=172.30.0.10` (`hs-hermes` only) and, when `CLI_SHIM` is configured, a per-sandbox random `HS_BRIDGE_TOKEN` bearer secret shared only with `hs-hermes`.

Strict `KEY=VALUE` lines (parsed without `eval` or `source`; unknown keys and shim env-key collisions are rejected; inline `#` comments preceded by whitespace are stripped):

```ini
# Required
IMAGE=docker.io/you/hermes-sidecar-gog:latest

# Optional (locked-down defaults shown)
USER=1002:1002          # Numeric non-root uid:gid (uid 0 is refused)
MEMORY=256m             # Memory cap on >= 3 GB VMs
MEMORY_LOW=128m         # Memory cap on < 3 GB (Micro/Included) VMs
PIDS_LIMIT=256          # Process limit
TMPFS_SIZE=64m          # Writable /tmp tmpfs size
DATA_MOUNT=/data        # Mounts /var/lib/hermes-signal/sidecars/<name>:<path> (mode 0700, owned by USER)
PORT=8080               # Optional HTTP/TCP port (defaults to 8080 when CLI_SHIM is set)
HEALTH_PATH=/healthz    # Optional HTTP path checked by `hermes-containers check`
AUTO_UPDATE=true        # Include image in `hermes-signal upgrade`

# Repeatable keys
ENV=KEY=VALUE           # Static env vars passed into the sidecar
PASS_ENV=HOST_VAR       # Forward host sandbox env var into the sidecar if set
HERMES_ENV=KEY=VALUE    # Export env var into hs-hermes (e.g. MCP URL)
CLI_SHIM=gog            # Bind-mount /opt/hermes-signal/bin/hs-cli-shim at /usr/local/bin/<cmd>:ro in hs-hermes
```

## Two integration patterns

1. **CLI-over-HTTP (`CLI_SHIM`):** For CLIs like `gog`, `o365`/`m365`, `stripe`, `linear`, or `aws`. Wrap the CLI inside the sidecar with the reusable zero-dependency `examples/sidecars/cli-bridge/cli-bridge-server.py` (supports `CLI_DENY_SUBCOMMANDS` / `CLI_ALLOW_SUBCOMMANDS` so credential-export subcommands are blocked). `CLI_SHIM=<cmd>` mounts `hs-cli-shim` at `/usr/local/bin/<cmd>:ro` inside `hs-hermes`, so Hermes invokes `<cmd>` normally while tokens stay inside the sidecar.
2. **Native HTTP / MCP server:** Omit `CLI_SHIM` and set `HERMES_ENV=MY_MCP_URL=http://<name>:<port>/mcp`. `<name>` is automatically added to `NO_PROXY` across all containers.

## Admin commands

Run from the sandbox admin shell (`sbx --cloud exec -it <name> bash`):

```bash
hermes-signal sidecar list
hermes-signal sidecar add <name> <image> [--shim CMD] [--port PORT] [--data-mount PATH] [--user UID:GID] [--memory MEM] [--memory-low MEM] [--health-path PATH] [--env K=V] [--pass-env VAR] [--hermes-env K=V] [--no-autoupdate]
hermes-signal sidecar exec <name> <command...>
hermes-signal sidecar remove <name>
hermes-signal logs <name>
hermes-signal restart <name>
```

See [`examples/sidecars/gog/`](../examples/sidecars/gog/) for a complete end-to-end Google Workspace (`gog`) sidecar, mixin kit template, and recipe for adapting it to other CLIs.
