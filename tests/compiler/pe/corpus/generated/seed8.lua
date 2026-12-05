-- Shrunk from generated program 8, which failed the refused route:
-- evaluate: unsupported use of a value that may be nil at 11:19 in f3
return {
    seed = 8,
    entry = "f3",
    inputs = {{0}},
    expected = {"integer:0"},
    nupp = [[
local function f2(p9: int64): int64
    return 0
end

local function f3(p10: int64): int64
    local v14: int64 = p10
    for i17 = 0, 0, 1 do
        p10 = i17
    end
    for i19 = 0, 0, 3 do
        v14 = f2((v14 + v14))
    end
    return 0
end
]],
    lua = [[
local function f2(p9)
    return 0
end

local function f3(p10)
    local v14 = p10
    for i17 = 0, 0, 1 do
        do
            p10 = i17
        end
        ::continue1::
    end
    for i19 = 0, 0, 3 do
        do
            v14 = f2((v14 + v14))
        end
        ::continue2::
    end
    return 0
end

return f3
]]
}
