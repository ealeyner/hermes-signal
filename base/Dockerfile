# syntax=docker/dockerfile:1
#
# The workload image: what the sandbox itself runs. Docker's `sbx/shell` sandbox
# template (built on Docker Hardened Images, Debian 13) + the kit's admin-plane
# scripts + a Hermes seed. The agent never runs here: Hermes, signal-cli and
# Chromium run in their own containers (Dockerfile.hermes / .signal / .browser),
# which this image's admin plane starts and supervises.
#
# The seed is the current stable Hermes, installed exactly as a sandbox would and
# parked at /opt/hermes-seed. The ~/.hermes volume mounts over /home/agent/.hermes,
# so the image can't ship Hermes there; hermes-bootstrap copies the seed into the
# (agent-owned) volume on first create, so a new sandbox is ready in seconds and
# `hermes update` still owns the checkout.
#
# Pin the digest you tested (`docker buildx imagetools inspect sbx/shell:latest`).
ARG BASE_IMAGE=docker.io/sbx/shell:latest
FROM ${BASE_IMAGE}
USER root

# qrencode renders the Signal device-link QR in the terminal.
RUN apt-get update \
 && apt-get install -y --no-install-recommends -o DPkg::Lock::Timeout=120 qrencode ca-certificates \
 && rm -rf /var/lib/apt/lists/*

COPY --chmod=0755 bin/hermes bin/hermes-autoupdate bin/hermes-bootstrap bin/hermes-containers bin/hermes-services \
     bin/hermes-signal bin/hermes-signal-lib /opt/hermes-signal/bin/
COPY etc/profile.sh etc/seccomp-chromium.json /etc/hermes-signal/
# Where docker/inference's Hermes adapter looks for Hermes's Python (see the file).
COPY --chmod=0755 etc/hermes-python /opt/hermes-agent/app/.venv/bin/python

# Every bash (interactive, login, and the non-interactive one sbx launches the
# agent through via BASH_ENV) picks up the kit environment.
RUN set -eux; \
    touch /etc/sandbox-persistent.sh; \
    grep -qF /etc/hermes-signal/profile.sh /etc/sandbox-persistent.sh \
      || printf '. /etc/hermes-signal/profile.sh\n' >> /etc/sandbox-persistent.sh; \
    printf '. /etc/hermes-signal/profile.sh\n' > /etc/profile.d/hermes-signal.sh; \
    mkdir -p /home/agent/.hermes /home/agent/workspace; \
    chown -R agent:agent /home/agent

# Python from uv (Hermes's runtime) doesn't read the system store the way curl
# does: point everything at the bundle the sandbox adds its proxy CA to, or
# `hermes update` fails with CERTIFICATE_VERIFY_FAILED.
ENV HERMES_HOME=/home/agent/.hermes \
    PATH=/opt/hermes-signal/bin:/home/agent/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    SIGNAL_HTTP_URL=http://signal:8080 \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    REQUESTS_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt \
    CURL_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt \
    NODE_EXTRA_CA_CERTS=/etc/ssl/certs/ca-certificates.crt \
    BASH_ENV=/etc/sandbox-persistent.sh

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
WORKDIR /home/agent/workspace
ENTRYPOINT ["/opt/hermes-signal/bin/hermes"]
CMD []
