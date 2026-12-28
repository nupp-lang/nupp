# runtime C from lr2 whole, and from a copy whose excluded directories cannot be read; and timings of the declarations
W=/Volumes/bigbertha/nupp-wt; D=$W/tmp/fast; L=$W/lr2; C=$L/.nupp/core-cli/$(cat $L/.nupp/core-cli/current)
unset NUPP_CORE_BRIDGE; export NUPP_CORE_AUTO_REBUILD=0 NUPP_RUNTIME=core NUPP_CORE_RUNTIME=$C/runtime NUPP_CORE_COMPILER=$C/compiler.bundle TMPDIR=$D NUPP_CACHE_HOME=/Volumes/bigbertha/caches/nupp NUPP_CORE_SELF_BUILD_TARGET=1
G="bash $W/tmp/guard.sh 2400"; N="$C/runtime $C/compiler.bundle /dev/null /dev/null"
chmod -R u+rwX $D/copy 2>/dev/null; rm -rf $D/copy $D/whole $D/part; mkdir -p $D/copy $D/whole $D/part
cp -R $L/src $L/vm $L/native $L/scripts $L/notices $L/nupp.lua $L/package.nupp $D/copy/; export NUPP_TOOLCHAIN_DIR=$L/build/toolchain
cat > $D/decl.lua <<'L'
local d = require("nupp.build.declarations")
local root = os.getenv("NUPP_COMPILER_ROOT")
local t = os.monotonic()
d.sourcesAt(root)
print("sources", os.monotonic() - t); t = os.monotonic()
d.write(root, {d.STEP_PATH})
print("step", os.monotonic() - t); t = os.monotonic()
d.write(root, {d.STEP_PATH, d.BUILDERS_PATH})
print("step and builders", os.monotonic() - t)
L
cd $D/copy || exit 1
echo "== whole"; chmod -R u+rwX $D/copy; NUPP_COMPILER_ROOT=$D/copy NUPP_CORE_RUNTIME_FACTS=$D/whole/catalog-facts $G 260 $N __core-c $D/whole 2>&1 | tail -8
for d in compiler tools core cli; do find $D/copy/src/nupp/$d -type f -exec sh -c 'for f; do echo "this is ( not Nupp" > "$f"; done' _ {} +; done
cp $L/src/nupp/tools/vm/project.nupp $D/copy/src/nupp/tools/vm/project.nupp
echo "== part"; NUPP_COMPILER_ROOT=$D/copy NUPP_CORE_RUNTIME_FACTS=$D/part/catalog-facts $G 260 $N __core-c $D/part 2>&1 | tail -8
cd $D && diff -rq whole part && echo identical; ls part | wc -l; du -sh part
