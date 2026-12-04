-- Every benchmark project under `bench/` still checks against the tree it sits in.
--
-- A benchmark project includes `../../src`, so a library change reaches it the way it
-- reaches any caller, and nothing else checks most of them: the SIMD conformance rows
-- build narrow entries of a few, and the rest are run by hand when someone measures.
-- `bench/serde-spike` gathered eighteen "Buffer is not a Buffer" errors that way when
-- the JSON writer moved to `nupp.text` buffers, and `bench/simd-json` two more, with
-- no suite noticing either.
--
-- A project whose sources a script prepares first (`prepare.sh`) is skipped: until
-- the script runs it names an entry that does not exist yet, and the conformance row
-- that runs the script already checks what it builds. So is one whose native
-- packages (`pkgConfig`) this machine's pkg-config cannot resolve: checking it reads
-- their flags, and CI's runners carry neither simdjson nor a luajit.pc.
--
-- Name each check so CI can deal independent benchmark projects to different
-- runners. Each project still checks its own manifest and source tree.
local HERE = require("helpers.paths").absoluteTests
if HERE:sub(1, 1) ~= "/" and not HERE:match("^%a:[/\\]") then
    local pipe = assert(io.popen("pwd"))
    HERE = assert(pipe:read("*l")) .. "/" .. HERE
    pipe:close()
end
local ROOT = HERE .. "/.."
local NUPP = ROOT .. "/bin/nupp"

local M = {}

local function exists(path)
    local file = io.open(path, "rb")
    if file then
        file:close()
    end

    return file ~= nil
end

local function read(path)
    local file = io.open(path, "rb")
    if not file then
        return ""
    end
    local content = file:read("*a")
    file:close()

    return content
end

--- Whether pkg-config resolves every package a manifest names under `pkgConfig`.
local function nativePackagesResolve(manifest)
    local packages = {}
    for value in manifest:gmatch("pkgConfig%s*=%s*(%b{})") do
        for name in value:gmatch('"([^"]+)"') do
            packages[#packages + 1] = name
        end
    end
    for value in manifest:gmatch('pkgConfig%s*=%s*"([^"]*)"') do
        for name in value:gmatch("%S+") do
            packages[#packages + 1] = name
        end
    end
    if #packages == 0 then
        return true
    end
    local status = os.execute("pkg-config --exists " .. table.concat(packages, " ") .. " >/dev/null 2>&1")

    return status == 0 or status == true
end

local function projects()
    local pipe = assert(io.popen("cd '" .. ROOT .. "/bench' && ls -d */"))
    local names = {}
    for line in pipe:lines() do
        local name = line:gsub("/$", "")
        local dir = ROOT .. "/bench/" .. name
        if exists(dir .. "/nupp.lua") and not exists(dir .. "/prepare.sh") then
            names[#names + 1] = name
        end
    end
    pipe:close()
    table.sort(names)

    return names
end

local names = projects()

function M.benchmarkProjectsAreDiscovered()
    assert(#names >= 4, "the benchmark projects were found: " .. #names)
end

for _, name in ipairs(names) do
    M["check_" .. name] = function()
        local directory = ROOT .. "/bench/" .. name
        if not nativePackagesResolve(read(directory .. "/nupp.lua")) then
            return require("assert").suite.skip("native packages for " .. name .. " are unavailable")
        end
        local command = ("cd %q && NO_COLOR=1 %q check 2>&1"):format(directory, NUPP)
        local pipe = assert(io.popen(command))
        local output = pipe:read("*a")
        local ok, _, status = pipe:close()
        assert(ok == true or ok == 0 or status == 0, ("bench/%s did not check:\n%s"):format(name, output))
    end
end

return M
