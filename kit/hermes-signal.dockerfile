# The kit layer itself stays tiny (web console limit: 64 MiB of kit layers).
# Everything heavy lives in the base image built from ../base.
ARG BASE_IMAGE=docker.io/mcavage/hermes-signal-base:latest
FROM ${BASE_IMAGE}
ARG BASE_IMAGE
# isolation=containers starts the signal-cli and Hermes containers from this very
# image; CI passes a digest-pinned BASE_IMAGE, so they always match the kit.
USER root
RUN mkdir -p /etc/hermes-signal && printf "%s\n" "${BASE_IMAGE}" > /etc/hermes-signal/image
USER agent
WORKDIR /home/agent/workspace
ENTRYPOINT ["/opt/hermes-signal/bin/hermes"]
CMD []
