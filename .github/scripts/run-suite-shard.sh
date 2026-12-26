#!/usr/bin/env bash

# Run one shard of a suite selection.
#
#   run-suite-shard.sh SHARD SHARDS BATCH JOBS SELECTION...
#
# A local runner can use "all" for SHARD to run the same shards in order
# with a single discovery pass and a single snapshot of the timings.
#
# SELECTION is what names the suites (`--lane=shared --exclude-group=...`, or
# `--group=native-runtime`). Every shard of one selection lists it and deals the
# suites out the same way, so the shards partition the selection without any of
# them being told what the others took.
#
# The deal is by recorded duration (`TIMINGS`, the runner's suite timings):
# heaviest first, each to the shard with the least so far, by the deal the
# runner itself uses (`nupp.tools.test.deal`). Dealing sorted names
# in turn left one Linux shard at fifty minutes beside two at thirty, because
# the slowest suites share prefixes. Every shard of a platform reads the same
# file -- the one the test runner's cache carries -- so they all deal alike; a
# suite with no record counts as the median of those that have one.
#
# A shard runs its suites BATCH at a time, each batch in workers of its own. A
# shared-lane worker keeps every module its suites load (#115), so what bounds
# a runner's memory is how many suites one set of workers lives through, not
# how many the shard has. BATCH 0 runs the shard as one batch, and JOBS 0
# leaves the worker count to the runner.

set -euo pipefail

shard=$1
shards=$2
batch=$3
jobs=$4
shift 4

runner=(./bin/nupp test)

timings=${TIMINGS:-build/test-runner/.nupp-test-times.json}
case_selection=""
case "${1:-}" in
    --case-shards=*) case_selection=${1#*=}; shift ;;
esac
IFS=, read -r -a case_suites <<< "$case_selection"

recorded=""
if [ -n "$case_selection" ]; then
    listed=$("${runner[@]}" --scope=all "${case_suites[@]}" --list-cases | tr -d '\r' | LC_ALL=C sort)
    if [ -f "$timings" ] && command -v jq > /dev/null 2>&1; then
        recorded=$(jq -r '
            .cases // {} | to_entries[] | .key as $suite |
            .value | to_entries[] | "\($suite)/\(.key) \(.value)"
        ' "$timings" 2>/dev/null || true)
    fi
else
    listed=$("${runner[@]}" --scope=all "$@" --list-suites | tr -d '\r' \
        | grep -E '^[A-Za-z0-9_./-]+$' | LC_ALL=C sort)
    if [ -f "$timings" ] && command -v jq > /dev/null 2>&1; then
        recorded=$(jq -r '.suites // {} | to_entries[] | "\(.key) \(.value)"' "$timings" 2>/dev/null || true)
    fi
fi
total=$(printf '%s\n' "$listed" | grep -c . || true)
if [ "$total" -eq 0 ]; then
    echo "the selection $* lists no suites" >&2
    exit 1
fi

unit=suite
if [ -n "$case_selection" ]; then
    unit=case
fi

if [[ $shard == all ]]; then
    [[ $shards =~ ^[1-9][0-9]*$ ]] || exit 2
fi
deal=$({
    printf '%s\n' "$recorded" | sed 's/^/time /'
    printf '%s\n' "$listed" | sed 's/^/name /'
} | ./bin/nupp run .github/scripts/deal-suites.nupp "$shard" "$shards" "$unit" | tr -d '\r' | LC_ALL=C sort)

# Isolate each shard's batch size, filters, exit status and resource sampler.
run_shard() (
count=$(printf '%s\n' "$mine" | grep -c . || true)
echo "shard $shard of $shards: $count of $total suites"
if [ "$count" -eq 0 ]; then
    exit 0
fi

# Batches run in name order. Heaviest first put a lane's heaviest suites in one
# set of workers: the Linux shell and shared legs fell to 393 and 586 MB free
# (run 48455399096), as low as the runs that were shut down.
if [ "$batch" -le 0 ]; then
    batch=$count
fi

# A Linux runner that runs out of memory or disk is killed with "The runner
# has received a shutdown signal" and leaves nothing behind that says which:
# 11 of the merge queue's failed or cancelled runs from 6 to 9 December ended
# that way on Linux arm64 `shared 1/4` and `shell 1/3`. The log is streamed as
# it is written, so a line every 30 seconds survives the kill.
sample_resources() {
    # A sample that cannot be taken is skipped; it never stops the shard.
    set +e +o pipefail
    local start=$SECONDS lowest=""
    while true; do
        local available total swaptotal swapused disk largest waited
        if [ "$(uname -s)" = Darwin ]; then
            # What macOS can hand out without swapping or compressing more.
            available=$(vm_stat | awk '
                NR == 1 { for (i = 1; i < NF; i++) if ($i == "of") page = $(i + 1) }
                /^Pages (free|inactive|speculative|purgeable):/ { pages += $NF }
                END { print int(pages * page / 1048576) }')
            total=$(sysctl -n hw.memsize | awk '{ print int($1 / 1048576) }')
            swaptotal=$(sysctl -n vm.swapusage | awk '{ print int($3) }')
            swapused=$(sysctl -n vm.swapusage | awk '{ print int($6) }')
        else
            available=$(awk '/^MemAvailable:/ { print int($2 / 1024) }' /proc/meminfo)
            total=$(awk '/^MemTotal:/ { print int($2 / 1024) }' /proc/meminfo)
            swaptotal=$(awk '/^SwapTotal:/ { print int($2 / 1024) }' /proc/meminfo)
            swapused=$(awk '/^SwapTotal:/ { t = $2 } /^SwapFree:/ { f = $2 }
                END { print int((t - f) / 1024) }' /proc/meminfo)
        fi
        disk=$(df -Pm . | awk 'NR == 2 { print $4 }')
        largest=$(ps -axo rss=,comm= | sort -rn | head -3 | awk '{
            size = $1; sub(/^ *[0-9]+ /, ""); sub(/.*\//, "")
            printf "%s%s %d MB", (NR > 1 ? ", " : ""), $0, size / 1024 }')
        if [ -z "$lowest" ] || [ "$available" -lt "$lowest" ]; then
            lowest=$available
        fi
        echo "resources +$((SECONDS - start))s: memory $available of $total MB available" \
            "(lowest $lowest), swap $swapused of $swaptotal MB used," \
            "disk $disk MB free; largest: $largest" >&2
        # The shard owns the only writer. A timeout takes another sample.
        # EOF ends the sampler even if the shard exited during a sample. The
        # time tells the two apart: macOS has bash 3.2, whose `read` answers 1
        # for both.
        waited=$SECONDS
        read -r -t 30 || [ $((SECONDS - waited)) -ge 29 ] || return 0
    done
}
if [ -n "${GITHUB_ACTIONS:-}" ] && [ "$(uname -s)" = Linux ]; then
    exec 9> >(sample_resources)
    sampler=$!
    trap 'exec 9>&-; wait "$sampler" || true' EXIT
elif [ -n "${GITHUB_ACTIONS:-}" ] && [ "$(uname -s)" = Darwin ]; then
    # bash 3.2 cannot wait for a process substitution. A process a test left
    # running can hold the pipe open, so the sampler is also ended by name.
    samples=$(mktemp -d)
    mkfifo "$samples/pipe"
    sample_resources < "$samples/pipe" &
    sampler=$!
    exec 9> "$samples/pipe"
    rm -r "$samples"
    trap 'exec 9>&-; kill "$sampler" 2> /dev/null || true' EXIT
fi
workers=()
if [ "$jobs" -gt 0 ]; then
    workers=(--jobs="$jobs")
fi

if [ -n "$case_selection" ]; then
    arguments=()
    while IFS= read -r id; do
        arguments+=("--case=$id")
    done <<< "$mine"
    # Only the suites this shard has cases of: the runner loads every suite it
    # is named before it checks the case IDs, and loading the rest again cost a
    # shell-cases leg minutes for suites it runs nothing of.
    # shellcheck disable=SC2207 # suite names hold no spaces or globs.
    suites=($(printf '%s\n' "$mine" | sed 's|/.*||' | LC_ALL=C sort -u))
    "${runner[@]}" --fresh --scope=all ${workers[@]+"${workers[@]}"} "${suites[@]}" "${arguments[@]}"
    exit
fi

# The runner adds a named group to the suites named beside it rather than
# narrowing one by the other, so a shard that passed its group along ran the
# whole group. The names are the group's already; only filters go with them.
filters=()
for argument in "$@"; do
    case "$argument" in
        # A named group or suite is the selection this shard took its share
        # of; passed again, the runner would run all of it.
        --group=*) ;;
        --*) filters+=("$argument") ;;
        *) ;;
    esac
done

status=0
start=1
while [ "$start" -le "$count" ]; do
    # shellcheck disable=SC2207 # suite names hold no spaces or globs.
    names=($(printf '%s\n' "$mine" | sed -n "${start},$((start + batch - 1))p"))
    echo "::group::${names[0]} .. ${names[${#names[@]} - 1]}"
    # The `+` form is for bash 3.2, where expanding an empty array is an
    # unbound variable under `set -u`.
    "${runner[@]}" --fresh --scope=all ${filters[@]+"${filters[@]}"} ${workers[@]+"${workers[@]}"} \
        "${names[@]}" || status=1
    echo "::endgroup::"
    start=$((start + batch))
done
exit "$status"
)

if [[ $shard == all ]]; then
    # A stale or partial deal must never drop a test from local validation.
    assigned=$(awk -v n="$shards" '
        NF != 2 || $1 !~ /^[1-9][0-9]*$/ || $1 > n { exit 1 }
        { print $2 }
    ' <<< "$deal" | LC_ALL=C sort)
    [[ $assigned == "$listed" ]] || { echo "incomplete shard assignment" >&2; exit 1; }
    for ((shard=1; shard<=shards; shard++)); do
        mine=$(sed -n "s/^$shard //p" <<< "$deal")
        run_shard "$@"
    done
else
    mine=$deal
    run_shard "$@"
fi
