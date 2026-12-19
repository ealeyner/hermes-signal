# syntax=docker/dockerfile:1
#
# hermes-signal base image
# ------------------------
# The heavy, slow-moving layer: DHI Debian 13 sandbox template + Java 25 +
# signal-cli + supervisord + this kit's scripts + a Hermes seed. Hermes does
# not run from the image: the seed (/opt/hermes-seed, see below) is copied into
# the persistent ~/.hermes volume at sandbox creation, owned by the agent user,
# so `hermes update` works the way upstream intends (git checkout + PM
# environments).
#
# Why a separate base image: the web console limits a kit's own layers to
# 64 MiB compressed. Java + signal-cli alone are ~300 MB. Large dependencies go
# in the (public) base image; the kit on top is just the descriptor.
#
# Base choice: docker.io/sbx/shell is Docker's public, DHI-built
# (Debian 13 / "Docker Hardened Images") shell sandbox. If you have DHI
# registry access you can swap to dhi.io/sbx-templates:shell — but the web
# console requires a *public* base image, which dhi.io images are not.
# Pin the digest you tested (`docker buildx imagetools inspect sbx/shell:latest`).
ARG BASE_IMAGE=docker.io/sbx/shell:latest
FROM ${BASE_IMAGE} AS runtime

ARG TARGETARCH
ARG SIGNAL_CLI_VERSION=0.14.11
ARG SIGNAL_CLI_SHA256=8653c5eb2b6ca7ba7561a198142b5534b7aa082460e4080afa2968948d969c77
# libsignal JNI for linux/arm64. Upstream signal-cli bundles only x86_64 Linux
# natives; exquo/signal-libs-build publishes matching aarch64 builds. Must match
# the libsignal-client jar version inside the signal-cli release.
ARG LIBSIGNAL_VERSION=0.108.8
ARG LIBSIGNAL_ARM64_SHA256=946104a274615f457a7d8e4455229b968213b513ead237204117dc31169ad312

USER root

# Java 25 is required by signal-cli >= 0.14.0 (Hermes's docs still say 17+;
# that's stale). libatomic1 is needed by the Node runtime Hermes's package
# manager downloads. qrencode renders the device-link QR in the terminal. The
# lib*/fonts packages are the shared libraries Hermes's Chromium needs: its
# installer fetches the browser but, running as a normal user, can't apt-install
# them, and without them every browser tool fails to start.
RUN apt-get update \
 && apt-get install -y --no-install-recommends -o DPkg::Lock::Timeout=120 \
      openjdk-25-jre-headless supervisor qrencode libatomic1 ca-certificates \
      libnss3 libnspr4 libatk1.0-0t64 libatk-bridge2.0-0t64 libatspi2.0-0t64 libcups2t64 \
      libdrm2 libxkbcommon0 libxcomposite1 libxdamage1 libxfixes3 libxrandr2 libgbm1 \
      libasound2t64 libpango-1.0-0 libcairo2 libglib2.0-0t64 libx11-6 libxext6 libxcb1 \
      libdbus-1-3 libfontconfig1 fonts-liberation \
 && rm -rf /var/lib/apt/lists/*

# signal-cli (JVM build), checksum-pinned. Trim natives for other platforms
# (~280 MB of macOS/Windows/other-arch libraries) and, on arm64, add the
# aarch64 JNI library under the resource name libsignal's loader looks for.
RUN set -eux; \
    cd /tmp; \
    curl -fsSL -o signal-cli.tgz \
      "https://github.com/AsamK/signal-cli/releases/download/v${SIGNAL_CLI_VERSION}/signal-cli-${SIGNAL_CLI_VERSION}.tar.gz"; \
    echo "${SIGNAL_CLI_SHA256}  signal-cli.tgz" | sha256sum -c -; \
    tar xzf signal-cli.tgz; \
    mv "signal-cli-${SIGNAL_CLI_VERSION}" /opt/signal-cli; \
    rm signal-cli.tgz; \
    jar="$(ls /opt/signal-cli/lib/libsignal-client-*.jar)"; \
    case "$jar" in *"-${LIBSIGNAL_VERSION}.jar") ;; *) echo "libsignal version mismatch: $jar vs ${LIBSIGNAL_VERSION}" >&2; exit 1;; esac; \
    if [ "$TARGETARCH" = "arm64" ]; then \
      curl -fsSL -o libsignal-arm64.tgz \
        "https://github.com/exquo/signal-libs-build/releases/download/libsignal_v${LIBSIGNAL_VERSION}/libsignal_jni.so-v${LIBSIGNAL_VERSION}-aarch64-unknown-linux-gnu.tar.gz"; \
      echo "${LIBSIGNAL_ARM64_SHA256}  libsignal-arm64.tgz" | sha256sum -c -; \
      tar xzf libsignal-arm64.tgz; \
      mv libsignal_jni.so libsignal_jni_aarch64.so; \
      keep=libsignal_jni_aarch64.so; \
    else \
      keep=libsignal_jni_amd64.so; \
    fi; \
    python3 -I - "$jar" "$keep" <<'PY'
import os, shutil, sys, zipfile
jar, keep = sys.argv[1], sys.argv[2]
tmp = jar + ".tmp"
with zipfile.ZipFile(jar) as src, zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as dst:
    for item in src.infolist():
        name = item.filename
        if name.endswith((".so", ".dylib", ".dll")) and name != keep:
            continue
        dst.writestr(item, src.read(name))
    if keep not in src.namelist():
        dst.write(keep, keep)   # arm64: add the downloaded library
os.replace(tmp, jar)
PY
RUN /opt/signal-cli/bin/signal-cli --version \
 # The steps above leave /tmp root-owned 0755 (and hsperfdata/libsignal
 # scratch in it). libsignal unpacks its JNI library into java.io.tmpdir and
 # the Hermes installer uses mktemp, so /tmp must be world-writable+sticky.
 && rm -rf /tmp/* /tmp/.[!.]* \
 && chmod 1777 /tmp

# Kit scripts and supervisord config.
COPY --chmod=0755 bin/ /opt/hermes-signal/bin/
COPY etc/supervisord.conf etc/supervisord-hermes.conf etc/seccomp-chromium.json /etc/hermes-signal/
COPY etc/profile.sh /etc/hermes-signal/profile.sh
# Where docker/inference's Hermes adapter looks for Hermes's Python (see the file).
COPY --chmod=0755 etc/hermes-python /opt/hermes-agent/app/.venv/bin/python

# Every bash (interactive, login, and the non-interactive one sbx launches the
# agent through via BASH_ENV) picks up the kit environment, including the
# credential fix-ups written at startup.
RUN set -eux; \
    touch /etc/sandbox-persistent.sh; \
    grep -qF /etc/hermes-signal/profile.sh /etc/sandbox-persistent.sh \
      || printf '. /etc/hermes-signal/profile.sh\n' >> /etc/sandbox-persistent.sh; \
    printf '. /etc/hermes-signal/profile.sh\n' > /etc/profile.d/hermes-signal.sh; \
    mkdir -p /home/agent/.hermes /home/agent/workspace /home/agent/.cache /home/agent/.config; \
    chown -R agent:agent /home/agent

# Python from uv (Hermes's runtime) and Java don't read the system store the
# same way curl does. Point everything at the bundle the sandbox adds its
# proxy CA to, or `hermes update` fails with CERTIFICATE_VERIFY_FAILED.
ENV HERMES_HOME=/home/agent/.hermes \
    PATH=/opt/hermes-signal/bin:/home/agent/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    SIGNAL_HTTP_URL=http://127.0.0.1:8080 \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    REQUESTS_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt \
    CURL_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt \
    NODE_EXTRA_CA_CERTS=/etc/ssl/certs/ca-certificates.crt \
    BASH_ENV=/etc/sandbox-persistent.sh

USER agent
WORKDIR /home/agent/workspace
ENTRYPOINT ["/opt/hermes-signal/bin/hermes"]
CMD []

# --target runtime: everything except the seed. This is what the two containers
# of isolation=containers run from (the sandbox's Docker engine pulls it, and the
# seed is already in the agent's volume by then), about half the size.
# Default target (below): runtime + the Hermes seed, which is the kit's workload.
FROM runtime AS seeded
USER root
# Hermes seed: the current stable release, installed exactly as a sandbox
# would, then parked at /opt/hermes-seed. The ~/.hermes volume mounts over
# /home/agent/.hermes, so the image can't ship Hermes there; hermes-bootstrap
# copies the seed into the (agent-owned) volume on first create, so a new
# sandbox is ready in seconds and `hermes update` still owns the checkout.
# Same RUN for install and move, or the install would stay in an earlier layer.
# HERMES_RELEASE only busts the build cache when a new release ships (CI passes it).
ARG HERMES_RELEASE=
RUN set -eux; \
    echo "seeding Hermes ${HERMES_RELEASE:-latest}"; \
    runuser -u agent -- env HOME=/home/agent HERMES_KIT_CHANNEL=stable HERMES_KIT_BROWSER=true \
      /opt/hermes-signal/bin/hermes-bootstrap; \
    runuser -u agent -- /home/agent/.hermes/hermes-agent/.hermes/bin/hermes --version; \
    rm -rf /home/agent/.hermes/logs /home/agent/.hermes/.kit-bootstrap.lock /tmp/* /tmp/.[!.]*; \
    mv /home/agent/.hermes /opt/hermes-seed; \
    install -d -o agent -g agent -m 0700 /home/agent/.hermes; \
    chmod 1777 /tmp

USER agent
