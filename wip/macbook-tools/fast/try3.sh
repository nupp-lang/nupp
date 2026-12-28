W=/Volumes/bigbertha/nupp-wt; S=$W/fast-rebuild; L=$W/lr2; C=$L/.nupp/core-cli/$(cat $L/.nupp/core-cli/current); cd $L || exit 1
export NUPP_CORE_AUTO_REBUILD=0 NUPP_COMPILER_ROOT=$L NUPP_RUNTIME=core NUPP_CORE_RUNTIME=$C/runtime NUPP_CORE_COMPILER=$C/compiler.bundle NUPP_CACHE_HOME=/Volumes/bigbertha/caches/nupp NUPP_CHECK_JOBS=1
cp $S/src/nupp/tools/build/moduleobject.nupp src/nupp/tools/build/moduleobjectnew.nupp
bash $W/tmp/guard.sh 2300 300 $C/runtime $C/compiler.bundle /dev/null /dev/null run $W/tmp/fast/plan.lua
rm -f src/nupp/tools/build/moduleobjectnew.nupp
