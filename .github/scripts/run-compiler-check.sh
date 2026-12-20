#!/bin/sh
# A stuck case cannot outlive the same wall-time bound as the in-process runner.
set -eu
journal=$(mktemp)
trap 'rm -f "$journal"' EXIT
status=0
timeout --signal=KILL 60s ./bin/nupp run tests/compiler/checks/run.lua "$1" "$journal" || status=$?
if [ "$status" -eq 137 ]; then
    printf 'Compiler check %s exceeded 60 seconds.\n' "$1" >&2
    awk -F '\t' '
      $1 == "planned" { names[++count] = $2 }
      $1 == "started" { started[$2] = 1 }
      END {
        if (!count) print "The command stopped before it could list its cases."
        for (i = 1; i <= count; i++)
          if (!started[names[i]]) print "not reached: " names[i]
      }' "$journal" >&2
fi
exit "$status"
