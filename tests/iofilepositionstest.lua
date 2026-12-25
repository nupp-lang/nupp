-- Receiver and argument positions of real file handles' errors, called as a
-- method and with the receiver written out. Lua counts a method call's
-- receiver out of the argument number, so the same mistake is argument #1 as
-- a method and #2 with an explicit receiver. A host that cannot name the call
-- (no debug.getinfo namewhat) reports the method numbering for both.
-- The calls live in tests/helpers/iofilecalls.lua, a chunk that asks for no
-- call names itself. Below them, the same errors from a process's file methods
-- (io.internal.fileformat), and the paths `open` takes.
local calls = require('helpers.iofilecalls')
local file = require('io.internal.fileformat')
local namespace = require('nupp.runtime.standardio')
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

-- A process's file methods, over io.internal.fileformat ----------------------

local Process = {}
function Process:seek(direction, offset)
    local result, problem = file.seek(self, direction, offset)
    return result, problem
end

function Process:setvbuf(mode, size)
    local result, problem = file.setvbuf(self, mode, size)
    return result, problem
end

local child = setmetatable({state = {reaped = false}}, {__index = Process})

function M.processOptionErrorsKeepAvailableCallFormAndExactDetail()
    local info = debug.getinfo(1, 'n')
    local capable = info ~= nil and info.namewhat ~= nil
    local colon = failure(function()
        local result = child:seek('bogus');
        return result
    end)
    local dot = failure(function()
        local result = child.seek(child, 'bogus');
        return result
    end)
    assert(colon:find("bad argument #1 to 'seek' (invalid option 'bogus')", 1, true), colon)
    assert(
        dot:find("bad argument #" .. (capable and '2' or '1') .. " to 'seek' (invalid option 'bogus')", 1, true),
        dot
    )
    colon = failure(function()
        local result = child:setvbuf('bogus');
        return result
    end)
    dot = failure(function()
        local result = child.setvbuf(child, 'bogus');
        return result
    end)
    assert(colon:find("bad argument #1 to 'setvbuf' (invalid option 'bogus')", 1, true), colon)
    assert(
        dot:find("bad argument #" .. (capable and '2' or '1') .. " to 'setvbuf' (invalid option 'bogus')", 1, true),
        dot
    )
end

function M.processFileValidationPreservesValidResultsAndOffsetSlots()
    local info = debug.getinfo(1, 'n')
    local capable = info ~= nil and info.namewhat ~= nil
    local result, message = child:seek('cur', 0)
    assert(result == nil and message == 'Illegal seek')
    assert(child:setvbuf('full', 128) == true)
    local bad = failure(function()
        local result = child.seek(child, 'cur', false);
        return result
    end)
    assert(bad:find("bad argument #" .. (capable and '3' or '2') .. " to 'seek' (number expected)", 1, true), bad)
end

function M.protectedAndTailCallerNamesRemainTruthfulToHostCapability()
    local info = debug.getinfo(1, 'n')
    local capable = info ~= nil and info.namewhat ~= nil
    local ok, message = pcall(child.seek, child, 'bogus')
    assert(not ok)
    local expected = capable and "bad argument #2 to '?'" or "bad argument #1 to 'seek'"
    assert(message:find(expected, 1, true), message)
    message = failure(function()
        return child:seek('bogus')
    end)
    assert(message:find(expected, 1, true), message)
    ok, message = pcall(child.setvbuf, child, 'bogus', 128)
    assert(not ok)
    expected = capable and "bad argument #2 to '?'" or "bad argument #1 to 'setvbuf'"
    assert(message:find(expected, 1, true), message)
    message = failure(function()
        return child:setvbuf('bogus', 128)
    end)
    assert(message:find(expected, 1, true), message)
end

function M.optionErrorsNameTheExactPublicCallerLine()
    local line
    for _, action in ipairs({
        function()
            line = debug.getinfo(1, 'l').currentline
            local result = child:seek('bogus');
            return result
        end,
        function()
            line = debug.getinfo(1, 'l').currentline
            local result = child:setvbuf('bogus', 128);
            return result
        end
    }) do
        line = nil
        local message = failure(action)
        if type(line) == 'number' and line > 0 then
            local expected = 'iofilepositionstest.lua:' .. tostring(line + 1) .. ': '
            assert(message:find(expected, 1, true), message)
        end
    end
end

-- Paths `open` takes ----------------------------------------------------------

function M.malformedTablePathPreservesMainWrapperBehavior()
    local ok, message = pcall(namespace.open, {}, 'r')
    assert(not ok and type(message) == 'string')
    assert(message:find('nil value', 1, true), message)
end

function M.stringAndDuckPathKeepSharedOpenBehavior()
    local path = os.tmpname()
    local ok, message = pcall(function()
        local file = assert(namespace.open(path, 'wb'))
        assert(file:write('path-control'))
        assert(file:close())
        local pathlike = {
            tostring = function()
                return path
            end
        }
        file = assert(namespace.open(pathlike, 'rb'))
        assert(file:read('*a') == 'path-control')
        assert(file:close())
    end)
    os.remove(path)
    assert(ok, message)
end

return M
