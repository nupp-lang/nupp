local process = require("nupp.compiler.process")
local json = require("testjson")

local HERE = require("helpers.paths").tests
local NUPP = HERE .. "/../bin/nupp"
local FIXTURE = HERE .. "/fixtures/cliparser.nupp"
local ROOT = HERE .. "/.."
local incli = require("helpers.incli")

local regex = require("regex")
local STATUSPATTERN = regex.compile([[^nupp: sources changed, building the compiler\n]])
local NAMEPATTERN = regex.compile([[([^/\\]+)\.nupp$]])

local M = {}

function M.runsThePublicOptionStream()
    local status, _, _, output = incli.run({"run", FIXTURE}, {descriptors = true, merge = true})
    assert(status == 0, output)
    output = STATUSPATTERN:replace(output, "")
    assert(output == "cli parser ok\n", output)
end

function M.runsAProgramRequiringTheProcessModuleFromTheRepositoryRoot()
    -- ER-011: the repository root is a project whose sources include
    -- io.internal.process itself, so the runner compiles that copy on demand. A
    -- compile path that required the same module mid-load reported "loop or
    -- previous error loading module".
    -- A process: the subject is loading the process module into a fresh
    -- program, which this one, holding the compiler, is not.
    local status, output = process.capture({NUPP, "run", HERE .. "/fixtures/processrequire.nupp"}, {cwd = ROOT})
    assert(status == 0, output)
    output = STATUSPATTERN:replace(output, "")
    assert(output == "process module loaded\n", output)
end

function M.rejectsInvalidDerivedSchemasDuringChecking()
    local cases = {
        cliconflictinvalid = "CLI name same is duplicated",
        cliremainderinvalid = "a CLI remainder must be the final field",
        cliconstantinvalid = "a CLI constant does not inhabit the field type",
        clicompleterinvalid = "is not a Completer",
    }
    local argv = {"check", "--json"}
    for name in pairs(cases) do
        argv[#argv + 1] = HERE .. "/fixtures/" .. name .. ".nupp"
    end
    local status, output = incli.run(argv)
    assert(status ~= 0, "invalid CLI derives were accepted")
    local decoded = json.decode(output)
    local found = {}
    for _, diagnostic in ipairs(decoded.diagnostics or {}) do
        local name = NAMEPATTERN:find(tostring(diagnostic.file))?.:get(1)
        if name ~= nil then
            local wanted = cases[name]
            if wanted ~= nil and tostring(diagnostic.message):has(wanted) then
                found[name] = true
            end
        end
    end
    for name, wanted in pairs(cases) do
        assert(found[name], name .. " did not report " .. wanted .. ": " .. output)
    end
end

-- A standalone VM program starts without the compiler's loaded CLI modules.
local function runVmPrimitiveProbe()
    local fs = require("nupp.compiler.fs")
    local project = require("nupp.tools.build.project")
    local dir = os.tmpname()
    os.remove(dir)
    assert(fs.mkdir(dir))
    local ok, problem = pcall(function()
        assert(
            fs.writeFile(
                dir .. "/nupp.lua",
                [[return {include = {"."}, build = {
    kind = "binary", stub = "nupp", outDir = "out", entries = {"main"}
}}]]
            )
        )
        assert(
            fs.writeFile(
                dir .. "/main.nupp",
                [[
module main
assert(rawget(_G, "__nupp_load_image") ~= nil, "the primitive probe runs on the VM")
local cli = require("io.cli")
assert(package.loaded["nupp.cli.internal.optparser"])
assert(not package.loaded["nupp.cli.internal.decode"])
assert(not package.loaded["nupp.cli.internal.application"])
assert(not package.loaded["nupp.cli.internal.terminal"])
assert(not package.loaded["nupp.derive"])
local parser = cli.optparser({"--flag"})
assert(parser:next() == cli.longoption)
assert(parser:key() == "flag")
]]
            )
        )
        assert(project.build(dir, {}) == 0, "the primitive CLI probe did not build")
        local status, output = process.capture({dir .. "/out/binary"})
        assert(status == 0, output)
        assert(output == "", output)
    end)
    local removed, removeProblem = os.remove(dir, true)
    assert(removed, removeProblem)
    assert(ok, problem)
end

return M
