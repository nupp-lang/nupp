W=/Volumes/bigbertha/nupp-wt; L=$W/lr2; C=$L/.nupp/core-cli/$(cat $L/.nupp/core-cli/current); cd $L || exit 1
export NUPP_CORE_AUTO_REBUILD=0 NUPP_COMPILER_ROOT=$L NUPP_RUNTIME=core NUPP_CORE_RUNTIME=$C/runtime NUPP_CORE_COMPILER=$C/compiler.bundle NUPP_CACHE_HOME=/Volumes/bigbertha/nupp-wt/tmp/fast/cache NUPP_CHECK_JOBS=1
bash $W/tmp/guard.sh 2400 500 $C/runtime $C/compiler.bundle /dev/null /dev/null run $W/tmp/fast/plan-time.lua /Volumes/bigbertha/caches/nupp/pieces/f2d50adf5850082129086fd0a2464ddb.record
