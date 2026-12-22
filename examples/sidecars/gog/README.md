# Isolated `gog` (Google Workspace) Sidecar Example

This example runs [`openclaw/gogcli`](https://github.com/openclaw/gogcli) in an isolated sidecar container (`hs-gog`) on `hs-net`, using the reusable CLI-over-HTTP bridge (`examples/sidecars/cli-bridge/cli-bridge-server.py`).

## Why a sidecar instead of installing `gog` inside `hs-hermes`?

- **OAuth tokens never enter `hs-hermes`.** Credentials and the encrypted file keyring password live in `/var/lib/hermes-signal/sidecars/gog` (uid `1002`, mode `0700`), persisted on your cloud volume and completely unreachable from the agent container.
- **No token-exfiltration commands.** `CLI_DENY_SUBCOMMANDS=auth` blocks `gog auth ...` (including `auth export` / `auth tokens`) over the agent bridge. You authenticate once from the sandbox admin shell.
- **Zero skill/prompt friction.** `hermes-containers` mounts `hs-cli-shim` read-only at `/usr/local/bin/gog` inside `hs-hermes`, so Hermes runs `gog gmail search ...`, `gog calendar list ...`, etc. exactly like a local CLI.
- **Same lockdown.** `hs-gog` inherits read-only rootfs, `--cap-drop ALL`, `no-new-privileges`, `hs-net` iptables egress firewall, proxy CA, cgroup memory/OOM monitoring, and `hermes-signal status` / `doctor` / `logs`.

---

## 1. Build and push the sidecar image

From the **repository root** (so Docker can include `examples/sidecars/cli-bridge/cli-bridge-server.py`):

```bash
docker buildx build --platform linux/amd64,linux/arm64 \
  -f examples/sidecars/gog/Dockerfile \
  -t docker.io/<your-docker-user>/hermes-sidecar-gog:latest \
  --push .
```

*(Make the repo public so the sandbox's Docker engine can pull it anonymously, matching `hermes-signal-runtime`.)*

---

## 2. Attach it to your sandbox (two ways)

### Option A: Quick ad-hoc setup (no mixin kit needed)

Allow Google Workspace API hosts when creating the sandbox:

```bash
scripts/setup-cloud.sh \
  --allow-network '*.googleapis.com:443' \
  --allow-network oauth2.googleapis.com:443 \
  --allow-network accounts.google.com:443
```

Then register the sidecar from the sandbox admin shell (persists on `/var/lib/hermes-signal/sidecars.d/gog.conf` across VM recreates):

```bash
sbx --cloud exec hermes-signal hermes-signal sidecar add gog \
  docker.io/<your-docker-user>/hermes-sidecar-gog:latest \
  --shim gog \
  --port 8080 \
  --health-path /healthz \
  --data-mount /data \
  --user 1002:1002 \
  --memory 256m \
  --memory-low 128m \
  --env CLI_DENY_SUBCOMMANDS=auth
```

### Option B: As a reusable `sbx` mixin kit

See `kit/gog-mixin.yaml` and `kit/Dockerfile` — they declare the Google Workspace `network-policy@1`, install `/etc/hermes-signal/sidecars.d/gog.conf`, and append a `gog` hint to `AGENTS.md`. Compose it alongside `mcavage/hermes-signal-workload` and `docker/inference` in a `kind: set` kit.

---

## 3. Authenticate `gog` once from the admin shell

First create a Google Cloud OAuth Desktop client (or reuse an existing one):

1. In Google Cloud Console, enable the APIs you want (e.g. **Gmail API**, **Google Calendar API**, **Google Drive API**).
2. Under **APIs & Services → Credentials**, create an **OAuth client ID** of type **Desktop app** and download the JSON as `credentials.json`.
3. Copy `credentials.json` onto the sandbox and into the sidecar's private data directory (never into `~/workspace` or `~/.hermes`):

```bash
sbx --cloud cp ./credentials.json hermes-signal:/tmp/gog-credentials.json
sbx --cloud exec hermes-signal sh -c '
  sudo install -o 1002 -g 1002 -m 0600 /tmp/gog-credentials.json /var/lib/hermes-signal/sidecars/gog/credentials.json
  rm -f /tmp/gog-credentials.json
'
```

Now authenticate inside `hs-gog` from the sandbox admin shell (`entrypoint.sh` auto-generates `/data/.keyring-password` on first start):

```bash
sbx --cloud exec -it hermes-signal hermes-signal sidecar exec gog \
  sh -c 'GOG_KEYRING_PASSWORD="$(cat /data/.keyring-password)" gog auth credentials /data/credentials.json'

sbx --cloud exec -it hermes-signal hermes-signal sidecar exec gog \
  sh -c 'GOG_KEYRING_PASSWORD="$(cat /data/.keyring-password)" gog auth add you@gmail.com --services gmail,calendar,drive --manual'
```

Verify from inside `hs-hermes`:

```bash
sbx --cloud exec hermes-signal hermes-signal doctor
sbx --cloud exec hermes-signal docker exec hs-hermes gog gmail search "in:inbox" --max 3
sbx --cloud exec hermes-signal docker exec hs-hermes gog auth list   # blocked (HTTP 403, exit 126)
```

---

## Reusing this pattern for `o365` / `m365` or any other CLI

`examples/sidecars/cli-bridge/cli-bridge-server.py` is completely CLI-agnostic. To isolate **any** other CLI (Microsoft 365 `m365`, `stripe`, `linear`, `aws`, `gh`, etc.):

1. Copy `examples/sidecars/gog/Dockerfile` and replace the binary install step with your CLI (e.g., `@pnp/cli-microsoft365` or a Go binary).
2. Set `ENV CLI_BIN=/usr/local/bin/<cli>` and `ENV CLI_DENY_SUBCOMMANDS=login,logout,auth,configure` (whatever subcommands expose or mutate credentials).
3. Point the CLI's config/token directory at `/data` (e.g., `HOME=/data` or `XDG_CONFIG_HOME=/data/config`).
4. Register it with `hermes-signal sidecar add <name> <image> --shim <cli> --data-mount /data --user 1003:1003 ...` (pick a distinct UID per sidecar so sidecars can't read each other's credentials either) and allow its API hosts via `--allow-network` or a mixin kit.
