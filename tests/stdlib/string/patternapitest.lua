local api = string
local M = {}

function M.patternsAndStringsReturnTheSameCaptureTuples()
    local source = "%{(a)|%{letter=b}}"
    local compiled = api.pattern(source)
    assert(api.pattern(compiled) == compiled)
    assert(api.pattern(source) == compiled)
    assert(table.isfrozen(compiled) and table.isfrozen(compiled.ast))
    for _, pattern in ipairs({source, compiled}) do
        local first, last, absent, letter = api.find("b", pattern)
        assert(first == 1 and last == 1 and absent == false and letter == "b")
        absent, letter = api.match("b", pattern)
        assert(absent == false and letter == "b")
        local values = api.gmatch("ba", pattern)
        absent, letter = values()
        assert(absent == false and letter == "b")
        local present, missing = values()
        assert(present == "a" and missing == false and values() == nil)
    end
    assert(api.find("%{", "%{", 1, true) == 1)
    local exact = api.pattern("%{", false)
    assert(api.match("{", exact) == "{")
    assert(not pcall(api.find, "{", exact, 1, true))
    assert(not pcall(api.pattern, "%b()", true, false, true))
end

function M.stringMethodsUseTheCanonicalMatcher()
    local source = "%{(a)|%{letter=b}}"
    local first, last, absent, value = ("b"):find(source)
    assert(first == 1 and last == 1 and absent == false and value == "b")
    absent, value = ("b"):match(source)
    assert(absent == false and value == "b")
    local iter = ("b"):gmatch(source)
    absent, value = iter()
    assert(absent == false and value == "b" and iter() == nil)
    local found = {}
    for left, right in ("ba"):gmatch(source) do
        found[#found + 1] = {left, right}
    end
    assert(#found == 2 and found[1][1] == false and found[1][2] == "b")
    assert(found[2][1] == "a" and found[2][2] == false)
    local replaced, count = ("b"):gsub(source, "%2%1")
    assert(replaced == "b" and count == 1)
end

function M.customLimitsRejectOmittedAndUnboundedValues()
    local limits = {
        parse = {sourceBytes = 16, depth = 2, nodes = 12, captures = 2, alternatives = 2, count = 2},
        regularWork = 5,
        legacyWork = 5,
        scratchBytes = 65536,
        matcherStates = 32,
        outputBytes = 16,
        resultCount = 2
    }
    local pattern = api.pattern("%a", nil, nil, nil, limits)
    local ok, why = pcall(api.match, "example", pattern)
    assert(not ok and why == "pattern exceeds its match work limit")
    limits.resultCount = math.huge
    ok, why = pcall(api.pattern, "a", nil, nil, nil, limits)
    assert(not ok and why == "invalid PatternLimits")
    limits.resultCount = nil
    ok, why = pcall(api.pattern, "a", nil, nil, nil, limits)
    assert(not ok and why == "invalid PatternLimits")
end

function M.richResultsExposeNamedAndNumberedCaptures()
    local compiled = api.pattern("%{%{left=a}|%{right=b}}()")
    local found = assert(compiled:exec("-b-"))
    assert(table.isfrozen(found))
    assert(found.first == 2 and found.last == 2 and found.text == "b")
    assert(found:get("left") == false and found:get(1) == false)
    assert(found:get("right") == "b" and found:get(2) == "b")
    assert(found:get(3) == 3 and found:get("unknown") == nil and found:get(4) == nil)
end

function M.defaultCacheEvictsWithoutChangingLivePatterns()
    local live = api.pattern("cache0")
    for index = 1, 64 do
        api.pattern("cache" .. tostring(index))
    end
    assert(api.pattern("cache0") ~= live)
    assert(api.match("cache0", live) == "cache0")
end

function M.reclaimsOnlyUnreachablePatternsUnderRetentionPressure()
    local literal = string.rep("a", 1536)
    collectgarbage("collect")
    local running = collectgarbage("isrunning")
    collectgarbage("stop")
    local ok, problem = pcall(function()
        for index = 1, 64 do
            local source = literal .. "discarded" .. tostring(index)
            assert(api.pattern(source).source == source)
        end
        local retained = {}
        local refused
        for index = 1, 40 do
            local admitted, pattern = pcall(api.pattern, literal .. "retained" .. tostring(index))
            if not admitted then
                refused = pattern
                break
            end
            retained[#retained + 1] = pattern.ast
        end
        assert(#retained > 1 and refused == "pattern exceeds its retention limit")
    end)
    if running then
        collectgarbage("restart")
    end
    collectgarbage("collect")
    assert(ok, problem)
end

function M.unicodeModeUsesScalarsAndReportsBytePositions()
    local words = api.pattern("%a+", true, true)
    assert(words.ast.unicode and words.ast.unicodeVersion == "18.0.0")
    local first, last = api.find("·café১", words)
    assert(first == 3 and last == 7)
    assert(api.match("AΣ", api.pattern("%u+", true, true)) == "AΣ")
    assert(api.match("Σς", api.pattern("%l+", true, true)) == "ς")
    assert(api.match("১", api.pattern("%d", true, true)) == "১")
    assert(api.match("Ｆ", api.pattern("%x", true, true)) == "Ｆ")
    assert(api.match("ב", api.pattern("%w", true, true)) == "ב")
    assert(api.match("•", api.pattern("%p", true, true)) == "•")
    assert(api.match("é", api.pattern("%g", true, true)) == "é")
    assert(api.match(" ", api.pattern("%s", true, true)) == " ")
    assert(api.match("\0", api.pattern("%c", true, true)) == "\0")
    assert(api.match("βγ", api.pattern("[α-ω]+", true, true)) == "βγ")
    assert(api.match("é", api.pattern("é%{1}", true, true)) == "é")
    assert(api.match("é", api.pattern("[%é]", true, true)) == "é")
    assert(api.match("·é!", api.pattern("%f[%a]%a+%f[%A]", true, true)) == "é")
    assert(api.match("«a«b»»", api.pattern("%b«»", true, true)) == "«a«b»»")
    assert(api.match("éé", api.pattern("(é)%1", true, true)) == "é")
    assert(api.match("é", ".") == "\195")
    assert(api.match("é", api.pattern(".", true, true)) == "é")
end

function M.unicodeEmptyMatchesNeverStartInsideScalars()
    local empty = api.pattern("()", true, true)
    local iter = api.gmatch("éΣ", empty)
    assert(iter() == 1 and iter() == 3 and iter() == 5 and iter() == nil)
    local text, count = api.gsub("éΣ", api.pattern("", true, true), ".")
    assert(text == ".é.Σ." and count == 3)
    local ok, why = pcall(api.match, "é", empty, 2)
    assert(not ok and why == "pattern start splits a UTF-8 scalar")
    ok, why = pcall(api.pattern, "\255", true, true)
    assert(not ok and why == "invalid UTF-8 in pattern")
    ok, why = pcall(api.match, "\255", empty)
    assert(not ok and why == "invalid UTF-8 in subject")
end

-- base-passes: anchors and empty-match progress must keep their Lua behavior.
function M.luaAnchorsAndEmptyMatchesProgress()
    assert(api.match("xabc", "^abc", 2) == "abc")
    local anchors = api.gmatch("^^abc", "^+")
    assert(anchors() == "^^" and anchors() == nil)
    local empties = api.gmatch("aa", "()")
    assert(empties() == 1 and empties() == 2 and empties() == 3 and empties() == nil)
    local result, n = api.gsub("ab", "", ".")
    assert(result == ".a.b." and n == 3)
    result, n = api.gsub("ab", "^a", ".")
    assert(result == ".b" and n == 1)
end

-- base-passes: the Lua argument conversions and validation are unchanged.
function M.luaArgumentCoercionAndValidationRemainCompatible()
    assert(api.find(42, 2) == 2)
    assert(api.match(42, 2) == "2")
    local values = api.gmatch(242, 2)
    assert(values() == "2" and values() == "2" and values() == nil)
    local replaced, count = api.gsub(242, 2, 8)
    assert(replaced == "848" and count == 2)
    assert(not pcall(api.match, "a", "a", false))
    assert(not pcall(api.gsub, "a", "b", true))
    assert(not pcall(api.gsub, "a", "b", "c", false))
end

function M.substitutionPreservesAbsentAndPositionValues()
    local source = "%{(a)|%{letter=b}}()"
    local result, n = api.gsub("b", source, "[%1:%2:%3:%0]")
    assert(result == "[:b:2:b]" and n == 1)
    result, n = api.gsub("b", source, {[false] = "absent"})
    assert(result == "absent" and n == 1)
    result, n = api.gsub("b", source, function(absent, letter, at)
        assert(absent == false and letter == "b" and at == 2)
        return api.match("42", "%d+")
    end)
    assert(result == "42" and n == 1)
end

function M.substitutionCallbacksSpendTheEnclosingWorkBudget()
    local limits = {
        parse = {sourceBytes = 64, depth = 8, nodes = 32, captures = 4, alternatives = 4, count = 8},
        regularWork = 100,
        legacyWork = 100,
        scratchBytes = 65536,
        matcherStates = 32,
        outputBytes = 1024,
        resultCount = 2
    }
    local pattern = api.pattern("x", nil, nil, nil, limits)
    local text = string.rep("a", 128)
    assert(api.match(text, "%a+") == text)
    local ok, why = pcall(api.gsub, "x", pattern, function()
        return api.match(text, "%a+")
    end)
    assert(not ok and why == "pattern exceeds its match work limit")
end

return M
