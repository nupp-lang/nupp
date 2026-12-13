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
        if path:match("%.core/%x+/[^/]+%.bundle$") then
            return fs.join(dir, path), state
        end
    end

    error("build state has no core bundle")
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
    local name = executable:match("[^/]+$")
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
    local staged, _, problem = require("nupp.tools.build.libraries").stage(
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
    local problem = stagingProblem({
        ["one/" .. filename] = "first library",
        ["two/" .. filename] = "second library",
        ["out/lib/.keep"] = "",
    }, {first = {file = filename, from = "one/" .. filename}, second = {file = filename, from = "two/" .. filename}})
    assert(problem:find("different contents", 1, true), problem)
end

function M.logicalLibraryCollisionsFollowTheTargetFileSystem()
    local problem = stagingProblem(
        {["one/Tiny.dll"] = "upper library", ["two/tiny.dll"] = "lower library", ["out/lib/.keep"] = ""},
        {upper = {file = "Tiny.dll", from = "one/Tiny.dll"}, lower = {file = "tiny.dll", from = "two/tiny.dll"}},
        {target = "x86_64-pc-windows-msvc"}
    )
    assert(problem:find("different contents", 1, true), problem)
end

function M.standaloneLogicalLibrariesRefuseSharedSidecars()
    local filename = fixture.libraryName("tiny")
    local problem = stagingProblem(
        {["vendor/" .. filename] = "shared library"},
        {physics = {file = filename, from = "vendor/" .. filename}},
        {standalone = true}
    )
    assert(problem:find("standalone", 1, true), problem)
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
    assert(table.concat(messages, "\n"):find("NUPP2912", 1, true), table.concat(messages, "\n"))
end

return M
