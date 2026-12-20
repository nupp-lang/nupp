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

function M.bytePatternsAgreeWithTheLuaControlFixtures()
    -- These endpoint and capture packs came from corepattern's string.find
    -- before the standard string operations switched to the AST matcher.
    for _, fixture in ipairs({
        {"ab", "a?ab", 1, {1, 2}},
        {"aaab", "a-", 1, {1, 0}},
        {"axybxb", "a.-b", 1, {1, 4}},
        {"axybxb", "a.*b", 1, {1, 6}},
        {"xaaabx", "(a+)(b)", 1, {2, 5, "aaa", "b"}},
        {"dash-a", "[%-a]+", 1, {2, 2}},
        {"x foo road", "%f[%w]foo%f[%W]", 1, {3, 5}},
        {"x", "%f[%z]", 1, {2, 1}},
        {"x(a(b)c)z", "%b()", 1, {2, 8}},
        {"zaax", "(a)%1", 1, {2, 3, "a"}},
        {"a", "()%1", 1, {}},
        {"a\0b", "a%.b", 1, {}},
        {"a\0b", "a.b", 1, {1, 3}},
        {"a\0b", "%z", 1, {2, 2}},
        {"a\0b", "%Z+", 1, {1, 1}},
        {"xax", "^a", 2, {2, 2}},
        {"ba", "a$", 1, {2, 2}},
        {"aab", "a()b", 1, {2, 3, 3}},
    }) do
        local source, pattern, first, expected = table.unpack(fixture)
        local result = match(source, pattern, false, first)
        if expected[1] == nil then
            assert(result == nil, pattern)
        else
            assert(result and result.first == expected[1] and result.following == expected[2] + 1, pattern)
            for index = 3, #expected do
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

function M.aGreedyByteRunKeepsItsFallbackPositionsInBoundedScratch()
    local subject = string.rep("a", 256) .. "b"
    local ast = assert(parser.parse("a*ab", true, false))
    local account = work.newAccount(10000, 24 * 1024, 100)
    local matched, problem = matcher.find(ast, subject, 1, account)
    assert(problem == nil, problem)
    assert(matched and matched.first == 1 and matched.following == #subject + 1)
end

function M.aLoneGreedyByteClassScansTheFirstRunWithinBudget()
    local ast = assert(parser.parse("%d+", true, false))
    local account = work.newAccount(100, 256, 1)
    local matched, problem = matcher.find(ast, "--12-34", 1, account)
    assert(problem == nil and matched.first == 3 and matched.following == 5)
    assert(account.used == 11)
    matched, problem = matcher.find(ast, "--12-34", 1, work.newAccount(10, 256, 1))
    assert(matched == nil and problem == "pattern exceeds its match work limit")
end

function M.theByteClassScanPollsCancellationWithinItsWorkInterval()
    local ast = assert(parser.parse("%a+", true, false))
    local polls = 0
    local account = work.newAccount(20000, 256, 1, function()
        polls = polls + 1
        return true
    end)
    local matched, problem = matcher.find(ast, string.rep("a", 4096), 1, account)
    assert(matched == nil and problem == "pattern matching was cancelled")
    assert(polls == 1 and account.used == 4096)
end

function M.aLiteralByteSearchPreservesOffsetsAndPollsCancellation()
    local ast = assert(parser.parse("%.", false, false))
    local account = work.newAccount(100, 256, 1)
    local matched, problem = matcher.find(ast, "a.b.c", 3, account)
    assert(problem == nil and matched.first == 4 and matched.following == 5)
    assert(account.used == 3)

    matched, problem = matcher.find(ast, "abcd", 1, work.newAccount(3, 65536, 100))
    assert(matched == nil and problem == "pattern exceeds its match work limit")

    local polls = 0
    account = work.newAccount(5000, 256, 1, function()
        polls = polls + 1
        return true
    end)
    matched, problem = matcher.find(ast, string.rep("a", 4095) .. ".", 1, account)
    assert(matched == nil and problem == "pattern matching was cancelled")
    assert(polls == 1 and account.used == 4096)
end

function M.literalSuffixesCheckOnlyTheEndOfTheSubject()
    local ast = assert(parser.parse("%.nupp$", true, false))
    local source = string.rep("x", 8192) .. ".nupp"
    local result, problem = matcher.find(ast, source, 1, work.newAccount(32, 256, 1))
    assert(problem == nil and result.first == 8193 and result.following == #source + 1)
    assert(not matcher.find(ast, source, 8194, work.newAccount(32, 256, 1)))
    assert(not match("anupx", "%.nupp$", true))
    assert(not match("x.nuppy", "%.nupp$", true))
    assert(match("a.b", "a%.b$", true).first == 1)
end

function M.leadingLiteralScansKeepCapturesAndPollCancellation()
    local pattern = "tag%s*(%b())"
    local subject = string.rep(".", 8192) .. "tag [bad] tag (ok)"
    local ast = assert(parser.parse(pattern, false, false))
    local matched, reason = matcher.find(ast, subject, 1, work.newAccount(9000, 65536, 100))
    assert(matched, reason)
    assert(matched.first == 8203 and matched.following == #subject + 1)
    span(matched, 1, 8207, 8211)
    local account = work.newAccount(20000, 65536, 100, function()
        return true
    end)
    local result, problem = matcher.find(ast, subject, 1, account)
    assert(not result and problem == "pattern matching was cancelled" and account.used == 4096)
end

function M.anchoredRunsDoNotSkipAhead()
    local ast = assert(parser.parse("^[^.]+", true, false))
    local subject = ".root.field"
    local result, problem = matcher.find(ast, subject, 1, work.newAccount(32, 256, 1))
    assert(not result and not problem)
    result, problem = matcher.find(ast, subject, 2, work.newAccount(32, 256, 1))
    assert(result and not problem and result.first == 2 and result.following == 6)
    assert(not match("1a", "^%a+", true))
end

function M.anchoredCapturesCanRejectAMissingLiteralBeforeBuildingTheStack()
    local ast = assert(parser.parse("^(types%.reflect)%.([%w_]+)$", true, false))
    local result, problem = matcher.find(ast, "debug.log", 1, work.newAccount(8, 256, 1))
    assert(not result and not problem)
    result = match("types.reflect.name", "^(types%.reflect)%.([%w_]+)$", true)
    span(result, 1, 1, 14)
    span(result, 2, 15, 19)
    assert(match("z", "^(a*)z", true))
end

return M
