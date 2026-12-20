![Hermes Agent](https://raw.githubusercontent.com/NousResearch/hermes-agent/main/assets/banner.png)

# hermes-signal base image

[![Docker Sandboxes](https://img.shields.io/badge/Docker_Sandboxes-base_image-2496ED?style=for-the-badge&logo=docker&logoColor=white)](https://docs.docker.com/ai/sandboxes/customize/)
[![Docker Hardened Images](https://img.shields.io/badge/Docker_Hardened_Images-free_%26_open_source-2496ED?style=for-the-badge&logo=docker&logoColor=white)](https://www.docker.com/products/hardened-images/)
[![Signal](https://img.shields.io/badge/Signal-signal--cli_0.14-3A76F0?style=for-the-badge&logo=signal&logoColor=white)](https://github.com/AsamK/signal-cli)
[![Hermes Agent](https://img.shields.io/badge/Hermes_Agent-seeded-FFD700?style=for-the-badge)](https://hermes-agent.nousresearch.com/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green?style=for-the-badge)](https://github.com/mcavage/hermes-signal/blob/main/LICENSE)

![amd64 | arm64](https://img.shields.io/badge/platforms-linux%2Famd64_%7C_linux%2Farm64-555)
![Docker Pulls](https://img.shields.io/docker/pulls/mcavage/hermes-signal-base)

> **This is the image layer under the [`mcavage/hermes-signal`](https://hub.docker.com/r/mcavage/hermes-signal) sandbox kit. You probably want that one.**
> Docker Sandboxes' web console limits a kit's own layers to 64 MiB and requires a public base image, so the heavy parts live here and the kit is just the descriptor.

## What's inside

- **`docker.io/sbx/shell`**, Docker's sandbox template built on [Docker Hardened Images](https://www.docker.com/products/hardened-images/) (Debian 13; DHI is free and open source under Apache 2.0), pinned by digest at build time: `agent` user, bash, git, uv, CA store
- **Java 25** and **[signal-cli](https://github.com/AsamK/signal-cli) 0.14.x**, checksum-pinned, with the libsignal natives trimmed to the target architecture (aarch64 added from [exquo/signal-libs-build](https://github.com/exquo/signal-libs-build))
- **supervisord** and the kit's scripts in `/opt/hermes-signal/bin`: gateway and signal-cli programs, credential reconciliation, `hermes-signal` (link / allow / doctor / logs), and the 12-hourly `hermes-autoupdate`
- **A Hermes seed** at `/opt/hermes-seed`: the current stable [Hermes Agent](https://hermes-agent.nousresearch.com/) release, installed with its browser. It is copied into the sandbox's `~/.hermes` volume on first create, so Hermes owns its checkout and updates itself with `hermes update`

## Tags

| Tag | |
|---|---|
| `latest` | Newest build |
| `YYYYMMDD` | Build date |
| `fp-<hash>` | Content fingerprint: Hermes release + `sbx/shell` digest + repo files |
| `runtime`, `runtime-YYYYMMDD` | The same image without the Hermes seed: what the three containers run from (about half the size) |
| `ci-<hash>-amd64`, `ci-<hash>-arm64` | Per-architecture images behind the multi-arch tags |

Images carry labels with the source commit and the Hermes release they were tested against (`io.github.mcavage.hermes-signal.tested-hermes`). Rebuilt every 12 hours by [GitHub Actions](https://github.com/mcavage/hermes-signal/actions/workflows/publish.yml), and only published after a smoke test on both architectures.

## Using it directly

```bash
docker run --rm -it --entrypoint bash mcavage/hermes-signal-base:latest
```

Outside a sandbox there's no proxy, volume or kit startup hooks, so use the kit for anything real.

**[Source on GitHub →](https://github.com/mcavage/hermes-signal)**

*An independent project. Not affiliated with or endorsed by Nous Research, Signal Messenger or Docker. Hermes Agent banner © Nous Research (MIT).*
