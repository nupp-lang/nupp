local testAssert = require("assert")
local project = require("nupp.tools.build.project")
local fs = require("nupp.compiler.fs")
local M = {}

local function write(path, text)
    assert(fs.writeFile(path, text))
end

local function tempProject(files)
    local dir = os.tmpname()
    os.remove(dir)
    assert(fs.mkdir(dir))
    for name, text in pairs(files) do
        write(fs.join(dir, name), text)
    end

    return dir
end

local function remove(dir)
    assert(os.remove(dir, true))
end

function M.capabilityDescriptorsRejectUnknownAndDuplicateEntries()
    local capabilities = require("nupp.tools.build.capabilities")
    local dir = tempProject({
        [
            "capabilities.json"
        ] = [[
{"schema":2,"capabilities":[
 {"kind":"generator","name":"codegen","api":1,"entry":"provider.codegen"}
]}
]],
    })
    local record = {typeRoot = dir}
    local entry = assert(capabilities.find(record, "provider", "generator", "codegen"))
    testAssert.eq(entry.entry, "provider.codegen", "the selected entry is returned")

    write(dir .. "/capabilities.json", '{"schema":2,"capabilities":[],"extra":true}\n')
    local _, unknown = capabilities.find(record, "provider", "generator", "codegen")
    assert(unknown:find("unknown key extra", 1, true), unknown)

    write(
        dir .. "/capabilities.json",
        [[{"schema":2,"capabilities":[
 {"kind":"generator","name":"codegen","api":1,"entry":"provider.first"},
 {"kind":"generator","name":"codegen","api":1,"entry":"provider.second"}
]}
]]
    )
    local _, duplicate = capabilities.find(record, "provider", "generator", "codegen")
    assert(duplicate:find("duplicates capability codegen", 1, true), duplicate)
    remove(dir)
end

function M.namedManifestTargetsCarryTheSelectedHostAndVm()
    local source = [[
local time = require("coroutine")
local array = table.Array
local newBuffer: function(integer | string?): affine(bytes.Buffer) = bytes.Buffer.create
local bytes: function(integer): table.Array<uint8> = array.bytes
return {newBuffer = newBuffer, now = os.monotonic, bytes = bytes}
]]
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[return {include = {"src"}, build = {
            kind = "modules", entries = {"main"}, default = "browser",
            targets = {
                browser = {host = "browser", outDir = "out/browser"},
                native = {host = "native", outDir = "out/native"},
            }
        }}]],
        ["src/main.nupp"] = source,
    })
    local ok, why = pcall(function()
        -- An editor opens the manifest directly, without build's private _target.
        local environment = require("nupp.compiler.project.env").new(dir, {cache = false})
        local path = dir .. "/src/main.nupp"
        local parsed = require("nupp.compiler.syntax.parser").parse(source, path)
        assert(#parsed.errors == 0)
        local diagnostics = require("helpers.fragment").check(parsed, path, environment)
        for _, diagnostic in ipairs(diagnostics) do
            assert(diagnostic.severity ~= "error", diagnostic.code .. ": " .. diagnostic.msg)
        end
        testAssert.eq(parsed.host, "browser", "the editor honors the named default target")
        testAssert.eq(project.check(dir), 0, "the default browser target checks")
    end)
    remove(dir)
    assert(ok, why)
end

-- A binary is a core program: its launcher starts the core runtime with the
-- bundle the build compiled. A build that names no core runtime has nothing to
-- package the program with, and says so rather than writing another kind of
-- binary.
function M.aBinaryBuildWithoutACoreRuntimeIsRefused()
    local calls = rawget(_G, "__NUPP_TEST_HOST_CALLS")
    if not (calls and calls.setenv and calls.unsetenv) then
        testAssert.suite.skip("this host cannot change its environment")
        return
    end
    -- The environment is this process's own only where the suite runs alone,
    -- which the runner's isolated lane is (PROCESS_ISOLATED in tests/run.lua).
    assert(rawget(_G, "__NUPP_TEST_CAPTURE") == nil, "this suite shares its process, so the case cannot run")
    local dir = tempProject({
        ["nupp.lua"] = [[return {build = {kind = "binary", stub = "nupp", entries = {"main"}}}]],
        ["main.nupp"] = "print(\"built\")\n",
    })
    local runtime = os.getenv("NUPP_CORE_RUNTIME")
    calls.unsetenv("NUPP_CORE_RUNTIME")
    local produced, diagnostics = {}, {}
    local ok, status = pcall(project.build, dir, {produced = produced, diagnostics = diagnostics, quiet = true})
    if runtime ~= nil then
        calls.setenv("NUPP_CORE_RUNTIME", runtime, 1)
    end
    local outputs = produced.outputs or {}
    local built = fs.exists(fs.join(dir, "build"))
    remove(dir)
    assert(ok, status)
    testAssert.eq(status, 1, "the build fails")
    testAssert.eq(#outputs, 0, "and writes no binary")
    assert(not built, "nor anything else")
    local refused = false
    for _, diagnostic in ipairs(diagnostics) do
        if diagnostic.code == "NUPP0002" and tostring(diagnostic.msg):find("needs the core runtime", 1, true) then
            refused = true
        end
    end
    local seen = {}
    for _, diagnostic in ipairs(diagnostics) do
        seen[#seen + 1] = tostring(diagnostic.code) .. " " .. tostring(diagnostic.msg)
    end
    assert(refused, "the refusal says the core runtime is what is missing, not: " .. table.concat(seen, "; "))
end

return M
