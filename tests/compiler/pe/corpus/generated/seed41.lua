-- Shrunk from generated program 41, which failed the refused route:
-- C:/projects/wt/typedfix/src/nupp/compiler/pe/evaluate.nupp:3874: an unknown test where every input is known
return {
    seed = 41,
    entry = "f3",
    inputs = {{1}},
    expected = {"boolean:false"},
    nupp = [[
local function f1(n: int64, p1: boolean, p2: int64): int64
    if n <= 0 then
        return 0
    end
    local c12: int64 = 0
    repeat
        c12 = c12 + 1
        continue
    until c12 >= 1
    return 0
end

local function f3(p19: int64): boolean
    for i20 = 0, 0, 2 do
        if (0 > f1((p19 & 7), false, 0)) then
        end
    end
    return false
end
]],
    lua = [[
local function f1(n, p1, p2)
    if n <= 0 then
        return 0
    end
    local c12 = 0
    repeat
        c12 = c12 + 1
        do
            goto continue1
        end
        ::continue1::
    until c12 >= 1
    return 0
end

local function f3(p19)
    for i20 = 0, 0, 2 do
        do
            if (0 > f1((p19 & 7), false, 0)) then
            end
        end
        ::continue2::
    end
    return false
end

return f3
]]
}
