local core = require("nupp.serde.internal.value")
local json = require("serde.json")
local model = require("example.richmodel")

local codec = json.codec(model.policy(true), 2)
local weak = setmetatable({}, {__mode = "k"})

local function populate()
    local binding = model.binding(model.newModel())
    weak[binding.adapter] = true
    codec:decode(binding, '{"identifier":"temporary","created":0}')
end

-- Whether the adapter is still held, asked from a function so no register of
-- this chunk keeps the key `next` answers (see Differences from Lua).
local function retained()
    return next(weak) ~= nil
end

populate()
collectgarbage("collect")
assert(retained(), "the codec did not retain its warm adapter")
codec:clear()
collectgarbage("collect")
collectgarbage("collect")
assert(not retained(), "cleared codec state retained the adapter")

local binding = model.binding(model.newModel())
local source = binding.adapter
local calls = 0
local recursive
local adapter = {
    describe = function(_, direction)
        calls = calls + 1
        codec:decode(recursive, '{"identifier":"recursive","created":0}')
        return source:describe(direction)
    end,
    read = function(_, reader)
        return source:read(reader)
    end,
    write = function(_, value, writer)
        source:write(value, writer)
    end,
}
recursive = setmetatable({adapter = adapter}, core.Bound)
for _ = 1, 2 do
    local ok, problem = pcall(codec.decode, codec, recursive, '{}')
    assert(not ok and tostring(problem):find("recursive JSON extension initialization", 1, true))
end
assert(calls == 1, "recursive initialization was retried")
codec:clear()
print("codec caches release their adapters and refuse recursive initialization")

-- Reusing the binding executes its selected operations without re-entering the
-- generic consumer or probing the extension table on every value.
local extensions = require("nupp.serde.internal.json.extensions")
local scopeType = getmetatable(extensions.scope(model.policy(true), 2))
local resolve = scopeType.resolve
local resolutions, selections = 0, 0
-- The native runtime freezes a table once it is a metatable (Differences from
-- Lua), so only the VM lets the count of resolutions be instrumented.
local counted = pcall(function()
    scopeType.resolve = function(self, ...)
        resolutions = resolutions + 1
        return resolve(self, ...)
    end
end)
local tracked = {
    accept = function(_, consumer, state)
        selections = selections + 1
        return consumer:apply(binding.adapter, state)
    end,
}
local warm = json.codec(model.policy(true), 2)
local input = require("bytes").Buffer.create('{"identifier":"buffer","created":0}')
for _ = 1, 10 do
    local value = warm:decode(tracked, '{"identifier":"warm","created":0}')
    assert(warm:decodebuffer(tracked, input).id == "buffer")
    assert(warm:encode(tracked, value) == '{"identifier":"warm","created":0}')
end
input:close()
if counted then
    scopeType.resolve = resolve
end
assert(
    selections == 2 and (resolutions == 2 or not counted),
    "a warm operation repeated binding or extension selection"
)
warm:clear()

local nested = model.binding(model.newModel())
local active = false
local reentrant = setmetatable(
    {
        adapter = {
            describe = function(_, direction)
                return source:describe(direction)
            end,
            read = function(_, reader)
                if not active then
                    active = true
                    local value = warm:decode(nested, '{"identifier":"inner","created":0}')
                    assert(warm:encode(nested, value) == '{"identifier":"inner","created":0}')
                    active = false
                end

                return source:read(reader)
            end,
            write = function(_, value, writer)
                if not active then
                    active = true
                    local inner = warm:decode(nested, '{"identifier":"inner","created":0}')
                    assert(warm:encode(nested, inner) == '{"identifier":"inner","created":0}')
                    active = false
                end
                source:write(value, writer)
            end,
        }
    },
    core.Bound
)
local outer = warm:decode(reentrant, '{"identifier":"outer","created":0}')
assert(warm:encode(reentrant, outer) == '{"identifier":"outer","created":0}')
