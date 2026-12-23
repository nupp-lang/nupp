-- The Rust regex crate's own cases, run through the public API: every match
-- of every case with its groups, or the refusal of a pattern that must not
-- compile. The corpus is converted by scripts/convert-regex-corpus.py.
local check = require("assert")
local regex = require("regex")
local paths = require("helpers.paths")

local M = {}

local corpus = assert(loadfile(paths.tests .. "/stdlib/regex/rustcorpus.lua"))()

-- Cases whose expectations depend on what this engine refuses or on a
-- Unicode version other than the one its tables pin.
local SKIP = {}

local function render(spans)
    local parts = {}
    for _, span in ipairs(spans) do
        parts[#parts + 1] = "{" .. table.concat(span, ",") .. "}"
    end

    return "{" .. table.concat(parts, ", ") .. "}"
end

local function run(case)
    local options = {unicode = case.unicode, ignorecase = case.ignorecase}
    local re, problem = regex.trycompile(case.regex, options)
    if case.compiles == false then
        return re == nil, "compiled a pattern that must not compile"
    end
    if re == nil then
        return false, "did not compile: " .. problem.message
    end
    local found = {}
    for m in re:each(case.haystack, (case.start or 0) + 1) do
        if case.limit and #found >= case.limit then
            break
        end
        local span = {}
        for group = 0, re.groups do
            local first, last = m:span(group)
            if first == nil then
                span[#span + 1] = -1
                span[#span + 1] = -1
            else
                span[#span + 1] = first - 1
                span[#span + 1] = last
            end
        end
        found[#found + 1] = span
    end
    local expected = case.matches
    local same = #found == #expected
    for index = 1, #expected do
        local want = expected[index]
        local got = found[index]
        if not got then
            same = false
            break
        end
        -- A case lists only the whole match when it does not test groups.
        for slot = 1, #want do
            if want[slot] ~= got[slot] then
                same = false
            end
        end
    end

    return same, "expected " .. render(expected) .. ", found " .. render(found)
end

function M.everyCaseMatchesAsTheCrateDoes()
    local failures = {}
    local count = 0
    for _, case in ipairs(corpus) do
        if not SKIP[case.name] then
            count = count + 1
            local ok, passed, why = pcall(run, case)
            if not ok then
                failures[#failures + 1] = case.name .. ": raised " .. tostring(passed)
            elseif not passed then
                failures[#failures + 1] = case.name .. " /" .. case.regex .. "/: " .. why
            end
        end
    end
    check(count > 500, "the corpus lost its cases")
    check(#failures == 0, #failures .. " cases failed:\n" .. table.concat(failures, "\n"))
end

return M
