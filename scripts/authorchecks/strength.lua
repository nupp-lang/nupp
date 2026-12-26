-- Test strength: a new test case must fail on the base, or it tests nothing
-- the change did. This finds the new cases; CI's `Test strength` job runs
-- each on the base commit's compiler with the change's test files over the
-- base's (scripts/test-strength).

local change = dofile("scripts/authorchecks/change.lua")
local M = {}

local function suiteOf(path)
    -- The runner finds a suite by its file name anywhere under tests/,
    -- top level included.
    return path:match("^tests/.-([%w_]+test)%.lua$") or path:match("^tests/.-([%w_]+test)%.nupp$")
end

local IGNORED_TOP = {docs = true, specs = true}

--- Whether a change touches anything but tests, docs and specs: what a new
--- case could fail on.
function M.touchesCode(c)
    for _, file in ipairs(c.files) do
        local path = file.path or file.old
        local top = path:match("^([^/]+)/")
        if not path:match("^tests/") and not IGNORED_TOP[top or ""] and not path:match("%.md$") then
            return true
        end
    end

    return false
end

local WORDS = {["and"] = true, ["or"] = true, ["not"] = true, ["true"] = true, ["false"] = true}

--- What a case claims, whatever names its helpers have: its strings and
--- numbers, its comparisons, and its `not`, `and`, `or`, `true` and `false`,
--- in order. Quotes, escapes, spacing, comments, annotations and the names
--- of calls are left out, so porting a case keeps its claims and changing
--- what it asserts does not.
function M.claims(body)
    local out = {}
    local at = 1

    local function keep(text)
        out[#out + 1] = (text:gsub("[\\\"'%s]", ""))
    end

    while at <= #body do
        local level = body:match("^%-%-%[(=*)%[", at) or body:match("^%[(=*)%[", at)
        local quote = body:match("^[\"']", at)
        local word = body:match("^[%w_]+", at)
        local operator = body:match("^[=~<>]=", at) or body:match("^[<>]", at)
        if level then
            local stop = "]" .. level .. "]"
            local _, last = body:find(stop, at, true)
            if body:sub(at, at) == "[" then
                keep(body:sub(at + 2 + #level, (last or #body) - #stop))
            end
            at = (last or #body) + 1
        elseif body:match("^%-%-", at) then
            at = body:find("\n", at, true) or #body + 1
        elseif quote then
            local last = at + 1
            while last <= #body and body:sub(last, last) ~= quote do
                last = last + (body:sub(last, last) == "\\" and 2 or 1)
            end
            keep(body:sub(at + 1, last - 1))
            at = last + 1
        elseif word then
            if WORDS[word] or word:match("^%d") then
                out[#out + 1] = word
            end
            at = at + #word
        elseif operator then
            out[#out + 1] = operator
            at = at + #operator
        else
            at = at + 1
        end
    end

    return table.concat(out, "\n")
end

-- The claims of each case `text` holds, by its name.
local function claimsOf(text)
    local cases, name, body = {}, nil, nil
    for _, line in ipairs(change.lines(text or "")) do
        local starts = line:match("^function M%.([%w_]+)%s*%(")
        if starts then
            name, body = starts, {}
        elseif name and line:match("^end%s*$") then
            cases[name] = M.claims(table.concat(body, "\n"))
            name = nil
        elseif name then
            body[#body + 1] = line
        end
    end

    return cases
end

-- What each case the change takes out of a suite file claimed, by its name:
-- a list, since two suites may share a case's name.
local function removedClaims(c)
    local removed = {}
    for _, file in ipairs(c.files) do
        if file.old and suiteOf(file.old) then
            local claims
            for _, entry in ipairs(file.removed) do
                local name = entry.text:match("^function M%.([%w_]+)%s*%(")
                if name then
                    claims = claims or claimsOf(c.base(file.old))
                    removed[name] = removed[name] or {}
                    table.insert(removed[name], claims[name])
                end
            end
        end
    end

    return removed
end

--- The cases change `c` adds, as `SUITE/CASE` strings in diff order, and
--- the ones marked `-- base-passes: REASON` on the line above, as
--- `{case, reason}`. A case taken out of one suite file and put in another with
--- the same claims moved, so it is not new; one whose claims changed is.
function M.newCases(c)
    local cases, marked = {}, {}
    local removed = removedClaims(c)
    for _, file in ipairs(c.files) do
        local suite = file.path and suiteOf(file.path)
        if suite and #file.added > 0 then
            local before = {}
            local baseText = file.old and c.base(file.old)
            for _, line in ipairs(baseText and change.lines(baseText) or {}) do
                local name = line:match("^function M%.([%w_]+)%s*%(")
                if name then
                    before[name] = true
                end
            end
            local lines = change.lines(c.head(file.path) or "")
            local claims = claimsOf(c.head(file.path))

            local function moved(name)
                for _, was in ipairs(removed[name] or {}) do
                    if was == claims[name] then
                        return true
                    end
                end

                return false
            end

            for _, entry in ipairs(file.added) do
                local name = entry.text:match("^function M%.([%w_]+)%s*%(")
                if name and not before[name] and not moved(name) then
                    local above = lines[entry.line - 1] or ""
                    local reason = above:match("^%s*%-%-%s*base%-passes:%s*(%S.*)$")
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

    return {notRun = "scripts/test-strength runs the new cases on the base by hand", notes = notes}
end

--- The diff coverage row, which waits on coverage of Nupp's own sources.
function M.coverage()
    return {
        notRun = "nupp test --coverage records no file on this repository's own suites, so there is no diff coverage yet",
    }
end

return M
