# guard.sh MAXMB SECONDS COMMAND...: run COMMAND, and stop it when it and its children pass MAXMB or SECONDS
max=$1; limit=$2; shift 2; s=$(date +%s); top=0
"$@" & pid=$!
tree() { echo $1; for c in $(pgrep -P $1); do tree $c; done; }
while kill -0 $pid 2>/dev/null; do
  all=$(tree $pid | tr '\n' ',' ); m=$(( $(ps -o rss= -p ${all%,} 2>/dev/null | awk '{s+=$1} END {print int(s)}') / 1024 )); [ $m -gt $top ] && top=$m
  if [ $m -gt $max ] || [ $(( $(date +%s) - s )) -gt $limit ]; then echo "guard: stopped at $m MB, $(( $(date +%s) - s )) s" >&2; kill $(tree $pid) 2>/dev/null; break; fi
  sleep 0.5
done; wait $pid; code=$?; echo "guard: exit $code, peak $top MB, $(( $(date +%s) - s )) s" >&2; exit $code
