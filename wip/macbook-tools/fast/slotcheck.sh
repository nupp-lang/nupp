W=/Volumes/bigbertha/nupp-wt; L=$W/lr2; C=$L/.nupp/core-cli/$(cat $L/.nupp/core-cli/current); cd $W/fast-rebuild || exit 1
export NUPP_CORE_AUTO_REBUILD=0 NUPP_COMPILER_ROOT=$PWD NUPP_RUNTIME=core NUPP_CORE_RUNTIME=$C/runtime NUPP_CORE_COMPILER=$C/compiler.bundle NUPP_CACHE_HOME=/Volumes/bigbertha/caches/nupp NUPP_CHECK_JOBS=7 TMPDIR=/Volumes/bigbertha/nupp-wt/tmp
time $C/runtime $C/compiler.bundle /dev/null /dev/null check
