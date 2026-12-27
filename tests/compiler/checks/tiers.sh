#!/bin/sh
# Run the tier 2 check (tests/compiler/checks/tiers.nupp) as PARTS processes,
# each comparing its share of the cases: one takes over two minutes for them all
# on a fast Mac, and a check has one. Fails when any of them does. The run that
# only loads the check does it once for them all.
set -u

PARTS=4
check=tests/compiler/checks/tiers.nupp

if [ -n "${NUPP_CHECK_PREPARE:-}" ]; then
	exec sh bin/nupp run "$check"
fi

running=
part=1
while [ "$part" -le "$PARTS" ]; do
	NUPP_TIER_PART="$part/$PARTS" sh bin/nupp run "$check" &
	running="$running $!"
	part=$((part + 1))
done

status=0
for process in $running; do
	wait "$process" || status=$?
done
exit "$status"
