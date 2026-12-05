-- Shrunk from generated program 3, which failed the refused route:
-- evaluate: unsupported operator - on nil and int64 in f1
return {
    seed = 3,
    entry = "f1",
    inputs = {{0, 0, 0}},
    expected = {"integer:0"},
    nupp = [[
local function f1(p1: int64, p2: int64, p3: int64): int64
    for i4 = 0, ((0 & 15) - 4), 1 do
        local b6: boolean = (0.0 < (p1 / p3))
    end
    return 0
end
]],
    lua = [[
local function f1(p1, p2, p3)
    for i4 = 0, ((0 & 15) - 4), 1 do
        do
            local b6 = (0.0 < (p1 / p3))
        end
        ::continue1::
    end
    return 0
end

return f1
]]
}
