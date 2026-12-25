-- File method calls in both call forms, for tests/iofilepositionstest.nupp.
-- This chunk makes no tail call and never calls debug.getinfo, so the call
-- names its errors report come from the chunk's own call rows and not from
-- anything the chunk asks for itself. Keep it that way.
local M = {}

-- By method name, the mistake, then a call making it as a method and with
-- the receiver written out, and the argument it is as a method.
function M.mistakes(handle)
    return {
        {
            'seek',
            "invalid option 'bogus'",
            function()
                local result = handle:seek('bogus')
                return result
            end,
            function()
                local result = handle.seek(handle, 'bogus')
                return result
            end,
            1
        },
        {
            'seek',
            'number expected, got table',
            function()
                local result = handle:seek('cur', {})
                return result
            end,
            function()
                local result = handle.seek(handle, 'cur', {})
                return result
            end,
            2
        },
        {
            'setvbuf',
            "invalid option 'bogus'",
            function()
                local result = handle:setvbuf('bogus')
                return result
            end,
            function()
                local result = handle.setvbuf(handle, 'bogus')
                return result
            end,
            1
        },
        {
            'read',
            'invalid format',
            function()
                local result = handle:read('x')
                return result
            end,
            function()
                local result = handle.read(handle, 'x')
                return result
            end,
            1
        },
        {
            'read',
            'invalid format',
            function()
                local result = handle:read('l', 'x')
                return result
            end,
            function()
                local result = handle.read(handle, 'l', 'x')
                return result
            end,
            2
        },
        {
            'write',
            'string expected, got table',
            function()
                local result = handle:write({})
                return result
            end,
            function()
                local result = handle.write(handle, {})
                return result
            end,
            1
        },
        {
            'write',
            'string expected, got table',
            function()
                local result = handle:write('a', {})
                return result
            end,
            function()
                local result = handle.write(handle, 'a', {})
                return result
            end,
            2
        }
    }
end

-- By method name, a call handing that method `receiver` as its self.
function M.receivers(handle)
    return {
        read = function(receiver)
            local result = handle.read(receiver, 'l')
            return result
        end,
        write = function(receiver)
            local result = handle.write(receiver, 'x')
            return result
        end,
        seek = function(receiver)
            local result = handle.seek(receiver, 'set')
            return result
        end,
        setvbuf = function(receiver)
            local result = handle.setvbuf(receiver, 'no')
            return result
        end,
        flush = function(receiver)
            local result = handle.flush(receiver)
            return result
        end,
        close = function(receiver)
            local result = handle.close(receiver)
            return result
        end,
        lines = function(receiver)
            local result = handle.lines(receiver)
            return result
        end
    }
end

return M
