# The kit layer itself stays tiny (web console limit: 64 MiB of kit layers).
# Everything heavy lives in the base image built from ../base.
ARG BASE_IMAGE=docker.io/mcavage/hermes-signal-base:latest
ARG RUNTIME_IMAGE=docker.io/mcavage/hermes-signal-base:runtime
FROM ${BASE_IMAGE}
ARG RUNTIME_IMAGE
# isolation=containers starts the signal-cli and Hermes containers from the
# runtime build of the base (same image minus the Hermes seed, about half the
# size). CI passes digest-pinned refs for both, so they always match the kit.
USER root
RUN mkdir -p /etc/hermes-signal && printf "%s\n" "${RUNTIME_IMAGE}" > /etc/hermes-signal/image
USER agent
WORKDIR /home/agent/workspace
ENTRYPOINT ["/opt/hermes-signal/bin/hermes"]
CMD []
