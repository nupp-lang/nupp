-- The checkout launcher and the retired VM selection it refuses.
local HERE = assert(debug.getinfo(1, "S").source:match("^@(.*)[/\\]"))
if not HERE:match("^/") then
    local p = assert(io.popen("pwd"))
    HERE = p:read("*l") .. "/" .. HERE
    p:close()
end
local ROOT = HERE .. "/.."

local M = {}

-- Planted trees are their own git repositories. The person's global git
-- configuration must not reach them: an excludes file that ignores bin/ made
-- `git add bin` fail in these cases on one machine.
local GIT_ISOLATED = "export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null && "

local function capture(command)
    local p = assert(io.popen(command))
    local out = p:read("*a")
    p:close()
    return out
end

local function readFile(path)
    local file = io.open(path, "rb")
    if not file then
        return nil
    end
    local text = file:read("*a")
    file:close()

    return text
end

local function plantedTree()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute(("mkdir -p '%s/bin' '%s/src' '%s/templates' '%s/.nupp/vm-cli'"):format(dir, dir, dir, dir)) == 0)
    assert(os.execute(("cp '%s/bin/nupp' '%s/bin/nupp'"):format(ROOT, dir)) == 0)
    assert(os.execute(("cp -R '%s/scripts' '%s/scripts'"):format(ROOT, dir)) == 0)

    local function plant(path, text)
        local file = assert(io.open(dir .. "/" .. path, "wb"))
        file:write(text)
        file:close()
    end

    plant("scripts/vm-cli", "#!/bin/sh\nprintf 'retired VM builder ran\\n' > builds.log\nexit 1\n")
    assert(os.execute(("chmod +x '%s/scripts/vm-cli'"):format(dir)) == 0)
    plant("src/compiler.nupp", "-- a compiler source\n")
    plant(".nupp/vm-cli/current", "retired-generation\n")
    assert(
        os.execute(
            ("touch -t 202001010000 '%s/src/compiler.nupp' '%s/templates' '%s'/scripts/*"):format(dir, dir, dir)
        ) == 0
    )

    return dir, plant
end

local function remove(dir)
    os.execute("rm -rf '" .. dir .. "'")
end

-- A C runtime stand-in that identifies the seed or generation that ran, and
-- emits a test compiler and generated source through the real self-build script.
local CORE_RUNTIME = [=[
#!/bin/sh
if [ "${1:-}" = --catalog-runtime ]; then exit 0; fi
if [ "$#" -lt 3 ]; then
    echo 'nupp-core: usage: nupp-core BUNDLE INPUT OUTPUT [ARGUMENT...]' >&2
    exit 1
fi
root=$NUPP_COMPILER_ROOT
bundle=$1
shift 3
case "$1" in
    __core-compiler)
        printf '%s\n' "$(tail -c 4 "$bundle")" >> "$root/corebuilds.log"
        printf '%s\n' "${NUPP_CORE_DISCOVERY_PROBE-default}" >> "$root/corebuildmodes.log"
        case "$bundle" in
            */.contract-builder.*/compiler.bundle)
                cat "$root/.nupp/core-cli/current" > "$root/selected-during-repair"
                ;;
        esac
        [ ! -f "$root/fail-build" ] || exit 1
        count=$(wc -l < "$root/corebuilds.log" | tr -d ' ')
        if [ -f "$root/keep-compiler" ]; then
            cp "$bundle" "$2/compiler.bundle"
        elif [ -f "$root/emit-compiler" ]; then
            cp "$root/emit-compiler" "$2/compiler.bundle"
        else
            { printf 'NUPPCORE'; head -c 64 /dev/zero; printf 'cg%02d' "$count"; } > "$2/compiler.bundle"
        fi
        if [ -f "$root/runtime-sidecar" ]; then
            mkdir -p "$2/lib"
            cp "$root/runtime-sidecar" "$2/lib/source"
        fi
        ;;
    __core-c)
        printf 'generated runtime\n' > "$2/runtime.c"
        if [ -f "$root/catalog-mismatch-builder" ]; then
            mismatch=$(cat "$root/catalog-mismatch-builder")
            if [ "$mismatch" = always ] || [ "$mismatch" = "$(tail -c 4 "$bundle")" ]; then
                printf 'incompatible\n' > "$NUPP_CORE_RUNTIME_FACTS"
            else
                printf 'compatible\n' > "$NUPP_CORE_RUNTIME_FACTS"
            fi
        fi
        ;;
    run)
        cp "$3" "$4"
        if [ "$(cat "$3")" = incompatible ]; then
            printf 'emitted catalog facts have the old contract\n' > "$5"
        fi
        ;;
    *) printf 'CORE %s %s\n' "$(tail -c 4 "$bundle")" "$*" ;;
esac
]=]

local function coreTree()
    local dir, plant = plantedTree()
    assert(os.execute(("mkdir -p '%s/seed'"):format(dir)) == 0)
    plant("seed/runtime", CORE_RUNTIME)
    plant("seed/compiler.bundle", "NUPPCORE" .. string.rep("\0", 64) .. "seed")
    plant("scripts/host-machine", "#!/bin/sh\nprintf '%s\\n' Linux:x86_64\n")
    plant("scripts/toolchain.pins", "\nSTAGE0_CORE_SHA256_X86_64_UNKNOWN_LINUX_GNU=local-seed\n")
    plant(
        "scripts/toolchain",
        [=[
#!/bin/sh
root=$(cd "$(dirname "$0")/.." && pwd)
case "$1" in
    stage0-seed)
        if [ -f "$root/seed/compiler.bundle" ]; then
            printf '%s\n' "$root/seed"
        else
            echo 'no core seed is pinned' >&2
            exit 1
        fi
        ;;
    *) exit 1 ;;
esac
]=]
    )
    plant(
        "scripts/core-bridge",
        [=[
#!/bin/sh
set -eu
source=${1#--c-runtime=}
test -s "$source/runtime.c"
root=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$NUPP_CORE_BRIDGE_DIR"
cp "$root/seed/runtime" "$NUPP_CORE_BRIDGE_DIR/nupp-core"
printf '%s\n' "$NUPP_CORE_BRIDGE_DIR"
]=]
    )
    assert(os.execute(("chmod 755 '%s/seed/runtime'"):format(dir)) == 0)
    assert(os.execute(("cd '%s' && " .. GIT_ISOLATED .. "git init -q && git add bin scripts src"):format(dir)) == 0)

    return dir, plant
end

-- Each fixture asks about a cold checkout. Its concurrent callers still
-- share the store inside that checkout.
local ENV = 'NUPP_CORE_CLI_STORE="$PWD/.nupp/core-store" '
    .. "NUPP_VM_CLI_IMAGE= NUPP_VM_BINARY= NUPP_RUNTIME= NUPP_CORE_AUTO_REBUILD=1 NUPP_CORE_SECOND_STAGE=0"

local function ran(dir, command, env)
    return capture(
        ("cd '%s' && %s %s ./bin/nupp %s 2>&1; printf 'exit=%%d\\n' $?"):format(dir, ENV, env or "", command)
    )
end

function M.aFreshX64CheckoutBuildsTwiceFromTheCoreSeed()
    local dir = coreTree()
    assert(capture(("cd '%s' && sh scripts/stage0-runtime"):format(dir)) == "core\n")
    local out = ran(dir, "check src", "env -u NUPP_CORE_DISCOVERY_PROBE")
    assert(out:find("CORE cg02 check src", 1, true) and out:find("exit=0", 1, true), out)
    assert(readFile(dir .. "/corebuilds.log") == "seed\ncg01\n")
    assert(readFile(dir .. "/corebuildmodes.log") == "default\nretain\n")
    assert(ran(dir, "version"):find("CORE cg02 version", 1, true))
    assert(readFile(dir .. "/corebuilds.log") == "seed\ncg01\n")
    assert(readFile(dir .. "/builds.log") == nil, "the VM builder ran")
    remove(dir)
end

function M.aMissingCoreSeedDoesNotFallBackToTheVm()
    local dir = coreTree()
    assert(os.remove(dir .. "/seed/compiler.bundle"))
    local out = ran(dir, "check")
    assert(out:find("no core seed is pinned", 1, true) and out:find("exit=1", 1, true), out)
    assert(not out:find("RAN", 1, true) and readFile(dir .. "/builds.log") == nil, out)
    remove(dir)
end

function M.oldRuntimeSelectionsAreRefused()
    local dir = coreTree()
    for _, setting in ipairs({"NUPP_VM_CLI_IMAGE=some.image", "NUPP_RUNTIME=vm", "NUPP_RUNTIME=luajit"}) do
        local out = ran(dir, "check", setting)
        assert(out:find("this host runs on the native core", 1, true) and out:find("exit=1", 1, true), out)
    end
    assert(readFile(dir .. "/corebuilds.log") == nil and readFile(dir .. "/builds.log") == nil)
    remove(dir)
end

function M.aFailedRebuildKeepsThePreviousCoreGeneration()
    local dir, plant = coreTree()
    assert(ran(dir, "check"):find("CORE cg02 check", 1, true))
    plant("src/compiler.nupp", "-- changed compiler source\n")
    plant("fail-build", "")
    assert(os.execute(("touch -t 202001010000 '%s/.nupp/core-cli/stamp'"):format(dir)) == 0)
    local out = ran(dir, "check")
    assert(out:find("the core compiler did not build", 1, true), out)
    assert(out:find("CORE cg02 check", 1, true) and out:find("exit=0", 1, true), out)
    assert(readFile(dir .. "/corebuilds.log") == "seed\ncg01\ncg01\n")
    remove(dir)
end

function M.aRebuildOnlyRepeatsWhenCompilerOutputChanges()
    local dir, plant = coreTree()
    assert(ran(dir, "check"):find("CORE cg02 check", 1, true))
    assert(os.execute(("mkdir -p '%s/src/nupp/core'"):format(dir)) == 0)

    local function rebuild(source)
        plant("src/nupp/core/lowering.nupp", source)
        assert(os.execute(("touch -t 202001010000 '%s/.nupp/core-cli/stamp'"):format(dir)) == 0)
        local out = ran(dir, "check", "NUPP_CORE_SECOND_STAGE=1")
        assert(out:find("CORE cg01 check", 1, true) and out:find("exit=0", 1, true), out)
    end

    plant("keep-compiler", "")
    rebuild("-- A change that preserves both outputs\n")
    assert(readFile(dir .. "/corebuilds.log") == "seed\ncg01\ncg01\n")
    plant("runtime-sidecar", "A changed library")
    rebuild("-- A change that adds a runtime file\n")
    assert(readFile(dir .. "/corebuilds.log") == "seed\ncg01\ncg01\ncg01\ncg01\n")
    remove(dir)
end

function M.aCatalogContractChangeRepairsThePrivateBuildAutomatically()
    local dir, plant = coreTree()
    assert(ran(dir, "check"):find("CORE cg02 check", 1, true))
    local selected = assert(readFile(dir .. "/.nupp/core-cli/current"))
    plant("catalog-mismatch-builder", "cg01")
    plant("src/compiler.nupp", "-- Changed catalog contract\n")
    assert(os.execute(("touch -t 202001010000 '%s/.nupp/core-cli/stamp'"):format(dir)) == 0)
    local out = ran(dir, "check")
    assert(out:find("CORE cg04 check", 1, true) and out:find("exit=0", 1, true), out)
    assert(readFile(dir .. "/selected-during-repair") == selected)
    assert(readFile(dir .. "/corebuilds.log") == "seed\ncg01\ncg01\ncg03\n")

    -- The private compiler made the repair's pieces, so it builds the next edit.
    plant("src/compiler.nupp", "-- Changed private body\n")
    assert(os.execute(("touch -t 202001010000 '%s/.nupp/core-cli/stamp'"):format(dir)) == 0)
    out = ran(dir, "check")
    assert(out:find("CORE cg05 check", 1, true) and out:find("exit=0", 1, true), out)
    assert(readFile(dir .. "/corebuilds.log") == "seed\ncg01\ncg01\ncg03\ncg03\n")
    remove(dir)
end

function M.aCatalogContractRepairFailureKeepsThePreviousCoreGeneration()
    local dir, plant = coreTree()
    assert(ran(dir, "check"):find("CORE cg02 check", 1, true))
    local selected = assert(readFile(dir .. "/.nupp/core-cli/current"))
    plant("catalog-mismatch-builder", "always")
    plant("src/compiler.nupp", "-- Changed catalog contract\n")
    assert(os.execute(("touch -t 202001010000 '%s/.nupp/core-cli/stamp'"):format(dir)) == 0)
    local out = ran(dir, "check")
    assert(out:find("the core compiler did not build", 1, true), out)
    assert(out:find("CORE cg02 check", 1, true) and out:find("exit=0", 1, true), out)
    assert(readFile(dir .. "/selected-during-repair") == selected)
    assert(readFile(dir .. "/.nupp/core-cli/current") == selected)
    assert(readFile(dir .. "/corebuilds.log") == "seed\ncg01\ncg01\ncg03\n")
    remove(dir)
end

-- A lowering change whose compiler is the second stage its builder already
-- built, file for file, is that image, and so is the next edit's. One that
-- changes the compiler still builds again with itself.
function M.aRebuildMatchingTheBuildersSecondStageBuildsOnce()
    local dir, plant = coreTree()
    assert(ran(dir, "check"):find("CORE cg02 check", 1, true))
    assert(os.execute(("mkdir -p '%s/src/nupp/core'"):format(dir)) == 0)
    plant("emit-compiler", "NUPPCORE" .. string.rep("\0", 64) .. "cg02")

    local function rebuild(source, expected)
        plant("src/nupp/core/lowering.nupp", source)
        assert(os.execute(("touch -t 202001010000 '%s/.nupp/core-cli/stamp'"):format(dir)) == 0)
        local out = ran(dir, "check", "NUPP_CORE_SECOND_STAGE=1")
        assert(out:find("CORE " .. expected .. " check", 1, true) and out:find("exit=0", 1, true), out)
    end

    rebuild("-- A module the compiler does not reach\n", "cg02")
    assert(readFile(dir .. "/corebuilds.log") == "seed\ncg01\ncg01\n")
    rebuild("-- Another edit to it\n", "cg02")
    assert(readFile(dir .. "/corebuilds.log") == "seed\ncg01\ncg01\ncg01\n")
    os.remove(dir .. "/emit-compiler")
    rebuild("-- A change to the compiler\n", "cg06")
    assert(readFile(dir .. "/corebuilds.log") == "seed\ncg01\ncg01\ncg01\ncg01\ncg05\n")
    remove(dir)
end

function M.concurrentColdCommandsShareOneCoreBuild()
    local dir = coreTree()
    local command = (
        "cd '%s' && export %s && { ./bin/nupp version > first.log 2>&1 & "
        .. "./bin/nupp version > second.log 2>&1 & wait; }"
    ):format(dir, ENV)
    assert(os.execute(command) == 0)
    for _, logfile in ipairs({"first.log", "second.log"}) do
        local output = assert(readFile(dir .. "/" .. logfile))
        assert(output:find("CORE cg02 version", 1, true), output)
    end
    assert(readFile(dir .. "/corebuilds.log") == "seed\ncg01\n")
    remove(dir)
end

return M
