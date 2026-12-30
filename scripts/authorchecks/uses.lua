-- What a change adds has to be used, and what it deletes has to be gone:
--
--   * Unused exports: a name a change newly exports from a module under
--     `src/nupp/` is named somewhere outside that module. A test counts:
--     exporting a function so a test can call it directly is the in-process
--     test AGENTS.md asks for. So does a handler of typed code: the build reads
--     each function its family file exports, so nothing names one.
--   * Deleted names: a file the change deletes, or a suite no file of the
--     head still holds, is not still named in `scripts/` or `.github/`.
--   * Deleted cases: a test case the change deletes is named in the PR body,
--     as `SUITE/CASE`, with the case that replaces it or the reason none
--     does. A case deleted with a suite the triage record retires, or merges
--     into another, needs none.
--
-- The Paths row holds the Markdown to the same account of deleted files.
-- Plain Lua 5.1 with no dependencies, as the other rows are.

local change = dofile("scripts/authorchecks/change.lua")
local M = {}

-- Where the build reads handlers by their export
-- (`src/nupp/build/declarations/families.nupp`).
local HANDLERS = "^src/nupp/runtime/typed/handlers/"

local function suiteOf(path)
    return path:match("^tests/.-([%w_]+test)%.lua$") or path:match("^tests/.-([%w_]+test)%.nupp$")
end

M.suiteOf = suiteOf

-- `git grep` with one pattern per line of a temporary file.
local function grepList(c, ctx, flags, patterns, pathspec)
    local list = os.tmpname()
    local handle = assert(io.open(list, "wb"))
    handle:write(table.concat(patterns, "\n"), "\n")
    handle:close()
    local out, _, stopped = change.grep(c, ctx.run, flags .. " -f " .. change.quote(list), pathspec)
    os.remove(list)

    return out, stopped
end

local function textLines(text)
    return text and change.lines(text) or {}
end

--- The names a change newly exports from modules under `src/nupp/`, as
--- `{file, line, name}`: on an export line the change added, and not
--- exported by the file at the base. The handlers of typed code are left out.
function M.newExports(c)
    local out = {}
    for _, file in ipairs(c.files) do
        local path = file.path
        if path and path:match("^src/nupp/.+%.nupp$") and #file.added > 0 then
            local before = {}
            for _, line in ipairs(textLines(file.old and c.base(file.old))) do
                local name = change.exportName(line)
                if name then
                    before[name] = true
                end
            end
            for _, entry in ipairs(change.own(file)) do
                local name = change.exportName(entry.text)
                local handler = path:find(HANDLERS) and entry.text:find("^export function ")
                if name and not before[name] and not handler then
                    out[#out + 1] = {file = path, line = entry.line, name = name}
                end
            end
        end
    end

    return out
end

-- The files of the head that have each of `names` as a word, by name. It reads every
-- line and looks its words up, since `git grep` with a pattern for each name takes
-- minutes over the names of a large change. Nil where time ran out.
local function filesWith(c, ctx, names)
    local found = {}
    for _, name in ipairs(names) do
        found[name] = {}
    end
    local commit = c.commit
    local listing, _, stopped = ctx.run("git grep -I ''" .. (commit and " " .. change.quote(commit) or "") .. " -- .")
    if stopped then
        return nil
    end
    local start = commit and #commit + 2 or 1
    for line in listing:gmatch("[^\n]+") do
        local colon = line:find(":", start, true)
        if colon then
            local path
            for word in line:sub(colon + 1):gmatch("[%w_]+") do
                if found[word] then
                    path = path or line:sub(start, colon - 1)
                    found[word][path] = true
                end
            end
        end
    end

    return found
end

--- The Unused exports row.
function M.exports(c, ctx)
    local added = M.newExports(c)
    if #added == 0 then
        return {}
    end
    local names, seen = {}, {}
    for _, entry in ipairs(added) do
        if not seen[entry.name] then
            seen[entry.name] = true
            names[#names + 1] = entry.name
        end
    end
    local usedOutside = filesWith(c, ctx, names)
    if not usedOutside then
        ctx.skip("the uses of " .. #names .. " new exports")
        return {}
    end
    local problems = {}
    for _, entry in ipairs(added) do
        local uses = usedOutside[entry.name] or {}
        local elsewhere = false
        for path in pairs(uses) do
            elsewhere = elsewhere or path ~= entry.file
        end
        if not elsewhere then
            problems[
                #problems + 1
            ] = (
                "%s:%d: exports `%s`, which nothing outside the module names"
            ):format(entry.file, entry.line, entry.name)
        end
    end

    return {problems = problems}
end

--- What a change deletes that the head no longer has: the paths it deletes
--- or moves away from, and the suites whose every file it deletes.
function M.deleted(c)
    local exists = c.exists or function(path)
        return c.head(path) ~= nil
    end
    local headSuites = {}
    for _, file in ipairs(c.files) do
        local suite = file.path and suiteOf(file.path)
        if suite then
            headSuites[suite] = true
        end
    end
    local paths, suites = {}, {}
    for path in pairs(change.gone(c)) do
        if not exists(path) then
            paths[#paths + 1] = path
            local suite = suiteOf(path)
            local sibling = path:gsub("%.lua$", ".nupp")
            if sibling == path then
                sibling = path:gsub("%.nupp$", ".lua")
            end
            if suite and not headSuites[suite] and not exists(sibling) then
                headSuites[suite] = true
                suites[#suites + 1] = suite
            end
        end
    end
    table.sort(paths)
    table.sort(suites)

    return paths, suites
end

local function wordIn(text, word)
    return text:find("%f[%w_]" .. word:gsub("%p", "%%%0") .. "%f[^%w_]") ~= nil
end

--- The Deleted names row.
function M.names(c, ctx)
    local paths, suites = M.deleted(c)
    local problems = {}
    local scope = "scripts .github"

    local function scan(flags, patterns, matches, what)
        if #patterns == 0 then
            return
        end
        local listing, stopped = grepList(c, ctx, flags, patterns, scope)
        if stopped then
            ctx.skip(what)
            return
        end
        for path, n, text in listing:gmatch("([^\n:]+):(%d+):([^\n]*)") do
            for _, pattern in ipairs(patterns) do
                if matches(text, pattern) then
                    problems[#problems + 1] = ("%s:%s: names `%s`, which this change deletes"):format(path, n, pattern)
                end
            end
        end
    end

    scan(
        "-n -I -F",
        paths,
        function(text, path)
            return text:find(path, 1, true) ~= nil
        end,
        "names of deleted files"
    )
    scan("-n -I -w -F", suites, wordIn, "names of deleted suites")

    return {problems = problems}
end

local function casesIn(text)
    local out = {}
    for _, line in ipairs(textLines(text)) do
        local name = line:match("^function M%.([%w_]+)%s*%(")
        if name then
            out[#out + 1] = name
        end
    end

    return out
end

-- The suites a triage record retires, now or with a member spec, or merges
-- into another.
local function retired(text, into)
    for _, line in ipairs(textLines(text)) do
        local suite, disposition = line:match("^([%w_]+test)%s*|%s*([%w%-]+)%s*|")
        if suite and (disposition:match("^retire") or disposition == "merge") then
            into[suite] = true
        end
    end

    return into
end

--- The cases a change deletes, as `SUITE/CASE`: on a suite file at the
--- base, and in no suite file of the change at the head. A case that moves
--- between suites the change touches keeps its name and is not deleted, and
--- neither is a case of a suite the triage record retires or merges at the
--- base or the head.
function M.deletedCases(c)
    local kept = {}
    for _, file in ipairs(c.files) do
        if file.path and suiteOf(file.path) then
            for _, name in ipairs(casesIn(c.head(file.path))) do
                kept[name] = true
            end
        end
    end
    local triage = "tests/triage.nupp"
    local retires = retired(c.head(triage), retired(c.base(triage), {}))
    local out = {}
    for _, file in ipairs(c.files) do
        local suite = file.old and suiteOf(file.old)
        if suite and #file.removed > 0 and not retires[suite] then
            for _, name in ipairs(casesIn(c.base(file.old))) do
                if not kept[name] then
                    out[#out + 1] = suite .. "/" .. name
                end
            end
        end
    end
    table.sort(out)

    return out
end

--- Whether a body line names `case` and says something beside it.
local function accounted(body, case)
    for _, line in ipairs(textLines(body)) do
        local at = line:find(case, 1, true)
        if at then
            local rest = line:sub(1, at - 1) .. line:sub(at + #case)
            if rest:gsub("[`*_%-:>|]", " "):match("%w%w") then
                return true
            end
        end
    end

    return false
end

--- The Deleted cases row.
function M.cases(c)
    local deleted = M.deletedCases(c)
    if #deleted == 0 then
        return {}
    elseif not c.body then
        return {
            notRun = "only a PR has a body to name its deleted cases",
            notes = {#deleted .. " deleted cases: " .. table.concat(deleted, ", ")},
        }
    end
    local problems = {}
    for _, case in ipairs(deleted) do
        if not accounted(c.body, case) then
            problems[
                #problems + 1
            ] = (
                "deletes `%s`; name it in the PR body with the case that replaces it or the reason none does"
            ):format(case)
        end
    end

    return {problems = problems}
end

--- The rows, in order.
function M.checks()
    return {
        {name = "Unused exports", bound = 20, check = M.exports},
        {name = "Deleted names", bound = 10, check = M.names},
        {name = "Deleted cases", bound = 10, check = M.cases},
    }
end

return M
