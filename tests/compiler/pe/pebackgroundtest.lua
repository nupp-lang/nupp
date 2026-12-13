-- The data a compile off the running task is sent and answers as
-- (`nupp.compiler.pe.background`): what `encode` writes, `decode` reads back
-- as it was.
local test = require("assert")
local background = require("nupp.compiler.pe.background")
local M = {}

local function roundTrip(value)
    return background.decode(background.encode(value))
end

function M.scalarsReadBackAsWritten()
    for _, value in ipairs({true, false, 0, -1, math.maxinteger, math.mininteger, "", "a;b:c{", "\0\255"}) do
        local back = roundTrip(value)
        test.eq(back, value)
        test.eq(math.type(back), math.type(value))
    end
    test.eq(roundTrip(nil), nil)
end

function M.floatsReadBackExactly()
    for _, value in ipairs({0.0, -0.0, 0.1, -1.5, 2 ^ 53 + 2, 5e-324, 1.7976931348623157e308}) do
        local back = roundTrip(value)
        test.eq(math.type(back), "float")
        test.eq(string.format("%a", back), string.format("%a", value), tostring(value))
    end
end

-- `%a` writes these as names `tonumber` does not read.
function M.infinitiesAndNanReadBack()
    test.eq(roundTrip(math.huge), math.huge)
    test.eq(roundTrip(-math.huge), -math.huge)
    local nan = roundTrip(0 / 0)
    test.eq(math.type(nan), "float")
    assert(nan ~= nan, "a NaN reads back as one")
    local options = roundTrip({limit = math.huge, floor = -math.huge, weights = {1.5, 0 / 0}})
    test.eq(options.limit, math.huge)
    test.eq(options.floor, -math.huge)
    test.eq(options.weights[1], 1.5)
    assert(options.weights[2] ~= options.weights[2])
end

function M.tablesReadBackWithTheirKeys()
    local back = roundTrip({key = "k", [1] = {nested = {true, 2.5}}, [2.5] = "float key", [false] = 0})
    test.eq(back.key, "k")
    test.eq(back[1].nested[1], true)
    test.eq(back[1].nested[2], 2.5)
    test.eq(back[2.5], "float key")
    test.eq(back[false], 0)
end

return M
