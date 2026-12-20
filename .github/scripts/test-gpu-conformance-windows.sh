#!/bin/sh
# Exact WGPU dispatch/readback through the retained Windows DX12 backend.
set -eu

root=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
cd "$root"
export WGPU_BACKEND=dx12
export NUPP_REQUIRE_GPU=1
export NUPP_EXPECT_GPU_BACKEND=dx12
if [ "${NUPP_NATIVE_TARGET:-}" = aarch64-pc-windows-gnullvm ]; then
    export NUPP_CC=clang
fi

# The installed native compiler checks its provider.
python3 .github/scripts/test-wgpu-conformance.py
