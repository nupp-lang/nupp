-- Shrunk from generated program 238, which failed the specialized route:
-- f2 with parameter 1 = integer:0(integer:0, integer:0): got boolean:true, want boolean:false
return {
    seed = 238,
    entry = "f2",
    inputs = {{0, 0}},
    expected = {"boolean:false"},
    nupp = [[
local function f1(p1: int64, p2: boolean, p3: int64): boolean
    for i4 = 0, 0, (-2) do
        for i6 = 0, 0, 1 do
        end
    end
    return p2
end

local function f2(p8: int64, p9: int64): boolean
    local c12: int64 = 0
    while c12 < 1 and f1(p8, true, 0) do
        c12 = c12 + 1
        return false
    end
    return true
end
]],
    lua = [[
local function f1(p1, p2, p3)
    for i4 = 0, 0, (-2) do
        do
            for i6 = 0, 0, 1 do
                do
                end
                ::continue2::
            end
        end
        ::continue1::
    end
    return p2
end

local function f2(p8, p9)
    local c12 = 0
    while c12 < 1 and f1(p8, true, 0) do
        c12 = c12 + 1
        do
            return false
        end
        ::continue3::
    end
    return true
end

return f2
]]
}
