cd /Volumes/bigbertha/nupp-wt/fast-rebuild || exit 1
export NUPP_CORE_SECOND_STAGE=1 NUPP_GUEST_PIECE_STORE=0 NUPP_CORE_RUNTIME_STORE=0
bash /Volumes/bigbertha/nupp-wt/tmp/fast/build.sh "sh scripts/core-cli build"
