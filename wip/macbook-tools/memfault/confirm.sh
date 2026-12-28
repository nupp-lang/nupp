# runs.sh CLONE FIRST LAST: the two suites, uncached, four processes; stops after three failures
cd /Volumes/bigbertha/nupp-wt/$1 || exit 1; D=/Volumes/bigbertha/nupp-wt/tmp/memfault; mkdir -p $D/t; bad=0
export TMPDIR=$D/t NUPP_CORE_AUTO_REBUILD=0 NUPP_CACHE_HOME=/Volumes/bigbertha/caches/nupp
for n in $(seq $2 $3); do o=$D/$1.$n.log
  HEAVY_TESTS=1 /Volumes/bigbertha/nupp-wt/heavy bash /Volumes/bigbertha/nupp-wt/tmp/guard.sh 8000 900 sh scripts/core-cli run test --fresh --jobs=4 projectnativetest projecttestcommandtest > $o 2>&1 < /dev/null; code=$?
  echo "$n exit $code $(grep 'tests,' $o | head -1) $(grep 'guard:' $o | tail -1)"
  if [ $code != 0 ] || grep -qE "attempt to|dea0" $o; then bad=$((bad+1)); grep -nE "collector:|dea0|SIG|fault" $o | head; sed -n '/^Failures:/,/tests,/p' $o | cut -c1-900 | head -40; fi
  [ $bad -lt 3 ] || break
done; echo "$1: $bad failing of $n"
