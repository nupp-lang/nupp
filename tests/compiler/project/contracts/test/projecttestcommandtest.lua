local fixture = require("helpers.projectfixture")
local testAssert = fixture.testAssert
local project = fixture.project
local process = fixture.process
local read = fixture.read
local exists = fixture.exists
local tempProject = fixture.tempProject
local remove = fixture.remove

local hostSystem = require("helpers.projectfixture").hostSystem
local compiledRuntimeSources = require("helpers.projectfixture").compiledRuntimeSources

local M = {}

function M.testCommandBuildsThenRunsArgv()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[
return {
   include = {"src"},
   build = {outDir = "out", entries = {"main"}},
   test = {argv = {"sh", "test.sh"}},
}
]],
        ["src/main.nupp"] = "return true\n",
        ["test.sh"] = "test \"$NUPP_TEST_BUILD\" = out || exit 1\nprintf yes > test-ran\n",
    })
    testAssert.eq(project.test(dir), 0)
    testAssert.eq(read(dir .. "/test-ran"), "yes")
    assert(exists(dir .. "/out/.nupp-state.json"), "test builds first")
    remove(dir)
end

function M.testCommandDefaultsToBundledRunner()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[
return {
   include = {"src"},
   build = {
      default = "app",
      targets = {app = {outDir = "out", entries = {"main"}}},
   },
   test = {build = "app"},
}
]],
        ["src/main.nupp"] = "return true\n",
    })
    local originalRun = process.run
    local ran
    process.run = function(argv, options)
        ran = {argv = argv, options = options}
        return 0
    end
    local ok, result = pcall(project.test, dir)
    process.run = originalRun
    assert(ok, result)
    testAssert.eq(result, 0)
    testAssert.eq(ran.argv[2], "test", "the default runner stays under the test command")
    testAssert.eq(ran.argv[3], "--internal-runner", "the default test command is Nupp's bundled runner")
    testAssert.eq(ran.options.cwd, dir, "the default runner starts in the project")
    assert(exists(dir .. "/out/.nupp-state.json"), "the default test command builds first")
    remove(dir)
end

-- The program a reused test build runs, as its record names it: the VM's
-- payload beside the output, or on the core the bundle the artifact starts.
local function retainedProgram(dir)
    local state = fixture.json.decode(read(dir .. "/out/.nupp-state.json"))
    local payload = assert(state.testBuild and state.testBuild.payload, "the test build retains no program")
    local relative = payload:match("^<root>(.*)$")

    return relative and dir .. relative or payload
end

function M.completedTestBuildReusesTheArtifactAndChecksItsBytes()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[return {include={"src"}, build={kind="binary", stub="nupp", outDir="out",
            output="out/tests", entries={"main"}, resources={{source="fixture",output="fixture"}}}}]],
        ["src/main.lua"] = "return 17\n",
        ["fixture"] = "first",
    })
    local modules = require("nupp.tools.build.modules")
    local original = modules.session
    -- An extensionless `output` gains the host's suffix, so Windows writes
    -- out/tests.exe.
    local artifact = fixture.executableName(dir .. "/out/tests")

    local function build()
        local produced = {}
        testAssert.eq(project.build(dir, {testBuild = true, produced = produced}), 0)
        return produced
    end

    local ok, why = pcall(function()
        modules.session = function(root, outDir, config, ...)
            config._nativeLibraryBindings.cachefixture = {
                name = "cachefixture",
                reference = "cachefixture",
                dependencies = {},
            }

            return original(root, outDir, config, ...)
        end
        assert(not build().testBuildReused)
        local first = read(artifact)
        local originalProgram = read(retainedProgram(dir))
        modules.session = function()
            error("an unchanged test build entered the checker")
        end
        assert(build().testBuildReused)
        modules.session = original
        testAssert.eq(read(artifact), first)
        fixture.write(artifact, "broken")
        assert(not build().testBuildReused)
        testAssert.eq(read(artifact), first)
        assert(build().testBuildReused)
        fixture.write(dir .. "/src/main.lua", "return 18\n")
        assert(not build().testBuildReused)
        assert(read(retainedProgram(dir)) ~= originalProgram)
        assert(build().testBuildReused)
        fixture.write(dir .. "/fixture", "second")
        assert(not build().testBuildReused)
        assert(build().testBuildReused)
        fixture.write(dir .. "/src/added.lua", "return true\n")
        assert(not build().testBuildReused)
        assert(build().testBuildReused)
        os.remove(dir .. "/src/added.lua")
        assert(not build().testBuildReused)
        assert(build().testBuildReused)
        os.remove(retainedProgram(dir))
        assert(not build().testBuildReused)
        local statePath = dir .. "/out/.nupp-state.json"
        local state = fixture.json.decode(read(statePath))
        state.testBuild.effects = {invalid = {}}
        fixture.write(statePath, fixture.json.encode(state))
        assert(not build().testBuildReused)
    end)
    modules.session = original
    remove(dir)
    assert(ok, why)
end

-- A worktree seeded with another checkout's output directory, as
-- scripts/worktree seeds one, reuses the test build rather than repeating it.
-- The copied state names the first checkout's files, so a build in the copy
-- that does not reuse it must leave those alone.
function M.aCopiedTestBuildIsReusedInItsNewCheckoutAndLeavesTheOldOne()
    local files = {
        [
            "nupp.lua"
        ] = [[return {include={"src"}, build={kind="binary", stub="nupp", outDir="out",
            output="out/tests", entries={"main"}}}]],
        ["src/main.lua"] = "return 17\n",
    }
    local first, second = tempProject(files), tempProject(files)
    local modules = require("nupp.tools.build.modules")
    local original = modules.session
    local artifact = fixture.executableName(first .. "/out/tests")

    local function build(dir)
        local produced = {}
        testAssert.eq(project.build(dir, {testBuild = true, produced = produced}), 0)
        return produced
    end

    local ok, why = pcall(function()
        assert(not build(first).testBuildReused)
        local built = read(artifact)
        testAssert.eq(os.execute(("cp -R '%s/out' '%s/out'"):format(first, second)), 0)
        modules.session = function()
            error("a copied test build entered the checker")
        end
        local reused = build(second)
        modules.session = original
        assert(reused.testBuildReused, "the copy is the same build")
        testAssert.eq(reused.artifact, fixture.executableName(second .. "/out/tests"), "and names its own artifact")
        fixture.write(second .. "/src/main.lua", "return 18\n")
        assert(not build(second).testBuildReused)
        testAssert.eq(read(artifact), built, "building the copy leaves the original's outputs")
        assert(build(first).testBuildReused)
        assert(build(second).testBuildReused)
    end)
    modules.session = original
    remove(first)
    remove(second)
    assert(ok, why)
end

function M.completedTestBuildRefreshesNativeInputsAndRejectsChangesDuringBuild()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[return {include={"src"}, build={kind="binary", stub="nupp", outDir="out",
            output="out/tests", entries={"main"}}}]],
        ["src/main.lua"] = "return 17\n",
    })
    local stage = require("nupp.tools.build.testbuild")
    local original, version, calls, during = stage.refresh, "first", 0, false
    stage.refresh = function(...)
        calls = calls + 1
        local available = select(2, ...)
        assert(
            type(available) == "table" and available[dir .. "/out/.nupp-vm-program.payload"] == true,
            "native refresh receives the compiled runtime closure on cold and reused builds"
        )
        local host, why = original(...)
        if not host then
            return nil, why
        end
        local path = dir .. "/out/lib/native-fixture-" .. version
        fixture.write(path, read(host))
        if during then
            fixture.write(dir .. "/src/main.lua", "return 19\n")
        end

        return path
    end

    local function build(coverage)
        local produced = {}
        testAssert.eq(project.build(dir, {testBuild = true, coverage = coverage, produced = produced}), 0)
        return produced
    end

    local ok, why = pcall(function()
        assert(not build().testBuildReused)
        local before = calls
        assert(build().testBuildReused)
        testAssert.eq(calls, before + 1, "a hit still refreshes the native toolchain")
        version = "second"
        assert(not build().testBuildReused)
        assert(build().testBuildReused)
        assert(not build(true).testBuildReused, "coverage executes its own build")
        during = true
        assert(not build().testBuildReused)
        during = false
        assert(not build().testBuildReused, "a changed in-flight input cannot publish a cache entry")
        assert(build().testBuildReused)
    end)
    stage.refresh = original
    remove(dir)
    assert(ok, why)
end

function M.testBuildReuseSurvivesSeparateCliProcessesAndToolCallIds()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[return {include={"src"}, build={kind="binary", stub="nupp", outDir="out",
            output="out/tests", entries={"main"}}, test={argv={"out/tests"}}}]],
        ["src/main.lua"] = "print('ok')\n",
    })
    local nupp = require("helpers.paths").root .. "/bin/nupp"

    -- GitHub Actions names each step's files and its run under these, so a
    -- build recorded in one step was never found by the next.
    local function run(id, setting)
        local code, output = process.capture({nupp, "test"}, {
            cwd = dir,
            env = {
                CODEX_TOOL_CALL_ID = id,
                GITHUB_OUTPUT = "/tmp/" .. id .. "/output",
                GITHUB_RUN_ID = id,
                ACTIONS_RUNTIME_TOKEN = id,
                SYSTEMD_EXEC_PID = id,
                NUPP_TEST_REUSE_INPUT = setting,
            }
        })
        testAssert.eq(code, 0, output)
        testAssert.eq(output, "ok\n")

        -- An extensionless `output` gains the host's suffix; a missing file must
        -- not compare equal to itself and pass as a reuse.
        local modified = select(3, require("io.internal.files").stat(fixture.executableName(dir .. "/out/tests")))
        assert(modified ~= nil, "the test build wrote its artifact")

        local state = fixture.json.decode(read(dir .. "/out/.nupp-state.json"))
        local key = assert(state.testBuild and state.testBuild.key, "the test build wrote its input key")

        return key, modified
    end

    local ok, why = pcall(function()
        local first, modified = run("first-transport", "first-setting")
        local reused, reusedModified = run("second-transport", "first-setting")
        testAssert.eq(reused, first, "transport changes preserve the input key")
        testAssert.eq(reusedModified, modified, "a separate CLI process reuses the finished artifact")
        assert(run("third-transport", "changed-setting") ~= first, "actual build environment changes still rebuild")
    end)
    remove(dir)
    assert(ok, why)
end

return M
