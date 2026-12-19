# The kit layer itself stays tiny (web console limit: 64 MiB of kit layers).
# Everything heavy lives in the base image built from ../base.
ARG BASE_IMAGE=docker.io/mcavage/hermes-signal-base:latest
FROM ${BASE_IMAGE}
USER agent
WORKDIR /home/agent/workspace
ENTRYPOINT ["/opt/hermes-signal/bin/hermes"]
CMD []
