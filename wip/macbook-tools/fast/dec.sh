W=/Volumes/bigbertha/nupp-wt; S=$W/fast-rebuild; L=$W/lr2; C=$L/.nupp/core-cli/$(cat $L/.nupp/core-cli/current); cd $L || exit 1
export NUPP_CORE_AUTO_REBUILD=0 NUPP_COMPILER_ROOT=$L NUPP_RUNTIME=core NUPP_CORE_RUNTIME=$C/runtime NUPP_CORE_COMPILER=$C/compiler.bundle NUPP_CACHE_HOME=$W/tmp/fast/cache NUPP_CHECK_JOBS=1
N="$C/runtime $C/compiler.bundle /dev/null /dev/null"; X=src/nupp/compiler/project/plaincodecnew.nupp
(cd $S && NUPP_COMPILER_ROOT=$S bash $W/tmp/guard.sh 2300 60 $N fmt --write src/nupp/compiler/project/plaincodec.nupp src/nupp/core/guestbuild.nupp)
cp $S/src/nupp/compiler/project/plaincodec.nupp $X
bash $W/tmp/guard.sh 2300 200 $N check $X 2>&1 | grep -A5 "error\|warn\|guard" | head -40
bash $W/tmp/guard.sh 2300 300 $N run $W/tmp/fast/dec.lua $W/tmp/fast/cache/pieces/f2d50adf5850082129086fd0a2464ddb.record 4
rm -f $X
