#!/bin/sh
# Fetches the pinned FluidAudio release (Apache-2.0) into vendor/. A SwiftPM URL dependency would clone the whole
# history (several hundred MB); a shallow clone of the tag is 28 MB.
set -e
cd "$(dirname "$0")"
TAG=v0.18.8
COMMIT=7e73ea3099706a21cf06e478c4440d1e9cdd0830
if [ -d vendor/FluidAudio ] && [ "$(git -C vendor/FluidAudio rev-parse HEAD 2>/dev/null)" = "$COMMIT" ]; then
    exit 0
fi
rm -rf vendor/FluidAudio
mkdir -p vendor
git clone --quiet --depth 1 --branch "$TAG" https://github.com/FluidInference/FluidAudio.git vendor/FluidAudio
if [ "$(git -C vendor/FluidAudio rev-parse HEAD)" != "$COMMIT" ]; then
    echo "FluidAudio $TAG is not the expected commit $COMMIT" >&2
    rm -rf vendor/FluidAudio
    exit 1
fi
