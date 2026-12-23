-- Every benchmark project under `bench/` still checks against the tree it sits in.
--
-- Projects import the library carried by the compiler built from this tree.
-- They check their own sources without checking every compiler module again.
-- The SIMD conformance rows build narrow entries of a few projects. Most
-- others run only when someone measures them.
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
local fs = require("nupp.compiler.fs")
local ROOT = require("helpers.paths").root

local regex = require("regex")
local NAMEPATTERN = regex.compile([["([^"]+)"]])
local VALUEPATTERN = regex.compile([=[pkgConfig[[:space:]]*=[[:space:]]*"([^"]*)"]=])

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
        for namematch in NAMEPATTERN:each(value) do
            local name = namematch:get(1)
            packages[#packages + 1] = name
        end
    end
    for valuematch in VALUEPATTERN:each(manifest) do
        local value = valuematch:get(1)
        for _, name in ipairs(value:fields()) do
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
    local names = {}
    for name, kind in fs.children(ROOT .. "/bench") do
        if (kind == "directory" or kind == "symlink") and name:sub(1, 1) ~= "." then
            local dir = ROOT .. "/bench/" .. name
            if exists(dir .. "/nupp.lua") and not exists(dir .. "/prepare.sh") then
                names[#names + 1] = name
            end
        end
    end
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
        local status, _, _, output = require("helpers.incli").run({"check"}, {cwd = directory, env = {NO_COLOR = "1"}})
        assert(status == 0, ("bench/%s did not check:\n%s"):format(name, output))
    end
end

return M
