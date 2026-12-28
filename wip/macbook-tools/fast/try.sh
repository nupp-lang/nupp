W=/Volumes/bigbertha/nupp-wt; S=$W/fast-rebuild; L=$W/lr2; C=$L/.nupp/core-cli/$(cat $L/.nupp/core-cli/current); cd $L || exit 1
[ -z "$(git status --short -uno 2>/dev/null)" ] || { echo dirty; exit 1; }
F="scripts/core-runtime-store scripts/core-self-build scripts/shared-cache tests/groups.nupp tests/tools/packaging/coreruntimestoretest.nupp src/nupp/tools/vm/corefacts.nupp"
for f in $F; do cp $S/$f $f; done
export NUPP_CORE_AUTO_REBUILD=0 NUPP_COMPILER_ROOT=$L NUPP_RUNTIME=core NUPP_CORE_RUNTIME=$C/runtime NUPP_CORE_COMPILER=$C/compiler.bundle TMPDIR=$W/tmp/seed-digests NUPP_CACHE_HOME=/Volumes/bigbertha/caches/nupp NUPP_CHECK_JOBS=1
N="$C/runtime $C/compiler.bundle /dev/null /dev/null"; G="bash $W/tmp/guard.sh 2300"
$G 60 $N fmt --write tests/groups.nupp tests/tools/packaging/coreruntimestoretest.nupp src/nupp/tools/vm/corefacts.nupp; for f in $F; do cp $f $S/$f; done
$G 240 $N check src/nupp/tools/vm/corefacts.nupp 2>&1 | grep -A6 "error\|guard"
$G 240 $N check tests/tools/packaging/coreruntimestoretest.nupp 2>&1 | grep -A6 "error\|guard"
cat > $W/tmp/fast/facts.lua <<'X'
os.exit(require("nupp.tools.vm.corefacts").main({arg[1], arg[2], arg[3]}))
X
rm -f $W/tmp/fast/o[12]; $G 100 $N run $W/tmp/fast/facts.lua $C/catalog-facts $W/tmp/fast/o1 $W/tmp/fast/o2; cmp $W/tmp/fast/o1 $C/catalog-facts && echo "facts: same bytes"; cat $W/tmp/fast/o2 2>/dev/null
$G 400 $N test --fresh --jobs=1 coreruntimestoretest 2>&1 | grep -v "^ *$" | head -30 | cut -c1-600
git checkout -q -- scripts tests/groups.nupp 2>/dev/null; rm -f scripts/core-runtime-store tests/tools/packaging/coreruntimestoretest.nupp src/nupp/tools/vm/corefacts.nupp; git status --short 2>/dev/null
