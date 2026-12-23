-- Test strength: a new test case must fail on the base, or it tests nothing
-- the change did. This finds the new cases; CI's `Test strength` job runs
-- each on the base commit's compiler with the change's test files over the
-- base's (scripts/test-strength).

local regex = require("regex")
local TESTSTESTPATTERN = regex.compile([[(?s)^tests/.*?([A-Za-z0-9_]+test)\.lua$]])
local TESTSTESTPATTERN2 = regex.compile([[(?s)^tests/.*?([A-Za-z0-9_]+test)\.nupp$]])
local TOPPATTERN = regex.compile([[^([^/]+)/]])
local NAMEPATTERN = regex.compile([=[^function M\.([A-Za-z0-9_]+)[[:space:]]*\(]=])
local REASONPATTERN = regex.compile([=[(?s)^[[:space:]]*--[[:space:]]*base-passes:[[:space:]]*([^[:space:]].*)$]=])

local change = dofile("scripts/authorchecks/change.lua")
local M = {}

local function suiteOf(path)
    -- The runner finds a suite by its file name anywhere under tests/,
    -- top level included.
    return TESTSTESTPATTERN:find(path)?.:get(1) or TESTSTESTPATTERN2:find(path)?.:get(1)
end

local IGNORED_TOP = {docs = true, specs = true}

--- Whether a change touches anything but tests, docs and specs: what a new
--- case could fail on.
function M.touchesCode(c)
    for _, file in ipairs(c.files) do
        local path = file.path or file.old
        local top = TOPPATTERN:find(path)?.:get(1)
        if not path:startswith("tests/") and not IGNORED_TOP[top or ""] and not path:endswith(".md") then
            return true
        end
    end

    return false
end

--- The cases change `c` adds, as `SUITE/CASE` strings in diff order, and
--- the ones marked `-- base-passes: REASON` on the line above, as
--- `{case, reason}`.
function M.newCases(c)
    local cases, marked = {}, {}
    for _, file in ipairs(c.files) do
        local suite = file.path and suiteOf(file.path)
        if suite and #file.added > 0 then
            local before = {}
            local baseText = file.old and c.base(file.old)
            for _, line in ipairs(baseText and change.lines(baseText) or {}) do
                local name = NAMEPATTERN:find(line)?.:get(1)
                if name then
                    before[name] = true
                end
            end
            local lines = change.lines(c.head(file.path) or "")
            for _, entry in ipairs(file.added) do
                local name = NAMEPATTERN:find(entry.text)?.:get(1)
                if name and not before[name] then
                    local above = lines[entry.line - 1] or ""
                    local reason = REASONPATTERN:find(above)?.:get(1)
                    if reason then
                        marked[#marked + 1] = {case = suite .. "/" .. name, reason = reason}
                    else
                        cases[#cases + 1] = suite .. "/" .. name
                    end
                end
            end
        end
    end

    return cases, marked
end

--- The row: the new cases, which CI runs on the base. `ctx.listTo`, when
--- set, is a file to write the cases to, one a line, for that job.
function M.check(c, ctx)
    local cases, marked = M.newCases(c)
    local notes = {}
    for _, entry in ipairs(marked) do
        notes[#notes + 1] = entry.case .. " passes on the base: " .. entry.reason
    end
    local touches = M.touchesCode(c)
    if ctx.listTo then
        local handle = assert(io.open(ctx.listTo, "wb"))
        if touches then
            for _, case in ipairs(cases) do
                handle:write(case, "\n")
            end
        end
        handle:close()
    end
    if #cases == 0 then
        notes[#notes + 1] = "no new case"
        return {notes = notes}
    elseif not touches then
        notes[#notes + 1] = "the change touches only tests, docs and specs, so its new cases have nothing to fail on"
        return {notes = notes}
    end
    notes[#notes + 1] = #cases .. " new cases: " .. table.concat(cases, ", ")

    return {notRun = "CI's Test strength job runs the new cases on the base", notes = notes}
end

--- The diff coverage row, which waits on coverage of Nupp's own sources.
function M.coverage()
    return {
        notRun = "nupp test --coverage records no file on this repository's own suites, so there is no diff coverage yet",
    }
end

return M
