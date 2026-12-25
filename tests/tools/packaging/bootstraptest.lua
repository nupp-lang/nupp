-- The repository must remain runnable when the ignored build tree is absent.
--
-- What it starts from then is the VM compiler: the one installed in the
-- checkout, or one `bin/nupp` builds from the stage-zero image
-- `scripts/toolchain stage0-image` fetches and verifies against the digest
-- pinned in `scripts/toolchain.pins`. The image is not in the tree, so these
-- cases ask the toolchain for it rather than reading a file.
local HERE = require("helpers.paths").absoluteTests
local ROOT = HERE .. "/.."
local fromShell = require("nupp.compiler.fs").fromShell

local M = {}

-- A VM compiler selected for the whole run -- the environment a VM-hosted suite
-- inherits -- is cleared for the toolchain these cases ask.
local NO_VM_CLI = "NUPP_VM_CLI_IMAGE= NUPP_VM_BINARY="

local function readFile(path)
    local file = io.open(fromShell(path), "rb")
    if not file then
        return nil
    end
    local source = file:read("*a")
    file:close()

    return source
end

local function capture(command)
    local p = assert(io.popen(command))
    local out = p:read("*a")
    local ok = p:close()
    return out, ok
end

-- The digest is what authenticates the image, so it is the one thing about the
-- bootstrap that is committed. A pin whose digest does not describe the file the
-- toolchain installed means one of them moved without the other.
function M.thePinnedDigestDescribesTheFetchedImage()
    local pins = assert(readFile(ROOT .. "/scripts/toolchain.pins"))
    local pinned = pins:match("\nSTAGE0_IMAGE_SHA256=(%x+)")
    assert(pinned and #pinned == 64, "scripts/toolchain.pins carries no stage-zero image digest")
    assert(pins:match("\nSTAGE0_IMAGE_TAG=(%S+)"), "scripts/toolchain.pins names no stage-zero release")

    local out, ok = capture(("'%s/scripts/toolchain' stage0-image 2>/dev/null"):format(ROOT))
    local path = ok and out:match("([^\n]+)%s*$") or nil
    assert(path, "no stage-zero image; run scripts/toolchain stage0-image")
    local found = capture(("shasum -a 256 '%s' 2>/dev/null || sha256sum '%s'"):format(path, path))
    assert(found:match("^(%x+)") == pinned, "the installed stage-zero image does not have the pinned digest: " .. found)
end

-- A tree holding a copy of the scripts, with a toolchain cache of its own, so a
-- case can plant what the toolchain finds there.
local function stageZeroTree()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute(("mkdir -p '%s/toolchain'"):format(dir)) == 0)
    assert(os.execute(("cp -R '%s/scripts' '%s/scripts'"):format(ROOT, dir)) == 0)

    local function plant(path, text)
        local file = assert(io.open(dir .. "/" .. path, "wb"))
        file:write(text)
        file:close()
    end

    local env = ("%s NUPP_TOOLCHAIN_DIR='%s/toolchain' NUPP_HOST_OFFLINE=1"):format(NO_VM_CLI, dir)

    return dir, plant, env
end

-- The cached image went in verified, and was then believed for being there. A
-- disk that damaged it afterwards got the damage run as the compiler.
function M.aDamagedCachedStageZeroImageIsFetchedAgain()
    local dir, plant, env = stageZeroTree()
    local pins = assert(readFile(dir .. "/scripts/toolchain.pins"))
    local tag = assert(pins:match("\nSTAGE0_IMAGE_TAG=(%S+)"), "no stage-zero image is pinned")
    plant("planted.image", "a planted stage-zero image\n")
    local digest = capture(
        ("shasum -a 256 '%s/planted.image' 2>/dev/null || sha256sum '%s/planted.image'"):format(dir, dir)
    )
        :match("^(%x+)")
    assert(os.execute(("mkdir -p '%s/supplied'"):format(dir)) == 0)
    assert(
        os.execute(("gzip -c '%s/planted.image' > '%s/supplied/nupp-stage0-%s.image.gz'"):format(dir, dir, tag)) == 0
    )
    plant("scripts/toolchain.pins", (pins:gsub("\nSTAGE0_IMAGE_SHA256=%x+", "\nSTAGE0_IMAGE_SHA256=" .. digest)))

    local toolchain = (
        "%s NUPP_HOST_SOURCE_DIR='%s/supplied' '%s/scripts/toolchain' stage0-image 2>&1"
    ):format(env, dir, dir)
    local out, ok = capture(toolchain)
    assert(ok, "the planted stage-zero image did not install: " .. out)
    local cached = dir .. "/toolchain/stage0-image/" .. digest .. "/compiler.image"
    local planted = assert(readFile(dir .. "/planted.image"))
    assert(readFile(cached) == planted, "the stage-zero image was not cached where this case looks")

    local damaged = assert(io.open(cached, "wb"))
    damaged:write(planted:sub(1, math.floor(#planted / 2)))
    damaged:close()
    out, ok = capture(toolchain)
    assert(ok, "a damaged cached stage-zero image was not replaced: " .. out)
    assert(out:find("fetching it again", 1, true), "the damage was not reported: " .. out)
    assert(readFile(cached) == planted, "the cached stage-zero image is still damaged")

    require("helpers.scratchdir").remove(dir)
end

-- Every resource the compiler carries is embedded verbatim, so a checkout that
-- translates line endings composes a stage-zero image whose bytes cannot
-- match the released ones -- and the pinned digest is meant to be reproducible
-- from the tag by anyone who rebuilds it. Windows is where that happens.
-- `.gitattributes` has to name every embedded resource, so this asks git the
-- same question the checkout will.
function M.embeddedResourcesHaveOneCheckoutSpelling()
    local manifest = assert(loadfile(ROOT .. "/nupp.lua"))()
    local resources = manifest.build.targets[manifest.selfHost.target].resources
    local tracked = {}
    local listing = assert(io.popen(("git -C '%s' ls-files"):format(ROOT)))
    for path in listing:lines() do
        tracked[#tracked + 1] = path
    end
    listing:close()
    assert(#tracked > 0, "the tree this runs in is not a git checkout")

    local sources = {}
    for _, resource in ipairs(resources) do
        local pattern = type(resource) == "table" and resource.source or resource
        if pattern:find("*", 1, true) then
            -- A glob names whatever is there now, which is the set a build embeds.
            local escaped = pattern:gsub("[%%%.%+%-%(%)%[%]%^%$%?]", "%%%0")
            local matcher = "^" .. escaped:gsub("%*", "[^/]*") .. "$"
            for _, path in ipairs(tracked) do
                if path:match(matcher) then
                    sources[#sources + 1] = path
                end
            end
        else
            sources[#sources + 1] = pattern
        end
    end
    assert(#sources > 0, "the compiler embeds nothing")

    local query = ("git -C '%s' check-attr eol --"):format(ROOT)
    for _, path in ipairs(sources) do
        query = query .. " '" .. path .. "'"
    end
    local unspelled = {}
    local attributes = assert(io.popen(query))
    for line in attributes:lines() do
        local path, value = line:match("^(.*): eol: (%S+)$")
        if path and value ~= "lf" then
            unspelled[#unspelled + 1] = path
        end
    end
    attributes:close()
    assert(#unspelled == 0, "embedded resources with no eol=lf in .gitattributes: " .. table.concat(unspelled, ", "))
end

-- A resource the manifest names but the tree no longer has is skipped by the
-- bundle without a word, and leaves the completed test build's key unreadable:
-- three retired declarations kept every `nupp test` from reusing its runner.
function M.everyNamedResourceIsInTheTree()
    local targets = assert(loadfile(ROOT .. "/nupp.lua"))().build.targets
    local missing = {}
    for name, target in pairs(targets) do
        for _, resource in ipairs(target.resources or {}) do
            local source = type(resource) == "table" and resource.source or resource
            if not source:find("*", 1, true) then
                local file = io.open(ROOT .. "/" .. source, "rb")
                if file then
                    file:close()
                else
                    missing[#missing + 1] = name .. ": " .. source
                end
            end
        end
    end
    table.sort(missing)
    assert(#missing == 0, "resources the tree does not have: " .. table.concat(missing, ", "))
end

function M.nativeCompilerResourcesCarryTheCliTestHarness()
    local targets = assert(loadfile(ROOT .. "/nupp.lua"))().build.targets
    for _, name in ipairs({"dist", "testRunner"}) do
        local target = assert(targets[name])
        assert(target.kind == "binary" and target.stub == "nupp")
        local found = {}
        for _, resource in ipairs(target.resources) do
            local path = type(resource) == "table" and resource.source or resource
            found[path] = true
        end
        assert(
            found["tests/run.lua"] and found["tests/cache.lua"] and found["tests/deal.lua"],
            name .. " omits the CLI test harness"
        )
    end
end

-- The C codecs the VM's providers bind as the core does.
local SHARED_CORE = {
    ["src/nupp/runtime/core/compressioncodec.nupp"] = true,
    ["src/nupp/runtime/core/crccodec.nupp"] = true,
    ["src/nupp/runtime/core/yamlcodec.nupp"] = true,
}

-- The runner's sources name the trees beside the native core one by one, so a
-- tree added to src has to join them for a suite to load its modules.
function M.theTestRunnerCarriesEverySourceButTheNativeCore()
    local glob = require("nupp.compiler.shellsyntax").glob
    local matchers = {}
    for _, source in ipairs(assert(loadfile(ROOT .. "/nupp.lua"))().build.targets.testRunner.sources) do
        matchers[#matchers + 1] = glob(source)
    end
    local listing = assert(io.popen("git -C '" .. ROOT .. "' ls-files src"))
    local missing, carried, checked = {}, {}, 0
    for path in listing:lines() do
        if path:match("%.nupp$") then
            checked = checked + 1
            local core = (
                path:match("^src/nupp/runtime/core/")
                or path:match("^src/nupp/runtime/typed/")
                or path:match("^src/nupp/core/")
            )
                and not SHARED_CORE[path]
            local matched = false
            for _, matches in ipairs(matchers) do
                matched = matched or matches(path)
            end
            if core and matched then
                carried[#carried + 1] = path
            elseif not core and not matched then
                missing[#missing + 1] = path
            end
        end
    end
    listing:close()
    assert(checked > 100, "src lists too few sources to be the tree")
    assert(#missing == 0, "the test runner omits:\n  " .. table.concat(missing, "\n  "))
    assert(#carried == 0, "the test runner carries the native core:\n  " .. table.concat(carried, "\n  "))
end

-- The core seed: the compiler and C bridge pair `nupp fixpoint --runtime core
-- --package-seed` packages (`nupp.tools.vm.packaging.coreSeed`), and
-- `scripts/toolchain core-seed-install` installs cold. The pair here is a
-- stand-in: a runtime that answers as the C bridge does, and runs any bundle
-- as a compiler that knows `--help`.
local windows = package.config:sub(1, 1) == "\\"
local RUNTIME_FILE = windows and "runtime.exe" or "runtime"

local function coreHost()
    local host = capture(("sh '%s/scripts/stage0-runtime' --host"):format(ROOT)):match("^(%S+)")
    if host == "unsupported" then
        require("assert").suite.skip("the native core is unavailable on this host")
    end

    return assert(host)
end

local function runtimeStub(directory, catalog)
    local host = coreHost()
    local path = directory .. "/" .. RUNTIME_FILE
    assert(os.execute(("mkdir -p '%s'"):format(directory)) == 0)
    local cc = windows and ("clang --target=" .. host:gsub("gnullvm$", "gnu")) or "cc"
    local output, ok = capture(
        (
            "%s -DCATALOG=%d '%s/tools/packaging/fixtures/coreseed/runtimestub.c' -o '%s' 2>&1"
        ):format(cc, catalog and 1 or 0, HERE, path)
    )
    assert(ok, "the runtime fixture did not compile: " .. output)

    return path
end

-- A packaged stand-in seed, and a toolchain cache of its own to install it in;
-- with `library`, the compiler carries lib/libnuppffi beside it.
local function packagedSeed(library)
    coreHost()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute(("mkdir -p '%s/pair'"):format(dir)) == 0)

    local function plant(path, text)
        local file = assert(io.open(dir .. "/" .. path, "wb"))
        file:write(text)
        file:close()
    end

    local runtime = runtimeStub(dir .. "/pair", false)
    plant("pair/compiler.bundle", "NUPPCORE" .. string.rep("\0", 64) .. "a compiler")
    if library then
        assert(os.execute(("mkdir -p '%s/pair/lib'"):format(dir)) == 0)
        plant("pair/lib/libnuppffi", "a library\n")
        if library == "alias" then
            assert(os.execute(("cd '%s/pair/lib' && ln -s libnuppffi libnuppffi.alias"):format(dir)) == 0)
        end
    end
    local seed, problem = require(
        "nupp.tools.vm.packaging"
    ).coreSeed(ROOT, runtime, dir .. "/pair/compiler.bundle", "test", dir .. "/seed")
    assert(seed, problem)

    local function install(archive, digest)
        return capture(
            (
                "%s NUPP_TOOLCHAIN_DIR='%s/toolchain' NUPP_HOST_OFFLINE=1 sh '%s/scripts/toolchain' core-seed-install '%s' %s 2>&1"
            ):format(NO_VM_CLI, dir, ROOT, archive, digest)
        )
    end

    -- The seed's archive rebuilt with `change` applied to its files.
    local function repacked(change)
        local unpacked = dir .. "/unpacked"
        assert(
            os.execute(
                (
                    "rm -rf '%s' && mkdir -p '%s' && tar -xzf '%s' -C '%s'"
                ):format(unpacked, unpacked, seed.archive, unpacked)
            ) == 0
        )
        change(unpacked)
        local archive = dir .. "/repacked.tar.gz"
        os.remove(archive)
        assert(
            os.execute(("sh '%s/scripts/toolchain' archive '%s' '%s' > /dev/null"):format(ROOT, unpacked, archive)) == 0
        )
        local digest = capture(("shasum -a 256 '%s' 2>/dev/null || sha256sum '%s'"):format(archive, archive))
            :match("^(%x+)")

        return archive, digest
    end

    return dir, seed, install, repacked, runtime
end

-- On Windows the seed install copies its staged directory to a probe it runs.
-- MSYS takes `runtime` to name `runtime.exe` once that exists, and GNU cp
-- walks a directory in inode order, so a copy made after `runtime.exe` exists
-- failed with "File exists" in some runs and not others. The probe copy has
-- to come before either directory gains `runtime.exe`, whatever the host.
function M.theSeedProbeIsCopiedBeforeRuntimeExeExists()
    local script = assert(readFile(ROOT .. "/scripts/toolchain"))
    local body = assert(script:match("\ncore_seed_install%(%) {\n(.-)\n}\n"), "core_seed_install is gone")
    local probe = assert(body:find('cp -RP "$seed_staged/." "$seed_probe/"', 1, true), "the probe copy is gone")
    local first = assert(body:find("/runtime.exe", 1, true), "runtime.exe is no longer made")
    assert(probe < first, "the probe is copied after runtime.exe exists")
end

function M.aPackagedCoreSeedKeepsItsLibraryAlias()
    if package.config:sub(1, 1) == "\\" then
        require("assert").suite.skip("symbolic link creation is not available on this test host")
    end
    local _, seed, install = packagedSeed("alias")
    local installed = install(seed.archive, seed.sha256):match("([^\n]+)\n?$")
    assert(installed, "the seed did not install")
    assert(readFile(installed .. "/lib/libnuppffi.alias") == "a library\n")
end

function M.aPackagedCoreSeedInstallsColdAndRuns()
    local dir, seed, install, _, runtime = packagedSeed()
    local sum = assert(readFile(seed.archive .. ".sha256"))
    assert(sum:match("^(%x+)") == seed.sha256, "the archive's digest is not beside it: " .. sum)
    assert(seed.archive:match("/nupp%-core%-seed%-[%w_-]+%-test%.tar%.gz$"), seed.archive)
    local listing = capture(("tar -tzf '%s'"):format(seed.archive))
    assert(listing == "NOTICE.md\ncompiler.bundle\nmanifest.json\nruntime\n", listing)
    local again = require(
        "nupp.tools.vm.packaging"
    ).coreSeed(ROOT, runtime, dir .. "/pair/compiler.bundle", "test", dir .. "/seed")
    assert(again == nil, "a packaged seed archive was replaced")

    local out = install(seed.archive, seed.sha256)
    local installed = out:match("([^\n]+)\n?$")
    assert(installed == dir .. "/toolchain/core-seed/" .. seed.sha256, "the seed did not install: " .. out)
    assert(readFile(installed .. "/compiler.bundle") == readFile(dir .. "/pair/compiler.bundle"))
    assert(readFile(installed .. "/manifest.json"):find('"format": "nupp-core-seed-1"', 1, true))
    assert(install("/nonexistent", seed.sha256) == out, "the installed seed is not reused from the cache")
    require("helpers.scratchdir").remove(dir)
end

-- A compiler that loads libffi relative to itself takes it into its seed.
function M.aCoreSeedCarriesTheLibrariesBesideItsCompiler()
    local dir, seed, install = packagedSeed(true)
    local listing = capture(("tar -tzf '%s'"):format(seed.archive))
    assert(listing == "NOTICE.md\ncompiler.bundle\nlib/libnuppffi\nmanifest.json\nruntime\n", listing)
    local out = install(seed.archive, seed.sha256)
    local installed = out:match("([^\n]+)\n?$")
    assert(installed == dir .. "/toolchain/core-seed/" .. seed.sha256, "the seed did not install: " .. out)
    assert(readFile(installed .. "/lib/libnuppffi") == "a library\n", "the library did not install beside it")
    require("helpers.scratchdir").remove(dir)
end

-- scripts/core-cli keeps its generations in a store worktrees share, by the
-- compiler sources each was built from: a checkout with the same sources
-- selects one with no build, and only sources no generation was built from
-- build. The build here is a stand-in that counts itself.
function M.coreCompilerGenerationsAreSharedBySources()
    coreHost()
    local dir = os.tmpname()
    os.remove(dir)

    local function plant(path, text, mode)
        assert(os.execute(("mkdir -p \"$(dirname '%s/%s')\""):format(dir, path)) == 0)
        local file = assert(io.open(dir .. "/" .. path, "wb"))
        file:write(text)
        file:close()
        if mode then
            assert(os.execute(("chmod %s '%s/%s'"):format(mode, dir, path)) == 0)
        end
    end

    local selfBuild = table.concat(
        {
            "#!/bin/sh",
            "set -eu",
            'out=$4; mkdir -p "$out"',
            ("count=$(cat '%s/builds' 2>/dev/null || echo 0); echo $((count + 1)) > '%s/builds'"):format(dir, dir),
            ('printf "%%s\\n" "$3" >> %q'):format(dir .. "/builders"),
            -- The source tree is unchanged if its deletions are staged mid-build.
            ('if [ -f "%s/stage" ]; then git -C "%s/b" add -u -- src/removed.nupp; fi'):format(dir, dir),
            -- The builder `lacks` holds bundles a source that is gone.
            ('if [ "$(cat "$3")" = "$(cat \'%s/lacks\' 2>/dev/null)" ]; then'):format(dir),
            '    echo "guest build: missing source src/gone.nupp" >&2; exit 1',
            "fi",
            'printf "NUPPCORE%s" "$(cat "$(dirname "$0")/../src/a.nupp")" > "$out/compiler.bundle"',
            ("cp '%s/%s' \"$out/%s\""):format(dir, RUNTIME_FILE, RUNTIME_FILE),
            "",
        },
        "\n"
    )
    local runtime = runtimeStub(dir, false)
    plant("seed.bundle", "NUPPCORE seed")
    for _, checkout in ipairs({"a", "b"}) do
        plant(checkout .. "/bin/nupp", assert(readFile(ROOT .. "/bin/nupp")), "755")
        plant(checkout .. "/scripts/core-cli", assert(readFile(ROOT .. "/scripts/core-cli")), "755")
        plant(checkout .. "/scripts/lock-owner", assert(readFile(ROOT .. "/scripts/lock-owner")), "755")
        local runtime = checkout == "a" and "core" or "vm"
        plant(
            checkout .. "/scripts/stage0-runtime",
            (
                "#!/bin/sh\nif [ \"$1\" = --host ]; then\n"
                .. "    echo host >> %q\n    echo aarch64-apple-darwin\nelse echo %s; fi\n"
            ):format(dir .. "/hosts", runtime),
            "755"
        )
        plant(checkout .. "/scripts/toolchain.pins", "STAGE0_CORE_SHA256_AARCH64_APPLE_DARWIN=first\n")
        plant(
            checkout .. "/scripts/toolchain",
            ("#!/bin/sh\n[ \"$1\" = core-seed ] && echo %q\n"):format(dir .. "/seed"),
            "755"
        )
        plant(checkout .. "/scripts/core-self-build", selfBuild, "755")
        plant(checkout .. "/src/a.nupp", "one\n")
        -- Its sources are what git would track.
        assert(os.execute(("git -C '%s/%s' init -q"):format(dir, checkout)) == 0)
    end

    local function cli(checkout, arguments)
        local command = "scripts/core-cli"
        if arguments:sub(1, 4) == "run " then
            command, arguments = "bin/nupp", arguments:sub(5)
        end

        -- Count one pass per build in this fixture. The cold bootstrap case
        -- exercises the mandatory second pass separately.

        return capture(
            (
                "%s NUPP_RUNTIME=core NUPP_CORE_AUTO_REBUILD=1 NUPP_CORE_SECOND_STAGE=0 "
                .. "NUPP_CORE_CLI_STORE='%s/store' sh '%s/%s/%s' %s 2>&1"
            ):format(NO_VM_CLI, dir, dir, checkout, command, arguments)
        )
    end

    local function builds()
        return tonumber(readFile(dir .. "/builds") or "0")
    end

    local ok, problem = pcall(function()
        -- A library next to both inputs contributes once as a compiler
        -- library and once with its runtime path. Keep existing store keys.
        local library = "library\0contents"
        local notice = "notice\n"
        plant("lib/shared.so", library)
        plant("notices/test license.txt", notice)
        cli("a", ("install '%s' '%s/seed.bundle'"):format(runtime, dir))
        local digest = require("nupp.compiler.hash").sha256
        local key = digest(
            table.concat(
                {
                    digest(assert(readFile(runtime))),
                    digest("NUPPCORE seed"),
                    digest(library),
                    "sidecar lib/shared.so",
                    digest(library),
                    "sidecar notices/test license.txt",
                    digest(notice),
                    "source ",
                    "builder ",
                    "",
                },
                "\n"
            )
        )
        local base = dir .. "/a/.nupp/core-cli/"
        assert(readFile(base .. "current") == key .. "\n", "the installed generation key changed")
        assert(readFile(base .. key .. "/notices/test license.txt") == notice, "the notice was not staged")

        local output, builtOK = cli("a", "build")
        assert(builtOK, output)
        assert(builds() == 1, ("expected one build for checkout a, got %d\n%s"):format(builds(), output))
        local built = readFile(dir .. "/a/.nupp/core-cli/current")
        assert(
            readFile(dir .. "/store/" .. built:gsub("%s+$", "") .. "/format"),
            "the generation is in the shared store"
        )
        cli("b", "select")
        assert(readFile(dir .. "/b/.nupp/core-cli/current") == built, "checkout b selects a's generation")
        assert(builds() == 1, "with no build")
        -- The default store needs the host triple only when a generation
        -- must be found or built. A selected compiler can run as it is.
        local before = readFile(dir .. "/hosts")
        local result, current = capture(("NUPP_CORE_CLI_STORE= sh '%s/b/scripts/core-cli' current 2>&1"):format(dir))
        assert(current, result)
        assert(readFile(dir .. "/hosts") == before, "checking a selected generation queried the store target")
        cli("b", "run version")
        assert(builds() == 1, "running it builds nothing")
        -- Reading the first line alone would accept a torn marker. Also
        -- accept a complete value written without a final newline.
        local key = built:gsub("%s+$", "")
        local formatPath = "b/.nupp/core-cli/" .. key .. "/format"
        local format = assert(readFile(dir .. "/" .. formatPath))
        plant("b/.nupp/core-cli/current", key .. "\nother")
        assert(not select(2, cli("b", "current")), "a second selection was ignored")
        plant("b/.nupp/core-cli/current", key)
        plant(formatPath, format .. "other\n")
        assert(not select(2, cli("b", "current")), "a second format was ignored")
        plant(formatPath, format)
        assert(select(2, cli("b", "current")), "a complete selection needs no newline")
        plant("b/.nupp/core-cli/current", built)
        os.execute("sleep 1")
        plant("b/src/a.nupp", "two\n")
        plant("b/src/removed.nupp", "gone\n")
        assert(os.execute(("git -C '%s/b' add src/removed.nupp"):format(dir)) == 0)
        assert(os.remove(dir .. "/b/src/removed.nupp"))
        plant("stage", "yes")
        local staged = cli("b", "run version")
        assert(os.remove(dir .. "/stage"))
        assert(builds() == 2, "an edit no generation was built from builds one")
        assert(
            readFile(dir .. "/b/.nupp/core-cli/current") ~= built,
            "staging a deletion discarded the build: " .. staged
        )
        assert(select(2, cli("b", "current")), "the built generation must still match after staging")
        os.execute("sleep 1")
        plant("b/src/a.nupp", "one\n")
        cli("b", "run version")
        assert(builds() == 2, "sources a generation was built from build nothing again")
        assert(readFile(dir .. "/b/.nupp/core-cli/current") == readFile(dir .. "/a/.nupp/core-cli/current"))
        for _, source in ipairs({"three\n", "four\n"}) do
            os.execute("sleep 1")
            plant("b/src/a.nupp", source)
            cli("b", "run version")
        end
        assert(builds() == 4, "each new source builds once")
        local builders = {}
        for builder in assert(readFile(dir .. "/builders")):gmatch("[^\n]+") do
            builders[#builders + 1] = builder
        end
        assert(#builders == 4 and builders[2] == builders[3] and builders[3] == builders[4], "edits share one builder")
        assert(readFile(builders[4]) == "NUPPCOREone", "the builder remains available after pruning")
        runtimeStub(dir .. "/seed", false)
        plant("seed/compiler.bundle", "NUPPCORE second seed")
        os.execute("sleep 1")
        plant("b/scripts/toolchain.pins", "STAGE0_CORE_SHA256_AARCH64_APPLE_DARWIN=second\n")
        cli("b", "run version")
        -- The new seed builds the pin's builder, and that builder the compiler,
        -- so the bundled modules are lowered by these sources' lowering.
        assert(builds() == 6, "a new pin bootstraps a builder and the generation it builds")
        local seedBuilt, afterPin = assert(readFile(dir .. "/builders")):match("([^\n]+)\n([^\n]+)\n$")
        assert(fromShell(seedBuilt) == dir .. "/seed/compiler.bundle", "the new seed builds the builder")
        assert(readFile(afterPin) == "NUPPCOREfour", "the builder is the generation the new seed built")
        os.execute("sleep 1")
        plant("b/src/a.nupp", "five\n")
        cli("b", "run version")
        assert(builds() == 7, "an edit uses the new builder")
        assert(
            assert(readFile(dir .. "/builders")):match("([^\n]+)\n$") == afterPin,
            "edits keep the builder bootstrapped by the new pin"
        )
        os.execute("sleep 1")
        assert(os.remove(dir .. "/b/src/a.nupp"))
        cli("b", "run version")
        assert(builds() == 8, "removing a source also rebuilds")
        -- A builder that bundles a source these sources deleted cannot build
        -- them: the seed builds a new builder, and that builder the compiler.
        plant("lacks", "NUPPCOREfour")
        os.execute("sleep 1")
        plant("b/src/a.nupp", "six\n")
        local recovered = cli("b", "run version")
        assert(recovered:find("building with the pinned core seed", 1, true), recovered)
        assert(not recovered:find("running the last one that did", 1, true), recovered)
        assert(builds() == 11, ("the builder fails, the seed builds and its builder builds, got %d"):format(builds()))
        local failed, fromSeed, replaced = assert(readFile(dir .. "/builders")):match("([^\n]+)\n([^\n]+)\n([^\n]+)\n$")
        assert(failed == afterPin, "the kept builder is tried first")
        assert(fromShell(fromSeed) == dir .. "/seed/compiler.bundle", "the seed builds where it cannot")
        assert(readFile(replaced) == "NUPPCOREsix", "the builder is the generation the seed built")
        os.execute("sleep 1")
        plant("b/src/a.nupp", "seven\n")
        cli("b", "run version")
        assert(builds() == 12, "an edit builds once, with the new builder")
        assert(assert(readFile(dir .. "/builders")):match("([^\n]+)\n$") == replaced, "which edits keep")
        -- A build that fails for another reason does not go to the seed.
        plant("lacks", "NUPPCOREsix")
        plant("b/scripts/core-self-build", (selfBuild:gsub("guest build: missing source", "syntax error in")), "755")
        os.execute("sleep 1")
        plant("b/src/a.nupp", "eight\n")
        local broken = cli("b", "run version")
        assert(broken:find("running the last one that did", 1, true), broken)
        assert(builds() == 13, "only the builder tried")
    end)
    require("helpers.scratchdir").remove(dir)
    assert(ok, problem)
end

-- A flipped checkout with no core compiler builds one from the pinned seed,
-- and then has that first stage build itself: what the first stage carries
-- the seed lowered, by its older sources' lowering, and the installed
-- compiler is the second stage. The first stays the builder. The build is a
-- stand-in that names its builder.
local function buildASecondStage(pinned, handoff, repair)
    coreHost()
    local dir = os.tmpname()
    os.remove(dir)

    local function plant(path, text, mode)
        assert(os.execute(("mkdir -p \"$(dirname '%s/%s')\""):format(dir, path)) == 0)
        local file = assert(io.open(dir .. "/" .. path, "wb"))
        file:write(text)
        file:close()
        if mode then
            assert(os.execute(("chmod %s '%s/%s'"):format(mode, dir, path)) == 0)
        end
    end

    local checkout = dir .. "/checkout"
    local runtime = runtimeStub(dir .. "/seed", not pinned)
    plant("seed/compiler.bundle", "NUPPCORE seed")
    plant("checkout/bin/nupp", assert(readFile(ROOT .. "/bin/nupp")), "755")
    plant("checkout/scripts/core-cli", assert(readFile(ROOT .. "/scripts/core-cli")), "755")
    plant("checkout/scripts/lock-owner", assert(readFile(ROOT .. "/scripts/lock-owner")), "755")
    plant(
        "checkout/scripts/stage0-runtime",
        "#!/bin/sh\nif [ \"$1\" = --host ]; then echo aarch64-apple-darwin; else echo core; fi\n",
        "755"
    )
    plant("checkout/scripts/toolchain.pins", pinned and "STAGE0_CORE_SHA256_AARCH64_APPLE_DARWIN=pinned\n" or "")
    plant(
        "checkout/scripts/toolchain",
        ("#!/bin/sh\n[ \"$1\" = stage0-seed ] && echo %q\n"):format(dir .. "/seed"),
        "755"
    )
    -- Each stage's bundle names the bundle that built it.
    plant(
        "checkout/scripts/core-self-build",
        table.concat(
            {
                "#!/bin/sh",
                "set -eu",
                'out=$4; mkdir -p "$out"',
                'if [ -e "$2.refuse" ]; then echo "bad catalog" > "$out/.catalog-facts-incompatible"; fi',
                'if [ ! -e "$2.omit" ]; then echo "facts" > "$out/catalog-facts"; fi',
                ('printf "%%s\\n" "$3" >> %q'):format(dir .. "/builders"),
                'printf "NUPPCORE built by %s" "$(cat "$3")" > "$out/compiler.bundle"',
                ("cp '%s' \"$out/%s\""):format(runtime, RUNTIME_FILE),
                "",
            },
            "\n"
        ),
        "755"
    )
    plant("checkout/src/a.nupp", "one\n")
    local catalog = "src/nupp/compiler/vm/corelibrary.nupp"
    plant("checkout/" .. catalog, "original operation\n")
    assert(os.execute(("git -C '%s' init -q"):format(checkout)) == 0)

    local ok, problem = pcall(function()
        local cli = checkout .. "/.nupp/core-cli"
        local environment = ("%s NUPP_CORE_CLI_STORE= NUPP_CACHE_HOME='%s/cache'"):format(NO_VM_CLI, dir)
        local seed = dir .. "/seed/compiler.bundle"
        local out
        if handoff then
            -- A seed-built compiler may be missing a new operation. Let it
            -- build its replacement without ever selecting it for programs.
            plant("seed/.catalog-facts-incompatible", "old catalog")
            local command = (
                "%s sh '%s/scripts/core-cli' build-from '%s' '%s' 2>&1"
            ):format(environment, checkout, runtime, seed)
            plant("seed/" .. RUNTIME_FILE .. ".refuse", "1")
            local refused, success = capture(command)
            assert(not success and refused:find("bad catalog", 1, true), refused)
            assert(readFile(cli .. "/current") == nil, "an incompatible compiler was selected")
            assert(os.remove(runtime .. ".refuse"))
            plant("seed/" .. RUNTIME_FILE .. ".omit", "1")
            local missing, installed = capture(command)
            assert(not installed and missing:find("missing catalog facts", 1, true), missing)
            assert(readFile(cli .. "/current") == nil, "a compiler without facts was selected")
            assert(os.remove(runtime .. ".omit"))
            local result, accepted = capture(command)
            assert(accepted, result)
            local generation = cli .. "/" .. assert(readFile(cli .. "/current")):match("%x+")
            assert(readFile(generation .. "/compiler.bundle") == "NUPPCORE built by NUPPCORE seed")
            local digest = require("nupp.compiler.hash").sha256
            assert(readFile(generation .. "/builder") == "core " .. digest(readFile(runtime) .. readFile(seed)) .. "\n")
            local _, count = assert(readFile(dir .. "/builders")):gsub("\n", "")
            assert(count == 3, "each handoff builds exactly one stage")

            return
        end
        if repair then
            plant("seed/runtime.refuse", "1")
            local command = ("%s NUPP_CORE_AUTO_REBUILD=1 sh '%s/bin/nupp' version 2>&1"):format(environment, checkout)
            local result, success = capture(command)
            assert(success and result:find("rebuilding with the new compiler", 1, true), result)
            local _, kept = assert(readFile(cli .. "/builder")):match("^(%S+) (%x+)\n$")
            local selected = assert(readFile(cli .. "/current")):match("%x+")
            assert(selected ~= kept, "the incompatible producer must never be selected")
            local repairPath = assert(readFile(dir .. "/builders")):match("([^\n]+)\n$")
            local expected = cli .. "/" .. kept .. "/compiler.bundle"
            assert(fromShell(repairPath) == expected, "the repair must write pieces under its installed identity")
            plant("checkout/src/a.nupp", "two\n")
            assert(os.remove(cli .. "/stamp"))
            local changed, built = capture(command)
            assert(built, changed)
            local calls = assert(readFile(dir .. "/builders"))
            local _, count = calls:gsub("\n", "")
            assert(count == 3 and calls:match("([^\n]+)\n$") == repairPath, "the next edit must reuse that producer")
            return
        end
        if pinned then
            out = capture(("%s sh '%s/bin/nupp' version 2>&1"):format(environment, checkout))
            assert(out:find("building one from the pinned core seed", 1, true), out)
            assert(out:find("building the core compiler again with itself", 1, true), out)
        else
            local installed, success = capture(
                ("%s sh '%s/scripts/core-cli' install '%s' '%s' 2>&1"):format(environment, checkout, runtime, seed)
            )
            assert(success, installed)
            local selected = assert(readFile(cli .. "/current")):match("%x+")
            seed = cli .. "/" .. selected .. "/compiler.bundle"
            out, success = capture(
                ("%s NUPP_CORE_SECOND_STAGE=1 sh '%s/scripts/core-cli' build 2>&1"):format(environment, checkout)
            )
            assert(success and out:find("building it again with itself", 1, true), out)
        end
        local builders = {}
        for builder in assert(readFile(dir .. "/builders")):gmatch("[^\n]+") do
            builders[#builders + 1] = builder
        end
        assert(#builders == 2, "the seed and the first stage each build once")
        assert(fromShell(builders[1]) == fromShell(seed), "the seed builds the first stage")
        assert(readFile(builders[2]) == "NUPPCORE built by NUPPCORE seed", "the first stage builds the second")
        local selected = assert(readFile(cli .. "/current")):match("%x+")
        assert(
            readFile(
                cli .. "/" .. selected .. "/compiler.bundle"
            ) == "NUPPCORE built by NUPPCORE built by NUPPCORE seed",
            "the second stage is installed"
        )
        if pinned then
            local _, kept = assert(readFile(cli .. "/builder")):match("^(%S+) (%x+)\n$")
            assert(
                readFile(cli .. "/" .. kept .. "/compiler.bundle") == "NUPPCORE built by NUPPCORE seed",
                "the first stage is the builder"
            )
            local other = dir .. "/other"
            assert(
                os.execute(
                    (
                        "mkdir -p '%s' && cp -R '%s/bin' '%s/scripts' '%s/src' '%s/'"
                    ):format(other, checkout, checkout, checkout, other)
                ) == 0
            )
            assert(os.execute(("git -C '%s' init -q"):format(other)) == 0)
            plant("other/src/a.nupp", "private edit\n")
            local command = ("%s sh '%s/bin/nupp' version 2>&1"):format(environment, other)
            local changed, okay = capture(command)
            assert(okay and changed:find("with the stored builder", 1, true), changed)
            local repeated, again = capture(command)
            assert(again, repeated)
            local calls = assert(readFile(dir .. "/builders"))
            local _, count = calls:gsub("\n", "")
            assert(count == 3, "a new checkout with an edit builds once, then runs without rebuilding")
            assert(readFile(fromShell(assert(calls:match("([^\n]+)\n$")))) == readFile(builders[2]))

            -- An exact hit selects the second stage alone. On the next edit,
            -- recover its original producer to reuse the checked pieces.
            assert(os.rename(other .. "/.nupp", dir .. "/previous"))
            plant("other/src/a.nupp", "one\n")
            local selectedAgain, reused = capture(command)
            assert(reused, selectedAgain)
            assert(readFile(other .. "/.nupp/core-cli/current") == selected .. "\n", "reuse the second stage")
            assert(readFile(dir .. "/builders") == calls, "a warm selection builds nothing")
            plant("other/src/a.nupp", "after warm selection\n")
            local edited, rebuilt = capture(
                ("%s NUPP_CORE_AUTO_REBUILD=1 sh '%s/scripts/core-cli' build 2>&1"):format(environment, other)
            )
            assert(rebuilt, edited)
            local latest = assert(readFile(dir .. "/builders")):match("([^\n]+)\n$")
            assert(readFile(fromShell(assert(latest))) == readFile(builders[2]), "reuse the first stage after an edit")

            -- Sibling branches can add library calls while keeping the same seed.
            -- A new checkout must skip the incompatible builder, and publishing
            -- the new one must leave the original branch's builder available.
            assert(os.rename(other .. "/.nupp", dir .. "/old-contract"))
            plant("other/" .. catalog, "additional operation\n")
            local different, created = capture(command)
            assert(created and not different:find("with the stored builder", 1, true), different)
            assert(os.rename(other .. "/.nupp", dir .. "/new-contract"))
            plant("other/" .. catalog, "original operation\n")
            plant("other/src/a.nupp", "original operations, another edit\n")
            local previous, restored = capture(command)
            assert(restored and previous:find("with the stored builder", 1, true), previous)
            local reusedBuilder = assert(readFile(dir .. "/builders")):match("([^\n]+)\n$")
            assert(fromShell(assert(reusedBuilder)) == other .. "/.nupp/core-cli/" .. kept .. "/compiler.bundle")

            -- Even a valid builder for the same seed must match the
            -- generation's recorded producer before the checkout uses it.
            assert(os.rename(other .. "/.nupp", dir .. "/edited"))
            plant("other/src/a.nupp", "one\n")
            local warm, found = capture(command)
            assert(found, warm)
            plant("other/.nupp/core-cli/" .. selected .. "/builder", "core stale\n")
            plant("other/src/a.nupp", "another edit\n")
            local fallback, built = capture(("%s sh '%s/scripts/core-cli' build 2>&1"):format(environment, other))
            assert(built, fallback)
            local last = assert(readFile(dir .. "/builders")):match("([^\n]+)\n$")
            assert(
                fromShell(assert(last)) == other .. "/.nupp/core-cli/" .. selected .. "/compiler.bundle",
                "use the selected generation if its producer does not match"
            )

        else
            assert(readFile(cli .. "/builder") == nil, "an unpinned install has no pinned builder")
        end
    end)
    require("helpers.scratchdir").remove(dir)
    assert(ok, problem)
end

function M.aCoreSeedArchiveWithAnotherDigestIsRefused()
    local dir, seed, install = packagedSeed()
    local out = install(seed.archive, string.rep("0", 64))
    assert(out:find("refusing to unpack it", 1, true), out)
    assert(readFile(dir .. "/toolchain/core-seed/" .. string.rep("0", 64) .. "/runtime") == nil)
    require("helpers.scratchdir").remove(dir)
end

function M.aCoreSeedArchiveWithAnUnnamedEntryIsRefused()
    local dir, _, install, repacked = packagedSeed()
    local archive, digest = repacked(function(unpacked)
        local file = assert(io.open(unpacked .. "/extra", "wb"))
        file:write("not in the seed\n")
        file:close()
    end)
    local out = install(archive, digest)
    assert(out:find("holds unexpected entries", 1, true), out)
    require("helpers.scratchdir").remove(dir)
end

function M.aCoreSeedItsManifestDoesNotDescribeIsRefused()
    local dir, _, install, repacked = packagedSeed()
    local archive, digest = repacked(function(unpacked)
        local file = assert(io.open(unpacked .. "/compiler.bundle", "ab"))
        file:write("changed after packaging")
        file:close()
    end)
    local out = install(archive, digest)
    assert(out:find("not the ones its manifest names", 1, true), out)
    require("helpers.scratchdir").remove(dir)
end

-- Once the pins list a host in STAGE0_CORE_HOSTS, its stage zero is the core
-- seed, and the VM seed is not fetched in its place.
function M.aFlippedHostsStageZeroIsNeverTheVmSeed()
    coreHost()
    local dir, plant, env = stageZeroTree()
    local host = capture(("sh '%s/scripts/stage0-runtime' --host"):format(dir)):match("^(%S+)")
    local pins = assert(readFile(dir .. "/scripts/toolchain.pins"))
    -- With its core seed unpinned, a flipped host must fail rather than fall
    -- back to the VM seed.
    pins = pins:gsub("\nSTAGE0_CORE_HOSTS=[^\n]*", "\nSTAGE0_CORE_HOSTS=" .. host)
    pins = pins:gsub("\n(STAGE0_CORE_URL_[%w_]+)=[^\n]*", "\n%1=")
    pins = pins:gsub("\n(STAGE0_CORE_SHA256_[%w_]+)=[^\n]*", "\n%1=")
    plant("scripts/toolchain.pins", pins)
    local out, ok = capture(("%s '%s/scripts/toolchain' stage0-seed 2>&1"):format(env, dir))
    assert(not ok, "a flipped host with no core seed pinned found a stage zero: " .. out)
    assert(out:find("no core seed is pinned", 1, true), out)
    require("helpers.scratchdir").remove(dir)
end

function M.anExternalBuilderOnlySelectsACompatibleResult()
    buildASecondStage(true, true)
end

function M.aRepairKeepsPiecesUnderTheNextEditsBuilder()
    buildASecondStage(true, false, true)
end

function M.aColdCoreBootstrapBuildsASecondStage()
    buildASecondStage(true)
end

function M.anInstalledCoreBuildsARequestedSecondStageWithoutAPin()
    buildASecondStage(false)
end

return M
