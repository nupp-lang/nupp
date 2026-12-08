-- Receiver and argument positions of real file handles' errors, called as a
-- method and with the receiver written out. Lua counts a method call's
-- receiver out of the argument number, so the same mistake is argument #1 as
-- a method and #2 with an explicit receiver. A host that cannot name the call
-- (no debug.getinfo namewhat) reports the method numbering for both.
-- The calls live in tests/helpers/iofilecalls.lua, a chunk that asks for no
-- call names itself.
local calls = require('helpers.iofilecalls')
local M = {}

local function failure(call, ...)
    local ok, message = pcall(call, ...)
    assert(not ok and type(message) == 'string', tostring(message))
    return message
end

local function scratch()
    local path = os.tmpname()
    local handle = assert(io.open(path, 'w+'))
    assert(handle:write('alpha\nbeta'))
    assert(handle:seek('set', 0) == 0)
    return handle, path
end

local function expected(position, name, detail)
    return 'bad argument #' .. position .. " to '" .. name .. "' (" .. detail .. ')'
end

function M.argumentPositionsFollowTheCallForm()
    local info = debug.getinfo(1, 'n')
    local shift = (info ~= nil and info.namewhat ~= nil) and 1 or 0
    local handle, path = scratch()
    for _, case in ipairs(calls.mistakes(handle)) do
        local name, detail, method, explicit, position = case[1], case[2], case[3], case[4], case[5]
        local colon = failure(method)
        local dot = failure(explicit)
        assert(colon:find(expected(position, name, detail), 1, true), colon)
        assert(colon:find('iofilecalls.lua:', 1, true), colon)
        assert(dot:find(expected(position + shift, name, detail), 1, true), dot)
        assert(dot:find('iofilecalls.lua:', 1, true), dot)
    end
    assert(io.type(handle) == 'file')
    assert(handle:close() == true)
    os.remove(path)
end

function M.receiverErrorsAreArgumentOne()
    local handle, path = scratch()
    for name, call in pairs(calls.receivers(handle)) do
        for _, receiver in ipairs({'text', 42, {}, false}) do
            local message = failure(call, receiver)
            assert(message:find("bad argument #1 to '" .. name .. "' (FILE* expected, got ", 1, true), message)
        end
        local message = failure(call)
        assert(message:find("bad argument #1 to '" .. name .. "' (FILE* expected, got ", 1, true), message)
    end
    assert(io.type(handle) == 'file')
    assert(handle:close() == true)
    os.remove(path)
end

function M.closedHandlesRaiseInBothCallForms()
    local handle, path = scratch()
    assert(handle:close() == true)
    assert(io.type(handle) == 'closed file')
    for _, name in ipairs({'read', 'write', 'seek', 'setvbuf', 'flush', 'lines', 'close'}) do
        local method = handle[name]
        local colon = failure(function()
            local result = handle[name](handle, 'full')
            return result
        end)
        local explicit = failure(method, handle, 'full')
        assert(colon:find('attempt to use a closed file', 1, true), colon)
        assert(explicit:find('attempt to use a closed file', 1, true), explicit)
    end
    os.remove(path)
end

function M.failedCallsKeepTheHandleOpenAndPositioned()
    local handle, path = scratch()
    -- Only mistakes in the first argument: an earlier one may read or write.
    for _, case in ipairs(calls.mistakes(handle)) do
        if case[5] == 1 then
            failure(case[3])
            failure(case[4])
        end
    end
    assert(io.type(handle) == 'file')
    assert(handle:seek('set', 0) == 0)
    assert(handle:read('l') == 'alpha')
    assert(handle.read(handle, 'a') == 'beta')
    assert(handle:close() == true)
    os.remove(path)
end

return M
