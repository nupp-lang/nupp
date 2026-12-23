local fixture = require("helpers.projectfixture")
local testAssert = fixture.testAssert
local process = fixture.process
local nativeStage = fixture.nativeStage
local fs = fixture.fs
local compilerEnv = fixture.compilerEnv
local tempProject = fixture.tempProject
local remove = fixture.remove

local hostSystem = require("helpers.projectfixture").hostSystem
local compiledRuntimeSources = require("helpers.projectfixture").compiledRuntimeSources

local regex = require("regex")
local COREBUNDLEPATTERN = regex.compile([[\.core/[A-Fa-f0-9]+/[^/]+\.bundle$]])
local NAMEPATTERN = regex.compile([[[^/]+$]])

local M = {}

function M.subprocessPreservesEmptyArguments()
    local dir = tempProject({["argv.sh"] = [[printf '%s|%s|%s' "$#" "$1" "$2"]],})
    local status, output = process.capture({"sh", dir .. "/argv.sh", "", "tail"})
    remove(dir)
    testAssert.eq(status, 0, output)
    testAssert.eq(output, "2||tail", "an empty argv entry reaches the child process")
end

local function compileLibrary(dir, extra)
    fixture.write(dir .. "/native/physics.c", "int physics_add(int a, int b) { return a + b + " .. extra .. "; }\n")
    local command = {os.getenv("CC") or "cc"}
    command[#command + 1] = hostSystem == "darwin" and "-dynamiclib" or "-shared"
    if hostSystem ~= "windows" then
        command[#command + 1] = "-fPIC"
    end
    command[#command + 1] = dir .. "/native/physics.c"
    command[#command + 1] = "-o"
    command[#command + 1] = dir .. "/native/" .. fixture.libraryName("physics")
    local code, output = process.capture(command)
    testAssert.eq(code, 0, output)
end

local function builtBundle(dir)
    local state = assert(fixture.json.decode(fixture.read(dir .. "/out/.nupp-state.json")))
    for path in pairs(state.outputs) do
        if COREBUNDLEPATTERN:test(path) then
            return fs.join(dir, path), state
        end
    end

    error("build state has no core bundle")
end

function M.workspaceBinaryUsesItsTransitiveDependencyAndPicksUpPrivateEdits()
    local root = tempProject({
        [
            "app/nupp.lua"
        ] = [[return {
    include = {"src"},
    build = {kind = "binary", stub = "nupp", entries = {"main"}},
    dependencies = {bridge = {kind = "project", path = "../bridge"}},
}]],
        [
            "bridge/nupp.lua"
        ] = [[return {
    include = {"src"},
    dependencies = {model = {kind = "project", path = "../model"}},
}]],
        ["model/nupp.lua"] = [[return {
    include = {"src"},
    libraries = {physics = {search = {"native"}}},
}]],
        ["model/native/physics.c"] = "",
        ["app/src/main.nupp"] = [[
const bridge = require("bridge")
print(bridge.answer())
]],
        [
            "bridge/src/bridge.nupp"
        ] = [[
module bridge
const model = require("model")
export function answer(): integer
    return model.answer() + 2
end
]],
        [
            "model/src/model.nupp"
        ] = [[
module model
cdef function physics_add(a: int32, b: int32): int32 from "physics"
export function answer(): integer
    return 40 + assert(math.tointeger(tonumber(physics_add(0, 0))))
end
]],
    })
    local app = fs.join(root, "app")

    local function buildAndRun(expected)
        local produced, diagnostics = {}, {}
        testAssert.eq(
            fixture.project.build(app, {
                produced = produced,
                diagnostics = diagnostics
            }),
            0,
            diagnostics[1] and diagnostics[1].msg
        )
        local artifact = assert(produced.artifact, "missing packaged executable")
        local status, output = process.capture({fs.join(app, artifact)}, {cwd = root})
        testAssert.eq(status, 0, output)
        testAssert.eq(output, expected .. "\n")
    end

    local ok, problem = pcall(function()
        compileLibrary(fs.join(root, "model"), "0")
        buildAndRun("42")
        buildAndRun("42")
        local model = fs.join(root, "model/src/model.nupp")
        fixture.write(model, (fixture.read(model):replace("return 40", "return 45")))
        buildAndRun("47")
    end)
    remove(root)
    assert(ok, problem)
end

function M.logicalLibrariesTravelWithCoreBinariesAndSurviveBothCaches()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[return {
    include = {"src"},
    libraries = {physics = {search = {"native"}}, unused = {search = {"not-built"}}},
    build = {kind = "binary", stub = "nupp", entries = {"main"}, outDir = "out", output = "dist/app"},
}]],
        [
            "src/binding.nupp"
        ] = [[module binding
cdef function physics_add(a: int32, b: int32): int32 from "physics"
export function add(a: int32, b: int32): int32 return physics_add(a, b) end
]],
        ["src/main.nupp"] = 'local binding = require("binding")\nprint(tonumber(binding.add(2, 3)))\n',
    })
    compileLibrary(dir, "0")
    testAssert.eq(fixture.project.build(dir), 0)
    local executable = dir .. "/dist/app" .. (hostSystem == "windows" and ".exe" or "")
    local bundle = builtBundle(dir)
    local sidecar = fs.join(fs.dirname(bundle), "lib/" .. fixture.libraryName("physics"))
    assert(fixture.exists(sidecar), "missing project sidecar at " .. sidecar)
    local code, output = process.capture({executable}, {cwd = dir})
    testAssert.eq(code, 0, output)
    testAssert.eq(output, "5\n")

    fixture.write(dir .. "/src/main.nupp", 'local binding = require("binding")\nprint(tonumber(binding.add(3, 3)))\n')
    testAssert.eq(fixture.project.build(dir), 0)
    local cachedBundle = builtBundle(dir)
    local cached = fixture.read(cachedBundle)
    compileLibrary(dir, "1")
    testAssert.eq(fixture.project.build(dir), 0)
    local replacement, state = builtBundle(dir)
    assert(replacement ~= cachedBundle, "a new sidecar publishes a new package")
    testAssert.eq(fixture.read(replacement), cached, "a native body edit keeps the program bundle")
    testAssert.eq(table.concat(state.nativeLibraries, ","), "physics")

    local moved, away = tempProject({}), tempProject({})
    local copied, detail = process.capture({"cp", "-R", dir .. "/dist/.", moved})
    testAssert.eq(copied, 0, detail)
    remove(dir)
    local name = NAMEPATTERN:find(executable)?.text
    local status, result = process.capture({moved .. "/" .. name}, {cwd = away})
    remove(moved);
    remove(away)
    testAssert.eq(status, 0, result)
    testAssert.eq(result, "7\n", "the moved binary loads its fresh sidecar with no project left")
end

-- Stages the named logical libraries of `files` the way a build does, and
-- answers the refusal.
local function stagingProblem(files, bindings, options)
    local dir = tempProject(files)
    local resolved = {}
    for name, binding in pairs(bindings) do
        resolved[
            name
        ] = {name = name, reference = "@lib/" .. binding.file, path = dir .. "/" .. binding.from, dependencies = {}}
    end
    local names = {}
    for name in pairs(bindings) do
        names[#names + 1] = name
    end
    table.sort(names)
    local staged, _, problem = require(
        "nupp.tools.build.libraries"
    ).stage(
        dir,
        "out",
        resolved,
        names,
        {},
        require("nupp.compiler.project.fingerprint").contentDigest(true),
        options and options.standalone,
        options and options.target
    )
    remove(dir)
    testAssert.eq(staged, nil, "the staging is refused")

    return tostring(problem)
end

function M.logicalLibraryDestinationCollisionsAreRefused()
    local filename = fixture.libraryName("tiny")
    local problem = stagingProblem(
        {["one/" .. filename] = "first library", ["two/" .. filename] = "second library", ["out/lib/.keep"] = "",},
        {first = {file = filename, from = "one/" .. filename}, second = {file = filename, from = "two/" .. filename}}
    )
    assert(problem:has("different contents"), problem)
end

function M.logicalLibraryCollisionsFollowTheTargetFileSystem()
    local problem = stagingProblem(
        {["one/Tiny.dll"] = "upper library", ["two/tiny.dll"] = "lower library", ["out/lib/.keep"] = ""},
        {upper = {file = "Tiny.dll", from = "one/Tiny.dll"}, lower = {file = "tiny.dll", from = "two/tiny.dll"}},
        {target = "x86_64-pc-windows-msvc"}
    )
    assert(problem:has("different contents"), problem)
end

function M.standaloneLogicalLibrariesRefuseSharedSidecars()
    local filename = fixture.libraryName("tiny")
    local problem = stagingProblem(
        {["vendor/" .. filename] = "shared library"},
        {physics = {file = filename, from = "vendor/" .. filename}},
        {standalone = true}
    )
    assert(problem:has("standalone"), problem)
end

-- Two companions that name each other, and an unused library that did not
-- resolve, as a build resolves them from `vendor/`.
local function companionProject()
    local physics, helper = fixture.libraryName("physics"), fixture.libraryName("helper")
    local dir = tempProject({
        ["vendor/" .. physics] = "physics one",
        ["vendor/" .. helper] = "helper one",
        ["out/lib/.keep"] = "",
        ["dist/lib/.keep"] = "",
    })
    local bindings = {
        physics = {
            name = "physics",
            reference = "@lib/" .. physics,
            path = dir .. "/vendor/" .. physics,
            dependencies = {"helper"},
        },
        helper = {
            name = "helper",
            reference = "@lib/" .. helper,
            path = dir .. "/vendor/" .. helper,
            dependencies = {"physics"}
        },
        unused = {
            name = "unused",
            reference = "unused",
            dependencies = {},
            error = 'native library "unused" has not been built'
        },
    }

    return dir, bindings, physics, helper
end

function M.logicalLibrariesStageTheirUsedClosureAndRefreshChangedFiles()
    local libraries = require("nupp.tools.build.libraries")
    local digest = require("nupp.compiler.project.fingerprint").contentDigest(true)
    local dir, bindings, physics, helper = companionProject()

    local function stage()
        local staged, _, problem = libraries.stage(dir, "out", bindings, {"physics"}, {}, digest)
        assert(staged, problem)

        return staged
    end

    local staged = stage()
    assert(staged[fs.join(dir, "out/lib/" .. physics)], "the used library is staged")
    assert(staged[fs.join(dir, "out/lib/" .. helper)], "a used companion is staged through a cyclic dependency closure")
    assert(not fixture.exists(dir .. "/out/lib/" .. fixture.libraryName("unused")), "an unused library is not staged")
    local before = libraries.input(bindings, {"physics"}, digest)
    testAssert.eq(libraries.input(bindings, {"physics"}, digest), before, "unchanged native bytes keep the input")
    fixture.write(dir .. "/vendor/" .. helper, "helper two")
    assert(libraries.input(bindings, {"physics"}, digest) ~= before, "changed companion bytes invalidate a test build")
    stage()
    testAssert.eq(fixture.read(dir .. "/out/lib/" .. helper), "helper two", "the staged copy follows its source")
    remove(dir)
end

function M.logicalLibrariesTravelBesideTheirArtifact()
    local libraries = require("nupp.tools.build.libraries")
    local digest = require("nupp.compiler.project.fingerprint").contentDigest(true)
    local dir, bindings, physics, helper = companionProject()
    local staged, sidecars, problem = libraries.stage(dir, "out", bindings, {"physics"}, {}, digest)
    assert(staged, problem)
    local carried, why = libraries.beside(dir .. "/dist/app", sidecars, {}, digest)
    assert(carried, why)
    testAssert.eq(fixture.read(dir .. "/dist/lib/" .. physics), "physics one")
    testAssert.eq(fixture.read(dir .. "/dist/lib/" .. helper), "helper one", "a companion travels with its library")
    fixture.write(dir .. "/out/lib/" .. physics, "changed after staging")
    local refused, changed = libraries.beside(dir .. "/dist/app", sidecars, {}, digest)
    remove(dir)
    testAssert.eq(refused, nil, "a sidecar changed after staging is not carried")
    assert(tostring(changed):has("changed before packaging"), tostring(changed))
end

function M.removingACaseAliasKeepsTheLibraryTheTargetStillOwns()
    local dir = tempProject({["out/lib/tiny.dll"] = "library", ["out/lib/stale.dll"] = "old library"})
    local kept, alias, stale = dir .. "/out/lib/tiny.dll", dir .. "/out/lib/Tiny.dll", dir .. "/out/lib/stale.dll"
    local configured, removeFile = package.config, os.remove
    -- A Windows deletion through either case names the same file. Model that
    -- one filesystem operation so the pruning runs on any host.
    package.config = "\\" .. configured:sub(2)
    os.remove = function(path)
        if fs.absolute(path):lower() == fs.absolute(kept):lower() then
            return removeFile(kept)
        end

        return removeFile(path)
    end
    local ok, problem = pcall(fixture.project.retireOutputs, {alias, stale}, {[kept] = true})
    package.config, os.remove = configured, removeFile
    local keptExists, staleExists = fixture.exists(kept), fixture.exists(stale)
    remove(dir)
    assert(ok, problem)
    assert(keptExists, "removing an alias deleted the library the target still owns")
    assert(not staleExists, "an output the target no longer produces is removed")
end

function M.missingLogicalFilesAllowCheckingButRefuseNativeEmission()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[return {include = {"src"}, libraries = {physics = {search = {"not-built"}}},
build = {kind = "binary", stub = "nupp", entries = {"main"}, outDir = "out"}}]],
        ["src/main.nupp"] = 'cdef function step(): int32 from "physics"\nprint(tonumber(step()))\n',
    })
    local checked = {}
    testAssert.eq(fixture.project.build(dir, {checkOnly = true, diagnostics = checked}), 0)
    local diagnostics = {}
    local status = fixture.project.build(dir, {diagnostics = diagnostics})
    remove(dir)
    assert(status ~= 0, "executable code cannot retain an unresolved library")
    local messages = {}
    for _, diagnostic in ipairs(diagnostics) do
        messages[#messages + 1] = diagnostic.msg or diagnostic.message or ""
    end
    assert(table.concat(messages, "\n"):has("NUPP2912"), table.concat(messages, "\n"))
end

return M
