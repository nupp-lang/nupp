# build.sh STRESS SECONDS LABEL MAXMB: a cold build of the small three-package project with the heap checks on, stopped above MAXMB
T=/Volumes/bigbertha/nupp-wt/tmp/stress; R=${R:-/Volumes/bigbertha/nupp-wt/seed-digests}; C=$R/.nupp/core-cli/$(cat $R/.nupp/core-cli/current)
D=$T/runs/$3; mkdir -p $D/cache $D/tmp; for p in app bridge model; do mkdir -p $D/$p; cp -R $T/w/$p/src $T/w/$p/nupp.lua $D/$p/; done; cd $D/app || exit 1
export NUPP_CORE_AUTO_REBUILD=0 NUPP_COMPILER_ROOT=$R NUPP_RUNTIME=core NUPP_CORE_RUNTIME=$C/runtime NUPP_CORE_COMPILER=$C/compiler.bundle TMPDIR=$D/tmp NUPP_CACHE_HOME=$D/cache NUPP_CHECK_JOBS=1 NUPP_BUILD_JOBS=1
s=$(date +%s); $C/runtime $C/compiler.bundle $T/in$1 $D/out build > $D/log 2>&1 & pid=$!
top=0; why=
while kill -0 $pid 2>/dev/null; do m=$(( $(ps -o rss= -p $pid 2>/dev/null | tr -d ' ' || echo 0) / 1024 )); [ $m -gt $top ] && top=$m
  [ $m -gt $4 ] && { why="over $4 MB"; kill $pid; break; }; [ $(( $(date +%s) - s )) -gt $2 ] && { why="over $2 s"; kill $pid; break; }; sleep 1; done
wait $pid; echo "$3 stress $1 exit $? ${why} $(( $(date +%s) - s )) s, peak ${top} MB, binary $(ls $D/app/dist 2>/dev/null | tr '\n' ' ')"; tail -5 $D/log | cut -c1-400
