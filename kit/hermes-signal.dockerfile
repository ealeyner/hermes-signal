# The kit layer itself stays tiny (web console limit: 64 MiB of kit layers).
# The workload image (ARG BASE_IMAGE) is a thin layer (<5 MB) on sbx/shell
# carrying the admin-plane scripts; the three containers (hermes, signal-cli,
# browser) run from their own DHI-based images, passed as digest-pinned refs.
ARG BASE_IMAGE=docker.io/mcavage/hermes-signal-base:latest
ARG HERMES_IMAGE=docker.io/mcavage/hermes-signal-runtime:hermes
ARG SIGNAL_IMAGE=docker.io/mcavage/hermes-signal-runtime:signal
ARG BROWSER_IMAGE=docker.io/mcavage/hermes-signal-runtime:browser
ARG LIGHTPANDA_IMAGE=docker.io/mcavage/hermes-signal-runtime:lightpanda
FROM ${BASE_IMAGE}
ARG BASE_IMAGE
ARG HERMES_IMAGE
ARG SIGNAL_IMAGE
ARG BROWSER_IMAGE
ARG LIGHTPANDA_IMAGE
USER root
RUN mkdir -p /etc/hermes-signal \
 && printf 'WORKLOAD_IMAGE=%s\nHERMES_IMAGE=%s\nSIGNAL_IMAGE=%s\nBROWSER_IMAGE=%s\nLIGHTPANDA_IMAGE=%s\n' \
      "${BASE_IMAGE}" "${HERMES_IMAGE}" "${SIGNAL_IMAGE}" "${BROWSER_IMAGE}" "${LIGHTPANDA_IMAGE}" > /etc/hermes-signal/images
USER agent
WORKDIR /home/agent/workspace
ENTRYPOINT ["/opt/hermes-signal/bin/hermes"]
CMD []
