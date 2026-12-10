#!/usr/bin/env bash

# Run one shard of a suite selection.
#
#   run-suite-shard.sh SHARD SHARDS BATCH JOBS SELECTION...
#
# SELECTION is what names the suites (`--lane=shared --exclude-group=...`, or
# `--group=native-runtime`). Every shard of one selection lists it and deals the
# suites out the same way, so the shards partition the selection without any of
# them being told what the others took.
#
# The deal is by recorded duration (`TIMINGS`, the runner's suite timings):
# heaviest first, each to the shard with the least so far. Dealing sorted names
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
if [ "${NUPP_CI_PR_PROFILE:-}" = true ]; then
    runner+=(--internal-runner)
fi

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

mine=$({
    printf '%s\n' "$recorded" | sed 's/^/time /'
    printf '%s\n' "$listed" | sed 's/^/suite /'
} | awk -v n="$shards" -v k="$shard" -v cases="$case_selection" '
    $1 == "time" && NF == 3 && $3 + 0 > 0 { known[$2] = $3; next }
    $1 == "suite" && NF == 2 { names[++count] = $2 }
    END {
        # The median of the suites listed here that have a record.
        m = 0
        for (i = 1; i <= count; i++) if (names[i] in known) values[++m] = known[names[i]]
        for (i = 2; i <= m; i++) { v = values[i]; for (j = i - 1; j >= 1 && values[j] > v; j--) values[j + 1] = values[j]; values[j + 1] = v }
        median = m > 0 ? values[int((m + 1) / 2)] : 1000
        for (i = 1; i <= count; i++) {
            weight[i] = names[i] in known ? known[names[i]] : median
            order[i] = i
        }
        # Heaviest first; names break ties, so every shard sorts alike.
        for (i = 2; i <= count; i++) {
            v = order[i]
            for (j = i - 1; j >= 1 && (weight[order[j]] < weight[v] || weight[order[j]] == weight[v] && names[order[j]] > names[v]); j--) order[j + 1] = order[j]
            order[j + 1] = v
        }
        for (s = 1; s <= n; s++) load[s] = 0
        sum = 0
        for (i = 1; i <= count; i++) {
            best = 1
            for (s = 2; s <= n; s++) if (load[s] < load[best]) best = s
            load[best] += weight[order[i]]
            sum += weight[order[i]]
            if (best == k) print names[order[i]]
        }
        unit = cases == "" ? "suite" : "case"
        printf "shard %d of %d: about %.0f of %.0f %s-seconds (%d/%d %ss measured)\n",
            k, n, load[k] / 1000, sum / 1000, unit, m, count, unit > "/dev/stderr"
    }' | LC_ALL=C sort)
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
    trap 'kill "$!" 2> /dev/null; exit 0' TERM
    while true; do
        local available total swaptotal swapfree disk largest
        available=$(awk '/^MemAvailable:/ { print int($2 / 1024) }' /proc/meminfo)
        total=$(awk '/^MemTotal:/ { print int($2 / 1024) }' /proc/meminfo)
        swaptotal=$(awk '/^SwapTotal:/ { print int($2 / 1024) }' /proc/meminfo)
        swapfree=$(awk '/^SwapFree:/ { print int($2 / 1024) }' /proc/meminfo)
        disk=$(df -Pm . | awk 'NR == 2 { print $4 }')
        largest=$(ps -eo rss=,comm= --sort=-rss | head -3 \
            | awk '{ printf "%s%s %d MB", (NR > 1 ? ", " : ""), $2, $1 / 1024 }')
        if [ -z "$lowest" ] || [ "$available" -lt "$lowest" ]; then
            lowest=$available
        fi
        echo "resources +$((SECONDS - start))s: memory $available of $total MB available" \
            "(lowest $lowest), swap $((swaptotal - swapfree)) of $swaptotal MB used," \
            "disk $disk MB free; largest: $largest" >&2
        # Waited on, so the kill on exit reaches the trap at once and ends
        # the sleep too, rather than leaving it for the runner's cleanup.
        sleep 30 &
        wait $!
    done
}
if [ -n "${GITHUB_ACTIONS:-}" ] && [ "$(uname -s)" = Linux ]; then
    sample_resources &
    sampler=$!
    trap 'kill "$sampler" 2> /dev/null || true' EXIT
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
