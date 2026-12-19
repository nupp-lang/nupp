local matcher = require("nupp.patterns.internal.matcher")
local parser = require("nupp.patterns.internal.parser")
local work = require("nupp.patterns.internal.work")
local M = {}

local function match(source, pattern, extended, first)
    local ast, diagnostic = parser.parse(pattern, extended, false)
    assert(ast, diagnostic and diagnostic.message)
    local account = work.newAccount(50000, 1024 * 1024, 1000)
    local result, problem = matcher.find(ast, source, first or 1, account)
    assert(problem == nil, problem)

    return result, account
end

local function span(result, capture, first, following)
    local actual = result.spans[capture]
    assert(actual and actual.first == first and actual.following == following, "capture " .. tostring(capture))
end

function M.bytePatternsAgreeWithTheCurrentLuaControl()
    for _, fixture in ipairs({
        {"ab", "a?ab"},
        {"aaab", "a-"},
        {"axybxb", "a.-b"},
        {"axybxb", "a.*b"},
        {"xaaabx", "(a+)(b)"},
        {"dash-a", "[%-a]+"},
        {"x foo road", "%f[%w]foo%f[%W]"},
        {"x", "%f[%z]"},
        {"x(a(b)c)z", "%b()"},
        {"zaax", "(a)%1"},
        {"a", "()%1"},
        {"a\0b", "a%.b"},
        {"a\0b", "a.b"},
        {"a\0b", "%z"},
        {"a\0b", "%Z+"},
        {"xax", "^a", 2},
        {"ba", "a$"},
        {"aab", "a()b"},
    }) do
        local source, pattern, first = fixture[1], fixture[2], fixture[3] or 1
        local expected = table.pack(string.find(source, pattern, first))
        local result = match(source, pattern, false, first)
        if expected[1] == nil then
            assert(result == nil, pattern)
        else
            assert(result and result.first == expected[1] and result.following == expected[2] + 1, pattern)
            for index = 3, expected.n do
                local capture = result.spans[index - 2]
                local value = expected[index]
                assert(capture, pattern)
                if type(value) == "number" then
                    assert(capture.first == value and capture.following == value, pattern)
                else
                    assert(source:sub(capture.first, capture.following - 1) == value, pattern)
                end
            end
        end
    end
end

function M.alternativesBacktrackInSourcePriority()
    local first = match("abc", "%{a|ab}", true)
    assert(first.first == 1 and first.following == 2)
    local next = match("abc", "%{a|ab}c", true)
    assert(next.first == 1 and next.following == 4)
    local restored = match("ax", "%{(a)b|(%a+)}", true)
    assert(restored.spans[1] == nil)
    span(restored, 2, 1, 3)
end

function M.countsAndEmptyRepeatsPreserveLastParticipatingCaptures()
    local repeated = match("abac", "%{%{head=a}|%{tail=b}}+c", true)
    assert(repeated.following == 5)
    span(repeated, 1, 3, 4)
    span(repeated, 2, 2, 3)
    local empty, account = match("b", "%{()|a}%{2}b", true)
    assert(empty.following == 2 and account.used < 100)
    span(empty, 1, 1, 1)
    local range = match("aaaaa", "a%{2,4}a", true)
    assert(range.following == 6)
    assert(match("aaaaa", "a%{6}", true) == nil)
end

function M.workAndScratchRefusalsAreRecoverable()
    local ast = assert(parser.parse("%{ab|a}+c", true, false))
    local result, why = matcher.find(ast, "abac", 1, work.newAccount(1, 10000, 100))
    assert(result == nil and why == "pattern exceeds its match work limit")
    result, why = matcher.find(ast, "abac", 1, work.newAccount(10000, 1, 100))
    assert(result == nil and why == "pattern exceeds its match scratch limit")
    result, why = matcher.find(ast, "abac", 1, work.newAccount(10000, 10000, 0))
    assert(result == nil and why == "pattern exceeds its matcher state limit")
end

function M.regularWorkGrowsWithInputForAFixedExpression()
    local pattern = "^%{a|ab}+c"
    local shorter, short = match(string.rep("a", 8) .. "z", pattern, true)
    local longer, long = match(string.rep("a", 16) .. "z", pattern, true)
    assert(shorter == nil and longer == nil)
    assert(long.used > short.used and long.used <= 2 * short.used)
end

return M
