W=/Volumes/bigbertha/nupp-wt; S=$W/fast-rebuild; L=$W/lr2; C=$L/.nupp/core-cli/$(cat $L/.nupp/core-cli/current); cd $L || exit 1
[ -z "$(git status --short -uno 2>/dev/null)" ] || { echo dirty; exit 1; }
export NUPP_CORE_AUTO_REBUILD=0 NUPP_COMPILER_ROOT=$L NUPP_RUNTIME=core NUPP_CORE_RUNTIME=$C/runtime NUPP_CORE_COMPILER=$C/compiler.bundle TMPDIR=$W/tmp/seed-digests NUPP_CACHE_HOME=/Volumes/bigbertha/caches/nupp NUPP_CHECK_JOBS=1
N="$C/runtime $C/compiler.bundle /dev/null /dev/null"; G="bash $W/tmp/guard.sh 2300"
T="tests/compiler/project/parallelchecktest.nupp"
cp $S/$T $T; $G 60 $N fmt --write $T; cp $T $S/$T
echo "== old sources"; $G 200 $N test --fresh --jobs=1 --case=parallelchecktest/aMethodNameReadsNoModule 2>&1 | grep -v "^ *$" | head -14 | cut -c1-300
M="src/nupp/tools/build/moduleobject.nupp src/nupp/compiler/check/callexpr.nupp src/nupp/compiler/syntax/cst.nupp src/nupp/tools/vm/corefacts.nupp"
for f in $M; do cp $S/$f $f; done
echo "== new sources"; $G 300 $N test --fresh --jobs=1 --case=parallelchecktest/aMethodNameReadsNoModule 2>&1 | grep -v "^ *$" | head -14 | cut -c1-300
echo "== facts"; rm -f $W/tmp/fast/o[12]; $G 100 $N run $W/tmp/fast/facts.lua $C/catalog-facts $W/tmp/fast/o1 $W/tmp/fast/o2; cmp $W/tmp/fast/o1 $C/catalog-facts && echo "same bytes"; cat $W/tmp/fast/o2 2>/dev/null
git checkout -q -- src tests; rm -f src/nupp/tools/vm/corefacts.nupp; git status --short 2>/dev/null
