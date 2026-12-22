# syntax=docker/dockerfile:1
# Mixin layer: drops a root-owned sidecar spec into /etc/hermes-signal/sidecars.d/.
ARG BASE_IMAGE=scratch
FROM ${BASE_IMAGE}
ARG GOG_IMAGE=docker.io/REPLACE_ME/hermes-sidecar-gog:latest
USER root
RUN mkdir -p /etc/hermes-signal/sidecars.d \
 && printf 'IMAGE=%s\nUSER=1002:1002\nMEMORY=256m\nMEMORY_LOW=128m\nPIDS_LIMIT=128\nTMPFS_SIZE=64m\nDATA_MOUNT=/data\nPORT=8080\nHEALTH_PATH=/healthz\nCLI_SHIM=gog\nENV=CLI_DENY_SUBCOMMANDS=auth\nAUTO_UPDATE=true\n' \
      "${GOG_IMAGE}" > /etc/hermes-signal/sidecars.d/gog.conf \
 && chmod 0644 /etc/hermes-signal/sidecars.d/gog.conf
