#!/usr/bin/env bash
# Identify the source inputs, recipe, and machine for a self-hosting proof.
set -euo pipefail

revision=${1:-HEAD}
[[ -n "${ImageVersion:-}" ]] || exit 0

digest=$(
    {
        git ls-tree "$revision" -- .gitattributes .github/actions/prepare .github/actions/c-assembler \
            .github/scripts/fixpoint-key.sh .github/scripts/restore-trunk-artifact.sh \
            .github/scripts/restore-queue-artifact.sh bin evals/lib native notices vm nupp.lua runtime scripts \
            src templates tests/run.lua tests/cache.lua tests/deal.lua tests/groups.lua tests/core tests/fixtures/nativeheap \
            tests/tools/test/runner || exit 1
        git show "$revision:.github/workflows/compiler.yml" | awk '
            /^env:$/ { section = "environment" }
            /^  (build-linux|fixpoint):$/ { section = "job" }
            section == "environment" && /^[^ #]/ && !/^env:$/ { section = "" }
            section == "job" && /^  [[:alnum:]_-]+:$/ && !/^  (build-linux|fixpoint):$/ { section = "" }
            section != "" { print }
        ' || exit 1
        printf '%s\n' "$ImageOS" "$ImageVersion" "$RUNNER_ARCH" "$NUPP_VM_AUTO_LINK"
    } | sha256sum | cut -d' ' -f1
)
printf 'nupp-fixpoint-v1-%s\n' "$digest"
