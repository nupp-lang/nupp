# one.sh STRESS SECONDS ARGS...: run the built compiler of seed-digests with the heap checks on
T=/Volumes/bigbertha/nupp-wt/tmp/stress; R=${R:-/Volumes/bigbertha/nupp-wt/seed-digests}; C=$R/.nupp/core-cli/$(cat $R/.nupp/core-cli/current)
s=$1; n=$2; shift 2; cd ${P:-$T/p} || exit 1
export NUPP_CORE_AUTO_REBUILD=0 NUPP_COMPILER_ROOT=$R NUPP_RUNTIME=core NUPP_CORE_RUNTIME=$C/runtime NUPP_CORE_COMPILER=$C/compiler.bundle TMPDIR=$T NUPP_CACHE_HOME=/Volumes/bigbertha/caches/nupp NUPP_CHECK_JOBS=1
exec /usr/bin/time -l perl -e 'alarm shift; exec @ARGV' $n $C/runtime $C/compiler.bundle $T/in$s $T/out$s "$@"
