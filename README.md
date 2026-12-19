# hermes-signal — Hermes Agent + Signal on Docker Hardened Images

[![Docker Hardened Images](https://img.shields.io/badge/Docker_Hardened_Images-free_%26_open_source-2496ED?style=flat-square&logo=docker&logoColor=white)](https://www.docker.com/products/hardened-images/) [![publish](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml/badge.svg)](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml) [![License: MIT](https://img.shields.io/badge/License-MIT-green?style=flat-square)](LICENSE)

A Docker Sandboxes **v3 workload kit** that runs Nous Research's Hermes Agent with:
- a supervised messaging gateway;
- Signal connectivity that works;
- a Hermes install that updates itself with `hermes update`.

```
hermes-signal/
├── base/                        # normal Dockerfile → public base image (heavy, rebuilt every 12 h by CI)
│   ├── Dockerfile               # FROM sbx/shell (DHI Debian 13) + Java 25 + signal-cli + supervisord
│   ├── bin/                     # kit scripts → /opt/hermes-signal/bin (first on PATH)
│   │   ├── hermes               # entrypoint/shim: credential fix-ups, gateway cmds → supervisord
│   │   ├── hermes-bootstrap     # installs Hermes into the ~/.hermes volume (install hook)
│   │   ├── hermes-services      # start|stop|status supervisord (startup hook)
│   │   ├── hermes-cred-resolve  # reconciles proxy credential placeholders with Hermes
│   │   ├── hermes-gateway-run   # supervisord program: `hermes gateway run --external-supervisor`
│   │   ├── hermes-autoupdate    # supervisord program: `hermes update --yes` every 12 hours
│   │   ├── signal-daemon        # supervisord program: signal-cli HTTP daemon on 127.0.0.1:8080
│   │   ├── signal-cli-run       # signal-cli with volume config dir + JVM proxy settings
│   │   ├── hermes-signal        # link / allow / status / doctor / logs / restart / update-cli
│   │   ├── hermes-skills-sync   # mounts an external skills repo (e.g. mcavage/skills)
│   │   └── hermes-signal-lib    # shared helpers
│   └── etc/{supervisord.conf, profile.sh}
└── kit/                         # the kit itself (tiny; validated by the sandbox-kit:3 frontend)
    ├── hermes-signal.yaml       # descriptor: volume, network, credentials, hooks, args
    └── hermes-signal.dockerfile # FROM the base image
```

## Why it's built this way

### 1. Why Docker's built-in `hermes-agent` kit has trouble
I pulled `sbx/hermes-agent:latest` (Hermes 1.0.6) and read its descriptor:

| Symptom | Cause in the built-in kit | What this kit does |
|---|---|---|
| `hermes update` doesn't work or acts strangely | Hermes is baked into root-owned `/opt/hermes-agent` with `.git` deleted, and its install stamp says `updateMechanism: external`. It can only be updated by rebuilding the image. | The upstream installer puts Hermes in `~/.hermes/hermes-agent`, owned by `agent` and on a **persistent volume**. `hermes update` works as upstream intends. |
| Gateway dies, or there's "no service manager" | No systemd. Hermes's `gateway install` refuses inside containers, and nothing keeps `gateway run` alive. | **supervisord** runs the gateway as `hermes gateway run --external-supervisor`. |
| Signal doesn't work | No signal-cli, no Java, and no `*.signal.org` in the network policy. | signal-cli 0.14.11 with Java 25, a supervised daemon, and Signal hosts allowed. |
| Wrong provider or 401s, mostly from the gateway | Proxy credential placeholders exist even for unbound providers, so Hermes's auto-detection picks OpenRouter. The built-in fix only runs in the TUI entrypoint. | `hermes-cred-resolve` runs at every start. Its output is sourced by every shell **and** by the gateway launcher. |
| `CERTIFICATE_VERIFY_FAILED` during updates | uv's standalone Python doesn't read the system CA store the way curl does. | `SSL_CERT_FILE`/`REQUESTS_CA_BUNDLE` point at `/etc/ssl/certs/ca-certificates.crt`, where the sandbox adds its proxy CA. |
| State lost when the sandbox is recreated | `~/.hermes` is not a volume. | `volume@1` at `~/.hermes` holds config, sessions, memories, skills, the Signal account, and Hermes itself. |

### 2. Split by how often things change

```
 ┌───────────────────────────── base image (public, DHI) ───────────────┐
 │ sbx/shell: Debian 13 hardened, agent user, sudo, git, uv, python     │
 │ + openjdk-25-jre-headless + signal-cli + supervisor + qrencode       │  changes: with releases
 │ + /opt/hermes-signal/bin/*                                           │  (signal-cli bumps)
 ├───────────────────────────── kit layer (<64 MiB) ────────────────────┤
 │ descriptor: volume, network policy, credentials, hooks, args         │  changes: config
 ├───────────────────────────── ~/.hermes volume ───────────────────────┤
 │ hermes-agent/ (git) · installs/ (PM envs) · tools/ (node, chromium)  │  changes: constantly,
 │ config.yaml · .env · sessions · memories · skills/ · signal-cli/     │  owned by Hermes
 └──────────────────────────────────────────────────────────────────────┘
```

- **The base image is separate because the web console caps a kit's own layers at 64 MiB** compressed. Java and signal-cli alone are about 300 MB. Docker's advice is to put large dependencies in a public base image. The kit only adds the descriptor.
- **Hermes lives on the volume, with a seed in the image.** A Hermes install is about 3 GB with Chromium, and Hermes expects to own its install: its package manager builds versioned "generations" of Python environments, `hermes update` checks out release tags, and it rolls back on failure. Baking it into a root-owned image path (the built-in kit's approach) breaks all of that. So CI installs the current stable release at build time and parks it at `/opt/hermes-seed`. `hermes-bootstrap` copies it into the agent-owned `~/.hermes` volume on first create (seconds instead of minutes, and a version CI has just tested), and from there Hermes updates itself. Non-default choices (`channel=main`, `browser=false`) skip the seed and run the upstream installer. The cost is a base image of roughly 3 GB.
- **The base comes from `docker.io/sbx/shell`, not `dhi.io/sbx-templates:shell`.** Both are DHI-built, but the console requires a *public* base image. `dhi.io` images need a login, and I couldn't authenticate to it from this sandbox (more on that below). If you only ever run locally, you can switch `BASE_IMAGE`.

### 3. Process model without systemd

```
sbx container start
  └─ startup hook: hermes-services start
       ├─ hermes-cred-resolve      → ~/.hermes/credential-auth.env (+ model pin)
       └─ supervisord
            ├─ signal-cli   : signal-cli -a $SIGNAL_ACCOUNT daemon --http 127.0.0.1:8080
            │                 (exit 0 = "not linked yet", stays parked)
            └─ hermes-gateway: hermes gateway run --external-supervisor --replace
                              exit 75 → restart (update, /restart)   exit 78 → park (no platform)
sbx session (TUI) ── /opt/hermes-signal/bin/hermes → ~/.hermes/hermes-agent/.hermes/bin/hermes
```

- **Why `--external-supervisor`:** it tells Hermes that something else owns the process. After `hermes update`, an in-chat `/restart` or `hermes gateway restart`, the gateway drains and exits **75**, and supervisord relaunches it on the new code. Without the flag, Hermes tries systemctl, which doesn't exist here. Or it spawns a detached gateway that nothing supervises, which is the "weird state" you were seeing.
- **Exit 78** is Hermes's "fatal config" code, for example when no messaging platform is configured yet. supervisord treats it as expected and leaves the gateway stopped instead of crash-looping. `hermes-signal link` starts it again.
- **The `hermes gateway start|stop|restart|status` shim** routes these commands to supervisord. `install` explains why it isn't needed. Hand-starting a second gateway with `nohup` or tmux would fight the supervised one for the platform lock, so don't.
- **Local vs cloud lifetime:** `long-running@1` (optional) keeps a local sandbox alive after you detach. Cloud sandboxes keep running after you disconnect anyway. Cloud sandboxes can also be paused for maintenance; processes resume and open connections close. signal-cli reconnects on its own, and the Hermes adapter retries from 2 to 60 seconds.

### 4. The egress proxy is required (for credentials)
Measured from inside a sandbox:

| Path | `api.anthropic.com` certificate | Request with placeholder key |
|---|---|---|
| Through `HTTPS_PROXY` | Docker Sandboxes Credentials Proxy CA (intercepted) | **200**: the real key is injected |
| Direct | Real public certificate | **401**: nothing is injected |

Direct egress can *work* for unauthenticated traffic: Signal, GitHub downloads, PyPI. That's why a missing proxy setting is easy to overlook. **But only proxied requests get your host-stored keys.** So:
- **Hermes (Python)** honours `HTTPS_PROXY` from the environment.
- **signal-cli (Java)** ignores env proxies. `signal-cli-run` converts `HTTPS_PROXY` into JVM flags. Signal isn't intercepted either way.
- **The local signal daemon** at `127.0.0.1` is excluded via `NO_PROXY`.
- **The startup hook lists the proxy vars explicitly**, because supervisord and the gateway inherit its environment. `hermes-signal doctor` checks that the running gateway process actually has `HTTPS_PROXY`. Without it, the TUI works but the gateway 401s on every model call.

### 5. Signal specifics (verified in a sandbox)
- **The proxy doesn't intercept Signal.** I checked: the certificate on `chat.signal.org` through the egress proxy is Signal's own private CA (`O=Signal Messenger, LLC`), which signal-cli pins. So no CA changes are needed. Only the network policy has to allow the hosts (`*.signal.org:443`).
- **`signal-cli link` works through the proxy.** With the JVM proxy settings in place, it opened the provisioning websocket and printed a `sgnl://linkdevice?...` URI. `signal-cli-run` derives `-Dhttps.proxyHost/Port` from `HTTPS_PROXY` when `JAVA_TOOL_OPTIONS` doesn't carry them.
- **signal-cli ≥ 0.14 needs Java 25.** Hermes's docs still say 17+, which is out of date. Releases older than about 2 months can stop working against Signal's servers. `hermes-signal update-cli <ver> <sha256>` puts a newer signal-cli on the volume without a rebuild (amd64). Otherwise bump `SIGNAL_CLI_*` in `base/Dockerfile`.
- **arm64:** upstream bundles only the x86_64 Linux libsignal. The Dockerfile adds the matching aarch64 build from `exquo/signal-libs-build` (checksum-pinned). **That path builds in theory but I haven't run it on arm64.**
- **Message contents never reach the logs.** The daemon runs with `--no-receive-stdout`, and the account store lives in `~/.hermes/signal-cli` with mode 0700.

## Isolation: Hermes and signal-cli in separate containers

`--kit-arg hermes-signal.isolation=containers` runs the agent, Signal and the browser in three hardened containers inside the sandbox instead of side by side in one filesystem. It's the setup to use when the agent can be prompt-injected (any agent with a terminal and a messaging channel can) and the Signal identity keys must not be within its reach.

```
┌ sandbox (microVM, Docker engine) ─────────────────────────────────────────────────────┐
│  admin plane: the kit's hooks, `sbx exec` shell, `hermes` launcher. Owns docker.sock   │
│                                                                                        │
│  ┌ hs-hermes ────────────┐ http://signal:8080 ┌ hs-signal ─────────┐                   │
│  │ Hermes gateway, TUI,  │ ─────────────────▶ │ signal-cli daemon  │                   │
│  │ cron, auto-update     │                    │ uid 1001; owns the │                   │
│  │ ~/.hermes + workspace │                    │ identity keys (own │                   │
│  └───────────┬───────────┘                    │ volume, mode 0700) │                   │
│              │ DevTools (CDP) :9222           └────────────────────┘                   │
│  ┌ hs-browser ▼──────────┐                                                             │
│  │ Chromium, its OWN     │   all three: read-only rootfs · no capabilities ·           │
│  │ sandbox on, throwaway │   no-new-privileges · pids/memory limits · non-root         │
│  │ profile, none of      │   egress: ONLY the sandbox proxy (host firewall rules), so  │
│  │ Hermes's files        │   the sandbox network policy and credential injection apply │
│  └───────────────────────┘                                                             │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

**What it protects.** The keys can't be read, copied or kept by the agent: its container has no docker socket, no root, no capabilities, can't mount the signal volume, and can't reach anything but the proxy and `signal:8080`. Direct internet from either container is dropped by firewall rules on the sandbox (verified: `hermes-containers check`).

**The browser.** Chromium is the part that renders hostile web pages, so it gets its own container: a browser exploit lands in a box with none of Hermes's files, and Chromium's own sandbox stays on (a seccomp profile based on Docker's default allows exactly the namespaces it needs, for that container only). Its profile lives in tmpfs and is thrown away on restart. Hermes drives it over DevTools (`BROWSER_CDP_URL`). **This does not hide cookies from Hermes**: Hermes's `browser_cdp` tool sends raw DevTools commands, cookies included, wherever the browser runs. The control for that is what the browser is logged into; leave `browser.user_data_dir` and `use_real_profile` unset and don't sign in to anything sensitive in the agent's browser.

**What it doesn't.** A compromised agent can still use the signal-cli API (send, and receive new messages) while the sandbox runs, because the API has no authentication. The allowlist (`SIGNAL_ALLOWED_USERS`) lives in Hermes's own config, so the agent can edit it. And the container boundary is only as strong as the kernel and runc. Use a dedicated number regardless.

**The rule that makes it hold.** The admin plane (hooks, the launcher, `hermes-signal`, `hermes-containers`) has the docker socket, so it must never execute anything the agent can write: `~/.hermes`, the workspace. Everything that has to run Hermes code (skills sync, the credential reconcile, docker/inference's adapter) runs through `docker exec` in the hermes container, and the admin plane never even `source`s the credential env file. If you build on this pattern, keep that rule.

**Operating it** (from the sandbox admin shell, `sbx exec -it <name> bash`):

```bash
hermes-signal link +15551234567   # QR; signal-cli runs in its container
hermes-signal doctor              # includes `hermes-containers check`: the lockdown, proven from inside
hermes-containers status | logs signal|hermes|browser | shell signal|hermes|browser | restart
hermes-signal upgrade             # pull the newest published image and recreate (state lives in volumes)
```

`hermes` in the sandbox shell attaches your terminal to the hermes container (`docker exec -it`), so `sbx run` works as before, including `hermes acp`.

**Costs and limits.**
- The image is pulled into the sandbox's own Docker engine (the first start takes a minute or two) and is about 6 GB there, the engine's store is about 10 GB, so there's room for one image at a time (`upgrade` removes the old one first).
- The agent has no `sudo`/`apt` in its container; add tools in the image or the volume.
- The hermes container also has `--no-sandbox` set for any Chromium it launches itself (a fallback if a Hermes tool ignores the remote browser); the browser container is the one to rely on.
- Three containers on a 4 GB sandbox is snug; the browser is capped at 1.5 GB.
- The containers are pulled by digest from Docker Hub (`registry-1.docker.io`, `auth.docker.io`, `production.cloudflare.docker.com`, `*.r2.cloudflarestorage.com` are in the kit's network policy), and anonymous pulls are rate-limited.
- Relies on the sandbox's Docker engine, which comes from the base image's `start-docker` label. The kit spec calls that transitional; the long-term way is `dockerd@1`, which cloud lists as unverified.

## Automatic updates

Two layers, because Hermes lives on the volume and everything else lives in the image:

| What | How | Cadence |
|---|---|---|
| **Hermes in a running sandbox** | supervisord runs `hermes-autoupdate`, which calls `hermes update --yes`. The gateway hands back with exit 75 and comes up on the new code. Opt out with `--kit-arg hermes-signal.autoUpdate=false`. | every 12 h (first attempt 12 h after creation; retries every hour after a failure) |
| **Published images on Docker Hub** | `.github/workflows/publish.yml` finds the latest Hermes release, rebuilds the base (with that release baked in as a seed) on the current `sbx/shell` digest, smoke-tests amd64 and arm64 (`scripts/smoke.sh`), then pushes the base and the kit. It skips when nothing changed. | every 12 h (05:23 and 17:23 UTC), on pushes to `main`, and on demand |

The smoke test boots a sandbox-style first create from the freshly built image and checks that `gateway run --external-supervisor`, `update --yes` and `chat --oneshot` still exist. **A Hermes release that breaks the kit stops the publish** instead of reaching Hub. Published tags are `latest`, a `YYYYMMDD` date, the kit version, and `fp-<hash>` (the change-detection key). The base image carries the current stable Hermes as a seed that new sandboxes copy into their volume, so a new sandbox starts on the release CI just tested.

To turn the publisher on, add `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN` (read/write) as Actions secrets, and `DOCKERHUB_NAMESPACE` as a variable if the namespace isn't the username. Without them the workflow says so and does nothing. After the first push, make both Hub repos public (the web console needs that). GitHub pauses scheduled workflows after 60 days without repo activity.

The Docker Hub overview pages are `hub/*.md`; `hub-readme.yml` pushes them whenever they change (`scripts/hub-describe.py` does it by hand).

See [AUDIT.md](AUDIT.md) for how this kit lines up with the current Docker Sandboxes spec.

### What the sandbox holds

Model API keys stay on the host (the proxy injects them). **The Signal linked-device credentials do not**: identity keys and session state live in `~/.hermes/signal-cli` inside the sandbox, mode 0700 but readable by the agent, which has a terminal. A prompt-injected agent could read that store, stream the daemon, or send messages as the linked account. Egress is limited by the network policy, but Signal, GitHub, PyPI and npm are allowed. So: use a dedicated number, keep `hermes-signal allow` tight, and know that Settings → Linked devices on the phone revokes the sandbox immediately. To take the keys out of the agent's reach entirely, use [container isolation](#isolation-hermes-and-signal-cli-in-separate-containers).

## Build, publish, run

The workflow above does this for you. By hand:

```bash
# 1. Base image (multi-arch, public)
docker login
docker buildx build base/ --platform linux/amd64,linux/arm64 \
  -t docker.io/<you>/hermes-signal-base:1.0.0 --push

# 2. Kit (tiny; validated by the docker/sandbox-kit:3 frontend)
docker buildx build kit/ -f kit/hermes-signal.yaml \
  --build-arg base=docker.io/<you>/hermes-signal-base:1.0.0 \
  --platform linux/amd64,linux/arm64 \
  -t docker.io/<you>/hermes-signal:1.0.0 --push
#   Set args.base.default in kit/hermes-signal.yaml to your base ref too, so
#   `sbx run ./kit` (local build from source) works without extra flags.

# 3. Run: bind whichever provider you use, then launch
sbx --cloud secret set anthropic
sbx --cloud run <you>/hermes-signal:1.0.0 \
  --kit-arg hermes-signal.skillsRepo=https://github.com/mcavage/skills
#   local: sbx run ./kit  (builds from source) or the published ref
#   web console: New → add a public kit → <you>/hermes-signal:1.0.0
```

### Run it 24/7 on sbx+

```bash
sbx run --type included --ttl none --name hermes-24x7 --cloud mcavage/hermes-signal
```

`--type included` is the cloud sandbox that comes with an sbx+ plan, and `--ttl none` removes the deadline (the account has to allow it). Then `sbx --cloud exec -it hermes-24x7 bash` to link Signal. The warning `kit storage at /home/agent/.hermes is not provisioned for cloud sandboxes` is expected. Cloud sandboxes do have [persistent volumes](https://docs.docker.com/sandboxes-cli/cloud/usage/#use-persistent-volumes), but they're a separate, experimental feature that the kit's `volume@1` request isn't mapped to: you create one yourself, the default size is about 100 MiB, there's one per sandbox, and data is snapshotted when the sandbox exits, not continuously. So `~/.hermes` (several GB with Hermes in it) lives on the sandbox's own disk: it survives stop/resume but not deleting the sandbox. To keep the Signal link across a delete, mount a volume over just the account store (untested):

```bash
sbx --cloud volume create hermes-signal-account
sbx run --type included --ttl none --name hermes-24x7 --cloud \
  --volume hermes-signal-account:/home/agent/.hermes/signal-cli mcavage/hermes-signal
sbx --cloud exec hermes-24x7 sudo chown -R agent:agent /home/agent/.hermes/signal-cli   # new volumes are root-owned
```

### Docker AI Models

`--kit docker/inference` works as a mixin: it points Hermes at Docker-hosted models (`provider: custom:docker-managed`) and the kit leaves that choice alone. This needs `/opt/hermes-agent/app/.venv/bin/python` (`base/etc/hermes-python`), the path the mixin's Hermes adapter looks for, and `provides: hermes-agent` so tools that match on the agent name (the web console) offer it.

**Choose at least Small (2 vCPU / 4 GB).** At 2 GB, Hermes's optional web-UI build gets OOM-killed. That's non-fatal, and the kit reports it. The first create runs the Hermes installer, which takes a few minutes.

### First-time Signal setup (inside the sandbox)
```bash
hermes model                          # if you want something other than the auto-picked provider
hermes-signal link +15551234567       # scan the QR: phone → Settings → Linked devices
hermes-signal allow +15551234567,+15557654321   # who may talk to the bot
hermes-signal doctor                  # end-to-end checks
```
You have two options for the bot's number:
- **Use a dedicated number (recommended).** The sandbox then only ever sees that number's messages.
- **Link your own account as a secondary device.** You then talk to the bot via *Note to Self*. Convenient, but the sandbox becomes a full second device on your account: it receives your incoming messages from every conversation (the local signal-cli daemon streams them on `127.0.0.1:8080`) and can send as you. See "What the sandbox holds" below.

If no allowlist is set, unknown senders get a pairing code (`hermes pairing approve signal CODE`).

### Day 2
| Task | Command |
|---|---|
| Update Hermes | automatic every 12 h · or `hermes update` (gateway restarts itself) · `hermes update --check` |
| Follow main | `hermes update --set-channel main` |
| Service status / logs | `hermes-signal status` · `hermes-signal logs gateway\|signal\|bootstrap` |
| Restart | `hermes gateway restart` · `hermes-signal restart signal` |
| Refresh signal-cli | `hermes-signal update-cli 0.14.12 <sha256>` (or bump the base image) |
| Change kit behaviour | edit the descriptor → rebuild kit → **new** sandbox (restarts don't re-read kits). On local sandboxes the `~/.hermes` volume is re-attached under the same sandbox name. |

## Skills: should you use mcavage/skills with Hermes?

**Yes. They're compatible as-is, and the kit wires them up** with `--kit-arg hermes-signal.skillsRepo=https://github.com/mcavage/skills`. I tested it: all 27 skills load as `external`/`local` in `hermes skills list`.

How Hermes works with skills now:
- **Format:** the agentskills.io `SKILL.md` standard, which your repo already follows. Frontmatter is `name` and `description`, and the name must match the folder.
- **Sources:** Hermes reads `~/.hermes/skills/`, any `skills.external_dirs`, project dirs (`.hermes/skills`, `.agents/skills`, which need `hermes skills trust`), and hub installs (`hermes skills install owner/repo/path`, `hermes skills tap add`).
- **Self-improving:** Hermes writes and patches its own skills (`skill_manage`). A "curator" consolidates agent-created skills about once a week.

Recommended pattern, which is what the kit does:
1. **Mount your repo with `skills.external_dirs`; don't hub-install copies.** Your repo stays the source of truth. `hermes-skills-sync` clones it to `~/.hermes/external-skills/mcavage-skills` and fast-forwards it on each start, **but only if the checkout is clean.**
2. **Keep Hermes's learned skills separate.** They live in `~/.hermes/skills/`, and the curator only manages those, never your external ones.
3. **Watch for in-place edits.** External dirs are not write-protected, so the agent *can* patch your skills. The sync then stops pulling and tells you. Review with `git -C ~/.hermes/external-skills/mcavage-skills diff`, then upstream what's good, which pairs naturally with your `skill-improve` skill. If you'd rather approve every write, set `hermes config set skills.write_approval true`.

Caveats specific to your repo:
- **`plan` and `debug` collide with Hermes built-in slash commands.** Invoke them as `/skill plan` and `/skill debug`, or rename them.
- **`analyze`, `architecture-audit`, `debug`, `gtm-launch` and `deliver` call `marsh fanout | marsh collect`.** marsh isn't in the repo or this kit. Either install marsh in the base image, or add a Hermes note telling the agent to use its `delegate_task` tool for fan-out.
- **`weekly-wrap` expects calendar/chat/CRM connectors.** In a sandbox those come from the MCP gateway; Docker's kit registers it in `config.yaml`, and this kit doesn't yet.
- **`qa`/`design-review` need browser tools.** Keep `browser=true`.
- **`ship` and `skill-improve` need GitHub credentials.** Add a `github` credential to the descriptor if you want them to push.

## Verified vs. not verified
**Verified in this sandbox.** I ran the base image as a simulated sandbox: a fresh volume at `~/.hermes`, the proxy CA, and the kit's hooks run in order.
- The base image builds, and the kit builds and validates with `docker/sandbox-kit:3` (3.0.0-m.14).
- `hermes-bootstrap` installs Hermes v1.0.7 into the volume. The web UI got OOM-killed at 2 GB, and the bootstrap correctly treats that as a warning.
- `hermes-skills-sync` cloned mcavage/skills and registered it, and all 27 skills load.
- `hermes-services start` resolves credentials: it unset the unbound OpenAI and OpenRouter placeholders and pinned Anthropic. It then starts supervisord. Running it a second time is a no-op, and a model chosen with `hermes model` is left alone.
- **The update/restart path:** Hermes's own `hermes gateway restart` reported "Restarting externally-supervised gateway", exited 75, and supervisord relaunched it on a new PID. `hermes update` uses the same hand-back.
- signal-cli parks cleanly when no account is set or linked. `allow` and `doctor` work.
- `signal-cli link`, run through the kit wrapper with JVM proxy settings derived from `HTTPS_PROXY`, reaches Signal and prints the device-link URI.
- `hermes update --check` reaches GitHub and the release index with the proxy CA.

Bugs this testing caught and fixed:
- The build left `/tmp` at 0755, which broke libsignal's JNI unpacking and the installer's `mktemp`.
- `agent-context@2` rejects `contentFile`.
- The bootstrap would have failed sandbox creation on the optional web-UI build.
- A 120 s stop timeout could have killed draining cron jobs.

**Not run end to end:**
- a real `sbx run` of this kit (`sbx` isn't available inside this sandbox);
- an actual Signal link (it needs your phone);
- a full `hermes update` across versions (already on the latest release);
- the arm64 build.

## Things to decide
- **Pin `BASE_IMAGE`** in `base/Dockerfile` to an `sbx/shell@sha256:...` digest after you test it.
- **dhi.io login:** a placeholder `docker login dhi.io` from inside the sandbox was rejected, so the PAT doesn't seem to be exposed to this sandbox. The docs say `sbx secret set --registry dhi.io --all-sandboxes` (or `--sandbox`) lets the proxy authenticate registry logins from sandboxes, and existing sandboxes don't pick up new all-sandboxes secrets. You only need this if you switch to `dhi.io/sbx-templates:shell`.
