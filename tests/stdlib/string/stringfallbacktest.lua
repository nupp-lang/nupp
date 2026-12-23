-- The string helpers a program built by a compiler older than their core
-- calls reaches (nupp.runtime.stringfallback) answer as the core's calls do.
-- A Lua chunk's string methods are the string metatable's, so the core's
-- answers here come through the library values too.
local fallback = require("nupp.runtime.stringfallback")
local M = {}

local function same(a, b)
    if #a ~= #b then
        return false
    end
    for index = 1, #a do
        if a[index] ~= b[index] then
            return false
        end
    end

    return true
end

local SUBJECTS = {
    "",
    "a",
    "abcabcabc",
    "a,,b,",
    " \t x y \n",
    "\u{3000}x\u{2029}\u{e9}",
    "\x80\xc0\xaf\xe2\x82\xff",
    "\u{a0}\u{85}a\u{1680}",
    string.rep("ab", 40) .. "c",
}
local NEEDLES = {"", "a", "b", ",", "abc", "bc", "x", "\xe2", "c", "\u{e9}x"}

function M.searchesAndCutsAnswerAsTheCore()
    for _, s in ipairs(SUBJECTS) do
        for _, x in ipairs(NEEDLES) do
            for _, init in ipairs({-100, -3, -1, 0, 1, 2, 5, 90}) do
                assert(fallback.index(s, x, init) == s:index(x, init), s .. "|" .. x .. "|" .. init)
                assert(fallback.rindex(s, x, init) == s:rindex(x, init), s .. "|" .. x .. "|" .. init)
            end
            assert(fallback.index(s, x) == s:index(x))
            assert(fallback.rindex(s, x) == s:rindex(x))
            assert(fallback.has(s, x) == s:has(x))
            assert(fallback.startswith(s, x) == s:startswith(x))
            assert(fallback.endswith(s, x) == s:endswith(x))
            local a, b = fallback.cutprefix(s, x)
            local c, d = s:cutprefix(x)
            assert(a == c and b == d)
            a, b = fallback.cutsuffix(s, x)
            c, d = s:cutsuffix(x)
            assert(a == c and b == d)
        end
    end
end

function M.replaceSplitAndCountAnswerAsTheCore()
    for _, s in ipairs(SUBJECTS) do
        for _, x in ipairs(NEEDLES) do
            if x ~= "" then
                for _, n in ipairs({0, 1, 2}) do
                    local r1, n1 = fallback.replace(s, x, "<>", n)
                    local r2, n2 = s:replace(x, "<>", n)
                    assert(r1 == r2 and n1 == n2, s .. "|" .. x)
                    if n > 0 then
                        assert(same(fallback.split(s, x, n), s:split(x, n)))
                    end
                end
                assert(same(fallback.split(s, x), s:split(x)))
                assert(fallback.count(s, x) == s:count(x))
            end
        end
    end
    assert(not pcall(fallback.split, "a", ""))
    assert(not pcall(fallback.replace, "a", "", "b"))
    assert(not pcall(fallback.count, "a", ""))
end

function M.trimsAndFieldsAnswerAsTheCore()
    for _, s in ipairs(SUBJECTS) do
        for _, x in ipairs(NEEDLES) do
            assert(fallback.trim(s, x) == s:trim(x), s .. "|" .. x)
            assert(fallback.trimstart(s, x) == s:trimstart(x))
            assert(fallback.trimend(s, x) == s:trimend(x))
        end
        assert(same(fallback.fields(s), s:fields()))
        assert(fallback.trim(s) == s:trim())
        assert(fallback.trimstart(s) == s:trimstart())
        assert(fallback.trimend(s) == s:trimend())
    end
end

function M.decodingAndEncodingAnswerAsTheCore()
    for _, s in ipairs(SUBJECTS) do
        local at = 1
        for offset, code in s:codes() do
            assert(offset == at)
            local decoded, width = fallback.decode(s, offset)
            assert(decoded == code)
            at = at + width
        end
        assert(at == #s + 1)
    end
    assert(fallback.fromcodes(0x61, 0xe9, 0x20ac, 0x1f600) == string.fromcodes(0x61, 0xe9, 0x20ac, 0x1f600))
    assert(not pcall(fallback.fromcodes, 0xd800))
end

return M
