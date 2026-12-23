-- Builds the C bridge once per test worker when no runner is supplied.
local paths = require("helpers.paths")
local process = require("nupp.compiler.process")
local targetlayout = require("nupp.compiler.targetlayout")

local regex = require("regex")
local PATHPATTERN = regex.compile([[([^\n\r]+)\r?\n?$]])
local windows = package.config:sub(1, 1) == "\\"
local built

return function()
    local given = os.getenv("NUPP_CORE_BRIDGE")
    if given then
        return given
    end
    if built then
        return built
    end

    local command = {"sh", "scripts/core-bridge"}
    local environment
    if windows then
        command = {
            assert(os.getenv("NUPP_TEST_BASH")),
            "-c",
            'bridge=$(sh scripts/core-bridge) && cygpath -m "$bridge/nupp-core.exe"'
        }
        local target = targetlayout.hostKey()
        if target == "x86_64-pc-windows-msvc" then
            environment = {NUPP_NATIVE_TARGET = target}
        end
    end
    local status, output = process.captureIsolated(command, {cwd = paths.root, env = environment})
    assert(status == 0, "bridge build failed: " .. output)
    local path = assert(PATHPATTERN:find(output)?.:get(1), "bridge build returned no path")
    built = windows and path or path .. "/nupp-core"

    return built
end
