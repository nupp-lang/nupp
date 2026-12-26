-- A Lua suite of the core guests' testrunner case (tests/core/guests/run.lua),
-- which runs tests/run.lua on the core over Lua chunks compiled ahead. Real
-- file handles: a round trip, a refused option, and a closed handle.
local M = {}

local function scratch()
    local path = os.tmpname()
    local handle = assert(io.open(path, "w+"))
    assert(handle:write("alpha\nbeta"))
    assert(handle:seek("set", 0) == 0)

    return handle, path
end

function M.aHandleReadsBackWhatItWrote()
    local handle, path = scratch()
    assert(handle:read("l") == "alpha")
    assert(handle:read("a") == "beta")
    assert(handle:close() == true)
    os.remove(path)
end

function M.aRefusedOptionKeepsTheHandleOpen()
    local handle, path = scratch()
    local ok, message = pcall(handle.seek, handle, "bogus")
    assert(not ok and tostring(message):find("invalid option 'bogus'", 1, true), tostring(message))
    assert(io.type(handle) == "file")
    assert(handle:read("l") == "alpha")
    assert(handle:close() == true)
    os.remove(path)
end

function M.aClosedHandleRefusesItsMethods()
    local handle, path = scratch()
    assert(handle:close() == true)
    assert(io.type(handle) == "closed file")
    local ok, message = pcall(handle.read, handle, "a")
    assert(not ok and tostring(message):find("attempt to use a closed file", 1, true), tostring(message))
    os.remove(path)
end

return M
