W=/Volumes/bigbertha/nupp-wt; S=$W/fast-rebuild; L=$W/lr2; C=$L/.nupp/core-cli/$(cat $L/.nupp/core-cli/current); cd $L || exit 1
[ -z "$(git status --short -uno 2>/dev/null)" ] || { echo dirty; exit 1; }
export NUPP_CORE_AUTO_REBUILD=0 NUPP_COMPILER_ROOT=$L NUPP_RUNTIME=core NUPP_CORE_RUNTIME=$C/runtime NUPP_CORE_COMPILER=$C/compiler.bundle NUPP_CACHE_HOME=/Volumes/bigbertha/caches/nupp NUPP_CHECK_JOBS=1
N="$C/runtime $C/compiler.bundle /dev/null /dev/null"; F="src/nupp/core/keptcatalog.nupp src/nupp/core/guestbuild.nupp src/nupp/tools/build/parallelcheckservice.nupp tests/core/guests/incremental.nupp"
for f in $F; do cp $S/$f $f; done
bash $W/tmp/guard.sh 2300 60 $N fmt --write $F && for f in $F; do cp $f $S/$f; done
for f in $F; do echo "== $f"; bash $W/tmp/guard.sh 2350 280 $N check $f 2>&1 | grep -A6 "error\|guard" | head -20; done
git checkout -q -- src tests; git status --short 2>/dev/null
