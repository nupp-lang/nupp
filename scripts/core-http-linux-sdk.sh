# Sourced by the Linux core HTTP build. ROOT and die come from the caller.
# ICU is the pinned one, linked statically with its C++ runtime, so the bridge
# starts on a Linux host with another ICU or none.
icu_sdk=$(sh "$ROOT/scripts/native-libraries" icu) ||
    die 'could not provision pinned ICU'
icu_include="$icu_sdk/include"
icu="$icu_sdk/lib/libicuuc.a"
icu_data="$icu_sdk/lib/libicudata.a"
[ -r "$icu_include/unicode/uidna.h" ] && [ -r "$icu" ] && [ -r "$icu_data" ] ||
    die 'pinned ICU SDK lacks unicode/uidna.h, libicuuc.a or libicudata.a'

curl=$(sh "$ROOT/scripts/native-libraries" libcurl) ||
    die 'could not provision pinned libcurl'
[ -r "$curl/include/curl/curl.h" ] && [ -r "$curl/lib/libcurl.so" ] ||
    die 'pinned libcurl SDK lacks curl/curl.h or libcurl.so'
