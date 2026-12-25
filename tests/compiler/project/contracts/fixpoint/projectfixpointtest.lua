local fixture = require("helpers.projectfixture")
local testAssert = fixture.testAssert
local project = fixture.project
local process = fixture.process
local buildPlatform = fixture.buildPlatform
local write = fixture.write
local read = fixture.read
local tempProject = fixture.tempProject
local remove = fixture.remove

local hostSystem = require("helpers.projectfixture").hostSystem
local compiledRuntimeSources = require("helpers.projectfixture").compiledRuntimeSources

local M = {}

function M.binaryFixpointReadsThePlatformNamedHostOutput()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[return {include = {"src"}, build = {targets = {dist = {
   kind = "binary", stub = "nupp", output = "out/app", entries = {"main"},
}}}, selfHost = {binary = "dist"}}]],
        ["src/main.nupp"] = "return 1\n",
    })
    local output = dir .. "/out/app.exe"
    local packager = require("nupp.tools.build.package")
    local oldBinary, oldSuffix = packager.coreBinary, buildPlatform.hostExecutableSuffix
    local oldRun, oldCapture = process.run, process.capture
    buildPlatform.hostExecutableSuffix = function()
        return ".exe"
    end
    packager.coreBinary = function(_, _, _, _, path)
        testAssert.eq(path, output, "the build uses the Windows executable suffix")
        write(path, "same stamped bytes")
        return {[path] = true}, "", path, {}, {}
    end
    process.capture = function(argv)
        testAssert.eq(argv[1], "chmod")
        testAssert.eq(argv[3], output .. ".stage1")
        return 0, ""
    end
    process.run = function(argv)
        testAssert.eq(argv[1], output .. ".stage1", "fixpoint executes the platform-named stage")
        write(output, "same stamped bytes")
        return 0
    end
    local ok, status = pcall(project.binaryFixpoint, dir, {result = {}})
    packager.coreBinary, buildPlatform.hostExecutableSuffix = oldBinary, oldSuffix
    process.run, process.capture = oldRun, oldCapture
    remove(dir)
    assert(ok, status)
    testAssert.eq(status, 0, "the Windows executable suffix is shared with the build")
end

-- The core fixpoint (`nupp.tools.vm.fixpoint.runCore`) over a stand-in for the
-- core: a runtime that answers as the C bridge does when it is given nothing to
-- run, and otherwise "compiles" by copying the compiler it runs and writing a
-- runtime output beside it. `mode` decides that output: "same" writes the same
-- bytes every stage and "differ" writes the stage's count.
local corefixpoint = require("nupp.tools.vm.fixpoint")
local BUNDLE = "NUPPCORE" .. string.rep("\0", 64) .. "a compiler"

local function coreFixture(mode)
    local dir = tempProject({})
    local runtime = dir .. "/nupp-core"
    write(
        runtime,
        table.concat(
            {
                "#!/bin/sh",
                'if [ "$#" -lt 3 ]; then',
                "    echo 'nupp-core: usage: nupp-core BUNDLE INPUT OUTPUT [ARGUMENT...]' >&2",
                "    exit 1",
                "fi",
                "out=$4",
                'mkdir -p "$out/runtime"',
                'cp "$1" "$out/compiler.bundle"',
                (
                    "count=$(cat '%s/count' 2>/dev/null || echo 0); count=$((count + 1)); echo $count > '%s/count'"
                ):format(dir, dir),
                ("mode=%s"):format(mode),
                'if [ "$mode" = differ ]; then',
                '    printf "runtime %s\\n" "$count" > "$out/runtime/core.o"',
                "else",
                '    printf "runtime\\n" > "$out/runtime/core.o"',
                "fi",
                "",
            },
            "\n"
        )
    )
    assert(os.execute(("chmod 755 '%s'"):format(runtime)))
    local recipe = {
        seedRuntime = "core",
        compiler = "compiler.bundle",
        runtime = runtime,
        seed = function(directory)
            write(directory .. "/compiler.bundle", BUNDLE)
            return nil
        end,
        command = function(core, compiler, directory)
            return {core, compiler, "/dev/null", "/dev/null", directory}
        end,
    }

    return dir, recipe
end

local function quiet()
end

-- The stand-in core is a shell script and the seeds are POSIX paths printed by
-- `echo`. The core fixpoint starts on ARM64 hosts; Windows has no core yet.
local noCore = hostSystem == "windows"

function M.coreFixpointAgreesOverEveryStageArtifact()
    if noCore then
        return
    end
    local dir, recipe = coreFixture("same")
    local found = corefixpoint.runCore(dir, dir .. "/out", quiet, recipe)
    local ok, problem = pcall(function()
        testAssert.eq(found.reason, nil, "stages two and three agree")
        assert(found.ok, "the fixpoint holds")
        testAssert.eq(found.image, dir .. "/out/stage3/compiler.bundle", "stage three's compiler is kept")
        testAssert.eq(#found.stages, 3, "every stage is recorded")
        testAssert.eq(found.fixedAt, 3, "stage one differs, so stage three decides")
        testAssert.eq(found.stages[1].runtime, "core", "stage one ran on the pinned seed")
        testAssert.eq(found.stages[2].runtime, "core", "stage two ran on the core")
        testAssert.eq(found.stages[3].runtime, "core", "stage three ran on the core")
        assert(found.stages[3].files["runtime/core.o"], "the runtime output is recorded")
    end)
    remove(dir)
    assert(ok, problem)
end

-- Stage two that rebuilt stage one byte for byte is a fixed point already;
-- stage three is not run, and the result says where it was reached.
function M.coreFixpointStopsWhenStageTwoRebuildsStageOne()
    if noCore then
        return
    end
    local dir, recipe = coreFixture("same")
    recipe.seed = function(directory)
        write(directory .. "/compiler.bundle", BUNDLE)
        write(directory .. "/runtime/core.o", "runtime\n")
        return nil
    end
    local lines = {}
    local found = corefixpoint.runCore(
        dir,
        dir .. "/out",
        function(line)
            lines[#lines + 1] = line
        end,
        recipe
    )
    local third = io.open(dir .. "/out/stage3/compiler.bundle", "rb")
    if third then
        third:close()
    end
    remove(dir)
    testAssert.eq(found.reason, nil, "the fixpoint holds")
    assert(found.ok, "stage two rebuilt stage one")
    testAssert.eq(found.fixedAt, 2, "reached at stage two")
    testAssert.eq(#found.stages, 2, "stage three is not run")
    assert(third == nil, "nothing built stage three")
    testAssert.eq(found.image, dir .. "/out/stage2/compiler.bundle", "stage two's compiler is kept")
    assert(lines[#lines]:find("stage 2 rebuilt stage 1", 1, true), "the output says why: " .. tostring(lines[#lines]))
end

-- The negative control: the compilers agree byte for byte, and only what the
-- build emitted beside them differs. The fixpoint fails and names it.
function M.fixpointFailsWhenOnlyARuntimeOutputDiffers()
    if noCore then
        return
    end
    local dir, recipe = coreFixture("differ")
    local found = corefixpoint.runCore(dir, dir .. "/out", quiet, recipe)
    local same = read(dir .. "/out/stage2/compiler.bundle") == read(dir .. "/out/stage3/compiler.bundle")
    remove(dir)
    assert(same, "the stages' compilers are identical")
    assert(not found.ok, "a differing runtime output fails the fixpoint")
    testAssert.eq(found.reason, "stages two and three differ at runtime/core.o", "the runtime artifact is named")
end

function M.coreFixpointRefusesARuntimeThatIsNotTheCore()
    local dir, recipe = coreFixture("same")
    recipe.runtime = "/bin/echo"
    local found = corefixpoint.runCore(dir, dir .. "/out", quiet, recipe)
    remove(dir)
    assert(not found.ok, "a runtime that is not the C bridge is refused")
    assert(tostring(found.reason):find("would not run on the core", 1, true), tostring(found.reason))
end

-- The compiler's own recipe builds every stage with scripts/core-self-build,
-- whose switch names the command that emits the compiler as a core bundle.
function M.compilerRecipeBuildsWithTheSelfBuildSwitch()
    local root = require("helpers.paths").absoluteTests .. "/.."
    local dir = tempProject({["manifest.json"] = '{\n  "format": "nupp-core-seed-1",\n}\n'})
    local recipe = corefixpoint.compilerRecipe(root, dir, "/bin/echo")
    remove(dir)
    testAssert.eq(recipe.seedRuntime, "core", "the seed's runtime is read from its manifest")
    testAssert.eq(recipe.ready(), nil, "the switch is set")
    local command = recipe.command("/core", "/compiler.bundle", "/stage")
    testAssert.eq(command[1], "sh", "a stage runs through the script")
    assert(command[2]:match("/scripts/core%-self%-build$"), tostring(command[2]))
    testAssert.eq(
        table.concat(command, " ", 3),
        "core /core /compiler.bundle /stage",
        "a stage runs the previous compiler on the core"
    )
end

-- scripts/core-self-build runs the compiler on the core with the switch's
-- arguments, and names that pair for the child compilers it starts.
local function coreSelfBuild(legacy)
    if package.config:sub(1, 1) == "\\" then
        return
    end
    local root = require("helpers.paths").absoluteTests .. "/.."
    local dir = tempProject({
        ["scripts/core-self-build"] = assert(read(root .. "/scripts/core-self-build")),
        ["scripts/available-memory"] = "printf \"7168\\n\"\n",
        [
            "scripts/core-bridge"
        ] = [[
set -eu
source=${1#--c-runtime=}
test -s "$source/generated.c"
mkdir -p "$NUPP_CORE_BRIDGE_DIR"
cp "$NUPP_CORE_RUNTIME" "$NUPP_CORE_BRIDGE_DIR/nupp-core"
printf '%s\n' "$NUPP_CORE_BRIDGE_DIR"
]],
    })
    if legacy then
        write(dir .. "/nupp.lua", "return {}")
        write(
            dir .. "/vm/prelude/namespaces.nupp",
            [[@!internal
module nupp.prelude
local record Namespaces
    nupp: {}
    types: {}
    own: {}
end
local types = Namespaces.types
export = Namespaces
]]
        )
        write(
            dir .. "/vm/prelude/libraries.nupp",
            "module nupp.libraries\nlocal record Libraries\n    os: {}\nend\nexport = Libraries\n"
        )
        write(
            dir .. "/vm/prelude/globals.nupp",
            [[module nupp.globals
local record FileCleanup
    close: function(): nil
end
local __nuppCloseFile = FileCleanup.close
local record Globals
    print: function(): nil
    @readonly table: {}
end
export = Globals
]]
        )
        for _, name in ipairs({"atomic", "frames", "intrinsics", "os", "program", "slots"}) do
            write(
                dir .. "/src/nupp/runtime/vm/" .. name .. ".nupp",
                "module nupp.runtime.vm." .. name .. "\nlocal record Native end\nexport = Native\n"
            )
        end
    end
    local runtime = dir .. "/nupp-core"
    write(
        runtime,
        table.concat(
            {
                "#!/bin/sh",
                'if [ "$1" = --catalog-runtime ]; then exit 0; fi',
                'test "$NUPP_CORE_CATALOG" = 1 || exit 1',
                'test "$NUPP_CORE_BUILD_JOBS:$NUPP_NATIVE_JOBS" = 2:1 || exit 1',
                (
                    'if [ "$4" = __core-vm-bindings ] || [ "$4" = __core-prelude-bindings ]; then exit %d; fi'
                ):format(legacy and 1 or 0),
                'if [ "$4" = __core-c ]; then',
                '    if [ -f "$NUPP_COMPILER_ROOT/src/nupp/runtime/vm/os.d.nupp" ]; then',
                '        grep -q "^return Native$" "$NUPP_COMPILER_ROOT/src/nupp/runtime/vm/os.d.nupp" || exit 1',
                '        echo checked > "$NUPP_CORE_RUNTIME_FACTS"',
                '        exit 0',
                '    fi',
                legacy and '    test "$1" = "$NUPP_CORE_COMPILER" && test -s "$1" || exit 1'
                or '    test ! -e "$1" || exit 1',
                '    printf "generated runtime\\n" > "$5/generated.c"',
                '    exit 0',
                'fi',
                'test "$4" = __core-compiler || exit 1',
                legacy
                and '! grep -q "^@!internal" "$NUPP_COMPILER_ROOT/src/nupp/compiler/decls/prelude.d.nupp" || exit 1'
                or ':',
                legacy
                and 'grep -q "^local types: {}$" "$NUPP_COMPILER_ROOT/src/nupp/compiler/decls/prelude.d.nupp" || exit 1'
                or ':',
                legacy
                and 'grep -q "^const table: {}$" "$NUPP_COMPILER_ROOT/src/nupp/compiler/decls/lua.d.nupp" || exit 1'
                or ':',
                legacy and 'test -f "$NUPP_COMPILER_ROOT/src/nupp/runtime/vm/os.nupp" || exit 1' or ':',
                legacy and 'test -s "$NUPP_CORE_RUNTIME_FACTS" && test ! -e "$5/.native-stage/runtime" || exit 1'
                or 'test -f "$5/.native-stage/runtime" || exit 1',
                ("printf '%%s\\n' \"$@\" > '%s/arguments'"):format(dir),
                ("printf '%%s\\n' \"$NUPP_CORE_RUNTIME\" \"$NUPP_CORE_COMPILER\" > '%s/pair'"):format(dir),
                'printf "NUPPCORE\\n" > "$5/compiler.bundle"',
                "",
            },
            "\n"
        )
    )
    process.run({"chmod", "755", runtime})
    local status = process.run(
        {
            "env",
            "-u",
            "NUPP_CORE_BUILD_JOBS",
            "-u",
            "NUPP_NATIVE_JOBS",
            "sh",
            "./scripts/core-self-build",
            "core",
            "nupp-core",
            "compiler.bundle",
            "out"
        },
        {cwd = dir}
    )
    local arguments, pair = read(dir .. "/arguments"), read(dir .. "/pair")
    local builtRuntime = read(dir .. "/out/runtime")
    remove(dir)
    testAssert.eq(status, 0, "the stand-in core ran")
    assert(builtRuntime and builtRuntime:match("^#!/bin/sh"), "the linked runtime travels with the compiler")
    assert(
        tostring(arguments):match("^/[^\n]*/compiler%.bundle\n/dev/null\n/dev/null\n__core%-compiler\n/[^\n]*/out\n$"),
        "the compiler emits itself into the stage's directory: " .. tostring(arguments)
    )
    assert(
        tostring(pair):match("^/[^\n]*/nupp%-core\n/[^\n]*/compiler%.bundle\n$"),
        "children run on the same pair, named from the root: " .. tostring(pair)
    )
end

function M.coreSelfBuildRunsTheSwitchOnTheCorePair()
    coreSelfBuild(false)
end

function M.coreSelfBuildUsesTheNewEmitterForLegacyBindings()
    coreSelfBuild(true)
end

-- A compiler on the core starts a child compiler, a checkout's bin/nupp, on
-- the pair scripts/core-cli named rather than through the launcher, which
-- would start; a compiler off the core still goes through it.
-- A `bin/nupp` with no scripts/core-cli beside it is no checkout's, and runs
-- as it is named.
function M.childCompilersRunOnTheCorePair()
    if package.config:sub(1, 1) == "\\" then
        return
    end
    local checkout = tempProject({["bin/nupp"] = "", ["scripts/core-cli"] = ""})
    local standIn = tempProject({["bin/nupp"] = ""})
    local launcher, other = checkout .. "/bin/nupp", standIn .. "/bin/nupp"
    local childProcess = require("nupp.compiler.process")
    local values = {
        NUPP_CORE_RUNTIME = "/core/runtime",
        NUPP_CORE_COMPILER = "/core/compiler.bundle",
        NUPP_VM_BINARY = "/vm/runtime",
        NUPP_VM_CLI_IMAGE = "/vm/compiler.image",
        NUPP_VM_CLI_ENTRY = "nupp.tools.vm.root",
    }
    -- Through the module's own reader: on the core a compiled module calls
    -- os.getenv itself, whatever the global table holds.
    local getenv = childProcess.environment.getenv
    childProcess.environment.getenv = function(name)
        if values[name] ~= nil then
            return values[name]
        end
        return getenv(name)
    end
    local ok, problem = pcall(function()
        testAssert.eq(
            table.concat(
                childProcess.isolatedArguments({
                    launcher,
                    "__parallel-check-service"
                }),
                " "
            ),
            "/core/runtime /core/compiler.bundle /dev/null /dev/null __parallel-check-service",
            "an isolated child compiler runs on the core pair"
        )
        testAssert.eq(
            childProcess.command({
                launcher,
                "check",
                "a b.nupp"
            }),
            "'/core/runtime' '/core/compiler.bundle' '/dev/null' '/dev/null' 'check' 'a b.nupp'",
            "a child compiler's command line runs on the core pair"
        )
        testAssert.eq(
            table.concat(
                childProcess.isolatedArguments({
                    "/usr/bin/env",
                    "true"
                }),
                " "
            ),
            "/usr/bin/env true",
            "a program other than the compiler is started as it is named"
        )
        testAssert.eq(
            table.concat(
                childProcess.isolatedArguments({
                    other,
                    "check"
                }),
                " "
            ),
            other .. " check",
            "a stand-in launcher runs as it is named"
        )
        values.NUPP_CORE_COMPILER = ""
        testAssert.eq(
            table.concat(
                childProcess.isolatedArguments({
                    launcher,
                    "check"
                }),
                " "
            ),
            launcher .. " check",
            "off the core a child compiler goes through the launcher"
        )
    end)
    childProcess.environment.getenv = getenv
    remove(checkout)
    remove(standIn)
    assert(ok, problem)
end

return M
