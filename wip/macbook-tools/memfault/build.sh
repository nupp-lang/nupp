# build.sh CLONE: build it from the pinned seed in a main slot
cd /Volumes/bigbertha/nupp-wt/$1 || exit 1; D=/Volumes/bigbertha/nupp-wt/tmp/memfault; mkdir -p $D/t
TMPDIR=$D/t NUPP_CACHE_HOME=/Volumes/bigbertha/caches/nupp NUPP_CORE_BUILD_JOBS=7 NUPP_NATIVE_JOBS=7 /Volumes/bigbertha/nupp-wt/heavy ./bin/nupp --version > $D/$1-build.log 2>&1; echo "$1 build exit $?"
[ -s .nupp/core-cli/current ] && [ ! -e .nupp/core-cli/failed ] || { echo "$1 BUILD FAILED"; tail -20 .nupp/core-cli/build.log | cut -c1-400; exit 70; }
