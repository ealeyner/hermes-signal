#!/bin/bash
# Smoke-test a built base image: signal-cli + libsignal load and reach Signal,
# the latest Hermes release installs with the kit's flags, the flags the kit
# relies on still exist, and supervisord brings up the kit's programs.
#
#   scripts/smoke.sh <base-image> [expected-hermes-release]
#
# Used by CI (.github/workflows/publish.yml) and runnable locally, e.g.
#   docker build base/ -t hermes-signal-base:local && scripts/smoke.sh hermes-signal-base:local
set -euo pipefail

image="${1:?usage: smoke.sh <base-image> [expected-hermes-release]}"
here="$(cd "$(dirname "$0")" && pwd)"

exec docker run --rm \
  -e EXPECT_HERMES="${2:-}" \
  -v "$here/smoke-in-container.sh:/smoke.sh:ro" \
  --entrypoint bash "$image" /smoke.sh
