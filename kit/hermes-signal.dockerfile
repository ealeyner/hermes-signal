# The kit layer itself stays tiny (web console limit: 64 MiB of kit layers).
# The workload image (ARG BASE_IMAGE) carries the admin-plane scripts and the Hermes
# seed; the three containers (hermes, signal-cli, browser) run from their own
# images, which CI passes as digest-pinned refs so they always match the kit.
ARG BASE_IMAGE=docker.io/mcavage/hermes-signal-base:latest
ARG HERMES_IMAGE=docker.io/mcavage/hermes-signal-runtime:hermes
ARG SIGNAL_IMAGE=docker.io/mcavage/hermes-signal-runtime:signal
ARG BROWSER_IMAGE=docker.io/mcavage/hermes-signal-runtime:browser
FROM ${BASE_IMAGE}
ARG HERMES_IMAGE
ARG SIGNAL_IMAGE
ARG BROWSER_IMAGE
USER root
RUN mkdir -p /etc/hermes-signal \
 && printf 'HERMES_IMAGE=%s\nSIGNAL_IMAGE=%s\nBROWSER_IMAGE=%s\n' "${HERMES_IMAGE}" "${SIGNAL_IMAGE}" "${BROWSER_IMAGE}" > /etc/hermes-signal/images
USER agent
WORKDIR /home/agent/workspace
ENTRYPOINT ["/opt/hermes-signal/bin/hermes"]
CMD []
