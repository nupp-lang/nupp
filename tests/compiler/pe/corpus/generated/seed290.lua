-- Shrunk from generated program 290, which failed the refused route:
-- table: 0x22431974dc0
return {
    seed = 290,
    entry = "f3",
    inputs = {{100, 7}, {9223372036854775806, 7}, {-9223372036854775807, 9007199254740993}, {100, -3}},
    expected = {"boolean:true", "boolean:true", "boolean:true", "boolean:true"},
    nupp = [[
local function f1(n: int64, p1: int64, p2: int64): boolean
    if n <= 0 then
        return (((p2 <= math.maxinteger) and true) and ((p2 * 64) == (~p1)))
    end
    local v3: int64 = ((((p2 * p1) << 35) & (((-1) >> 42) >> 15)) // (-7))
    if (v3 >= (255 ~ p1)) then
        if true then
            local c4: int64 = 0
            repeat
                c4 = c4 + 1
                v3 = 1000
            until c4 >= 2
            local v5: int64 = p1
        end
        v3 = p2
    end
    return true
end

local function f2(n: int64, p6: int64, p7: int64): int64
    if n <= 0 then
        return (1 << 57)
    end
    local c8: int64 = 0
    repeat
        c8 = c8 + 1
        if f1((p7 & 7), 65536, ((p7 ~ p7) * p6)) then
            local c9: int64 = 0
            while c9 < 2 do
                c9 = c9 + 1
                local v10: int64 = ((n + (-100)) >> 33)
            end
        else
            p6 = (~(9223372036854775807 | ((10 << 58) >> 12)))
            local c11: int64 = 0
            while c11 < 6 and ((false == true) or ((255 > (-2)) or f1((n & 7), n, p6))) do
                c11 = c11 + 1
                local v12: int64 = p7
            end
        end
    until c8 >= 5
    p6 = (~p7)
    for i13 = (-1), ((((-(math.mininteger * p6)) + (5 << 49)) & 15) - 4), (-2) do
        break
    end
    local c14: int64 = 0
    repeat
        c14 = c14 + 1
        for i15 = (-1), (((((p6 & 10) // (((n * p7) & 7) + 1)) - p6) & 15) - 4), 1 do
            break
        end
        local v16: int64 = p7
        continue
    until c14 >= 3
    return p6
end

local function f3(p17: int64, p18: int64): boolean
    local c19: int64 = 0
    repeat
        c19 = c19 + 1
        if false then
            local b20: boolean = false
        end
        local v21: int64 = (((p18 // (-7)) << 21) >> 47)
        if true then
            local c22: int64 = 0
            while c22 < 6 do
                c22 = c22 + 1
                local x23: float64 = ((-1e-300) * ((-(p18 / 7)) + (f2(((-2) & 7), p17, p17) / p17)))
            end
        end
        if ((((p17 << 9) - (123456789 // (-7))) | p18) ~= ((123456789 + (-2)) - (p18 - (v21 ~ v21)))) then
            if (v21 == 1.5) then
                local v24: int64 = 10
            else
                p18 = v21
            end
            p18 = p18
        end
    until c19 >= 5
    local c25: int64 = 0
    repeat
        c25 = c25 + 1
        p18 = p18
    until c25 >= 1 or (((p17 + p17) // (((p17 % ((p17 & 7) + 1)) & 7) + 1)) <= ((64 + 123456789) + f2((p18 & 7), p18, p18)))
    for i26 = (-2), ((p18 & 15) - 4), (-2) do
        if f1(((f2(((~i26) & 7), p17, f2((3 & 7), math.maxinteger, i26)) & (-2)) & 7), (p18 * ((i26 >> 52) - p17)), 255) then
            if (p18 < (((1000 & i26) << 28) - p17)) then
                local v27: int64 = i26
            else
                continue
            end
        end
        local x28: float64 = (f2((p17 & 7), (i26 * p17), p17) / ((-1) - i26))
        local v29: int64 = 3
    end
    return true
end
]],
    lua = [[
local function f1(n, p1, p2)
    if n <= 0 then
        return (((p2 <= math.maxinteger) and true) and ((p2 * 64) == (~p1)))
    end
    local v3 = ((((p2 * p1) << 35) & (((-1) >> 42) >> 15)) // (-7))
    if (v3 >= (255 ~ p1)) then
        if true then
            local c4 = 0
            repeat
                c4 = c4 + 1
                do
                    v3 = 1000
                end
                ::continue1::
            until c4 >= 2
            local v5 = p1
        end
        v3 = p2
    end
    return true
end

local function f2(n, p6, p7)
    if n <= 0 then
        return (1 << 57)
    end
    local c8 = 0
    repeat
        c8 = c8 + 1
        do
            if f1((p7 & 7), 65536, ((p7 ~ p7) * p6)) then
                local c9 = 0
                while c9 < 2 do
                    c9 = c9 + 1
                    do
                        local v10 = ((n + (-100)) >> 33)
                    end
                    ::continue3::
                end
            else
                p6 = (~(9223372036854775807 | ((10 << 58) >> 12)))
                local c11 = 0
                while c11 < 6 and ((false == true) or ((255 > (-2)) or f1((n & 7), n, p6))) do
                    c11 = c11 + 1
                    do
                        local v12 = p7
                    end
                    ::continue4::
                end
            end
        end
        ::continue2::
    until c8 >= 5
    p6 = (~p7)
    for i13 = (-1), ((((-(math.mininteger * p6)) + (5 << 49)) & 15) - 4), (-2) do
        do
            break
        end
        ::continue5::
    end
    local c14 = 0
    repeat
        c14 = c14 + 1
        do
            for i15 = (-1), (((((p6 & 10) // (((n * p7) & 7) + 1)) - p6) & 15) - 4), 1 do
                do
                    break
                end
                ::continue7::
            end
            local v16 = p7
            goto continue6
        end
        ::continue6::
    until c14 >= 3
    return p6
end

local function f3(p17, p18)
    local c19 = 0
    repeat
        c19 = c19 + 1
        do
            if false then
                local b20 = false
            end
            local v21 = (((p18 // (-7)) << 21) >> 47)
            if true then
                local c22 = 0
                while c22 < 6 do
                    c22 = c22 + 1
                    do
                        local x23 = ((-1e-300) * ((-(p18 / 7)) + (f2(((-2) & 7), p17, p17) / p17)))
                    end
                    ::continue9::
                end
            end
            if ((((p17 << 9) - (123456789 // (-7))) | p18) ~= ((123456789 + (-2)) - (p18 - (v21 ~ v21)))) then
                if (v21 == 1.5) then
                    local v24 = 10
                else
                    p18 = v21
                end
                p18 = p18
            end
        end
        ::continue8::
    until c19 >= 5
    local c25 = 0
    repeat
        c25 = c25 + 1
        do
            p18 = p18
        end
        ::continue10::
    until c25 >= 1 or (((p17 + p17) // (((p17 % ((p17 & 7) + 1)) & 7) + 1)) <= ((64 + 123456789) + f2((p18 & 7), p18, p18)))
    for i26 = (-2), ((p18 & 15) - 4), (-2) do
        do
            if f1(((f2(((~i26) & 7), p17, f2((3 & 7), math.maxinteger, i26)) & (-2)) & 7), (p18 * ((i26 >> 52) - p17)), 255) then
                if (p18 < (((1000 & i26) << 28) - p17)) then
                    local v27 = i26
                else
                    goto continue11
                end
            end
            local x28 = (f2((p17 & 7), (i26 * p17), p17) / ((-1) - i26))
            local v29 = 3
        end
        ::continue11::
    end
    return true
end

return f3
]]
}
