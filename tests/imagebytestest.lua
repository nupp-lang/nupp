local bytes = require("nupp.compiler.vm.imagebytes")
local M = {}

local function hex(value)
    return (value:gsub(".", function(c)
        return string.format("%02x", c:byte())
    end))
end

local function refuses(action, message)
    local ok, problem = pcall(action)
    assert(not ok, "accepted an invalid byte encoding")
    assert(tostring(problem):find(message, 1, true), tostring(problem))
end

function M.wordsAndShiftedVarintsKeepExactBoundaries()
    for _, row in ipairs({
        {0, "00000000", "01"},
        {126, "7e000000", "7f"},
        {127, "7f000000", "8001"},
        {255, "ff000000", "8002"},
        {16382, "fe3f0000", "ff7f"},
        {16383, "ff3f0000", "808001"},
        {4294967294, "feffffff", "ffffffff0f"},
        {4294967295, "ffffffff", "00"},
    }) do
        assert(hex(bytes.wordbytes(row[1])) == row[2])
        assert(hex(bytes.varint(row[1])) == row[3])
    end
end

function M.wideIntegersRetainExactTextAndNumberRules()
    for _, row in ipairs({
        {"0", "0000000000000000"},
        {"+65536", "0000010000000000"},
        {"-1", "ffffffffffffffff"},
        {"9223372036854775807", "ffffffffffffff7f"},
        {"-9223372036854775808", "0000000000000080"},
        {"18446744073709551615", "ffffffffffffffff"},
        {"0x0123456789abcdef", "efcdab8967452301"},
        {"-0X8000000000000000", "0000000000000080"},
    }) do
        assert(hex(bytes.widetextbytes(row[1])) == row[2])
    end
    for _, row in ipairs({
        {0, "0000000000000000"},
        {-1, "ffffffffffffffff"},
        {4294967296, "0000000001000000"},
        {9007199254740991, "ffffffffffff1f00"},
        {-9007199254740991, "010000000000e0ff"},
    }) do
        assert(hex(bytes.widebytes(row[1])) == row[2])
    end
    for _, invalid in ipairs({"", "+", "0x", "1.5", "0xg", "12x", "18446744073709551616", "-0x10000000000000000"}) do
        refuses(
            function()
                bytes.widetextbytes(invalid)
            end,
            "wide literal"
        )
    end
    for _, invalid in ipairs({0.5, 9007199254740992, -9007199254740992, math.huge, 0 / 0}) do
        refuses(
            function()
                bytes.widebytes(invalid)
            end,
            "outside the exact integer range"
        )
    end
end

function M.binary64KeepsSpecialValuesAndExactMantissas()
    for _, row in ipairs({
        {0.0, "0000000000000000"},
        {-0.0, "0000000000000080"},
        {1, "000000000000f03f"},
        {-1, "000000000000f0bf"},
        {1 + 2 ^ -52, "010000000000f03f"},
        {2 ^ -1074, "0100000000000000"},
        {2 ^ -1022, "0000000000001000"},
        {(2 - 2 ^ -52) * 2 ^ 1023, "ffffffffffffef7f"},
        {math.huge, "000000000000f07f"},
        {-math.huge, "000000000000f0ff"},
        {0 / 0, "000000000000f87f"},
    }) do
        assert(hex(bytes.floatbytes(row[1])) == row[2], row[2])
    end
end

return M
