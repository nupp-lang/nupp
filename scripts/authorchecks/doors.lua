-- The door check: a change to a public surface Nupp ships names it, under
-- the exact heading `## One-way doors` in the PR body or in a `Door:` bullet
-- of a spec. It flags that something public changed; whether that is a
-- one-way door stays with the author and review.

local regex = require("regex")
local SCHEMAPATTERN = regex.compile([=[[A-Z_]+_SCHEMA[[:space:]]*=[[:space:]]*\{]=])
local CODEPATTERN = regex.compile([["[^"]*"]])
local EXTPATTERN = regex.compile([[\.([A-Za-z0-9]+)$]])
local SRCNUPPPATTERN = regex.compile([[^src/nupp/tools/cli/[^/]+\.nupp$]])
local NUPPPATTERN = regex.compile([[([^/]+)\.nupp$]])
local LINEPATTERN = regex.compile([[(?s)(.*?)\r?\n]])
local TOKENPATTERN = regex.compile([[[A-Za-z0-9\--/_]+]])
local CHECKPATTERN = regex.compile([[\.+$]])
local CODEPATTERN2 = regex.compile([[(?s)--.*$]])

local change = dofile("scripts/authorchecks/change.lua")
local M = {}

local function each(list, fn)
    for _, entry in ipairs(list) do
        fn(entry)
    end
end

-- Names on `lines` (a diff's added or removed entries) that `pattern`
-- captures, as a set.
local function captured(lines, pattern)
    local set = {}
    each(lines, function(entry)
        -- `gmatch` reads a leading `^` as a plain character, so an anchored
        -- pattern is matched once.
        if pattern:sub(1, 1) == "^" then
            local name = entry.text:match(pattern)
            if name then
                set[name] = true
            end
        else
            for name in entry.text:gmatch(pattern) do
                set[name] = true
            end
        end
    end)

    return set
end

local OPCODES = "src/nupp/compiler/vm/corebytecode.nupp"
local CALLS = "src/nupp/compiler/vm/corelibrary.nupp"

-- The line ranges of each `*_SCHEMA = {` table in `lines`, by brace depth.
local function schemaRanges(lines)
    local ranges = {}
    local n = 1
    while n <= #lines do
        if SCHEMAPATTERN:test(lines[n]) then
            local depth, stop = 0, n
            for k = n, #lines do
                local code = CODEPATTERN2:replace(CODEPATTERN:replace(lines[k], ""), "")
                local opens = code:count("{")
                local closes = code:count("}")
                depth = depth + opens - closes
                stop = k
                if depth <= 0 then
                    break
                end
            end
            ranges[#ranges + 1] = {n, stop}
            n = stop + 1
        else
            n = n + 1
        end
    end

    return ranges
end

local function inRanges(ranges, line)
    for _, range in ipairs(ranges) do
        if line >= range[1] and line <= range[2] then
            return true
        end
    end

    return false
end

local CODE = {nupp = true, lua = true, c = true, h = true, sh = true, py = true, mjs = true}

local function isCode(path)
    local ext = EXTPATTERN:find(path)?.:get(1)
    if ext then
        return CODE[ext] == true
    end

    return path:startswith("scripts/") or path:startswith("bin/")
end

--- The public changes in change `c`, each `{kind, name, where}`. `grep(name,
--- ref)` says whether the tree at `ref` (nil for the head) reads env var
--- `name`; `named(path)` whether docs/ or README.md names `path`.
function M.find(c, grep, named)
    local out = {}

    local function add(kind, name, where)
        out[#out + 1] = {kind = kind, name = name, where = where}
    end

    local envAdded, envRemoved = {}, {}
    for _, file in ipairs(c.files) do
        local path = file.path or file.old
        if path == OPCODES or path == CALLS then
            local pattern = path == OPCODES and "^%s*(%u[%w]*)%s*=%s*%d+" or 'name%s*=%s*"([%w_]+)"%s*,%s*id%s*='
            local names = {}
            for name in pairs(captured(file.added, pattern)) do
                names[name] = true
            end
            for name in pairs(captured(file.removed, pattern)) do
                names[name] = true
            end
            local sorted = {}
            for name in pairs(names) do
                sorted[#sorted + 1] = name
            end
            table.sort(sorted)
            each(sorted, function(name)
                add(path == OPCODES and "opcode" or "call id", name, path)
            end)
        end
        if not path:startswith("tests/") and isCode(path) then
            for name in pairs(captured(file.added, "getenv%s*%(%s*[\"']([%w_]+)[\"']")) do
                envAdded[name] = envAdded[name] or path
            end
            for name in pairs(captured(file.removed, "getenv%s*%(%s*[\"']([%w_]+)[\"']")) do
                envRemoved[name] = envRemoved[name] or path
            end
        end
        if path:startswith("src/") and not path:startswith("src/nupp/") and path:endswith(".nupp") then
            local function exported(lines)
                local set = {}
                each(lines, function(entry)
                    local name = change.exportName(entry.text)
                    if name then
                        set[name] = true
                    end
                end)

                return set
            end

            local added = exported(file.added)
            local removed = exported(file.removed)
            for name in pairs(added) do
                if not removed[name] then
                    add("export", change.moduleName(file.path or path) .. "." .. name, path)
                end
            end
            for name in pairs(removed) do
                if not added[name] then
                    add("export", change.moduleName(file.old or path) .. "." .. name, path)
                end
            end
        end
        if SRCNUPPPATTERN:test(path) then
            local headRanges = file.path and schemaRanges(change.lines(c.head(file.path) or "")) or {}
            local baseRanges = file.old and schemaRanges(change.lines(c.base(file.old) or "")) or {}
            local touched = false
            each(file.added, function(entry)
                touched = touched or inRanges(headRanges, entry.line)
            end)
            each(file.removed, function(entry)
                touched = touched or inRanges(baseRanges, entry.line)
            end)
            if touched then
                add("schema", NUPPPATTERN:find(path)?.:get(1), path)
            end
        end
        if file.status == "D" then
            if file.old:startswith("bin/") or (file.old:startswith("scripts/") and named(file.old)) then
                add("removed script", file.old, file.old)
            end
        end
    end
    -- An env var counts only when the whole tree starts or stops reading it,
    -- not when a read moves between files.
    for name, where in pairs(envAdded) do
        if not envRemoved[name] and not grep(name, c.mergeBase) then
            add("environment variable", name, where)
        end
    end
    for name, where in pairs(envRemoved) do
        if not envAdded[name] and not grep(name, c.commit) then
            add("environment variable", name, where)
        end
    end
    table.sort(out, function(a, b)
        return a.kind .. a.name < b.kind .. b.name
    end)

    return out
end

--- Whether `body` has the exact `## One-way doors` heading.
function M.bodyNames(body)
    for linematch in LINEPATTERN:each((body or "") .. "\n") do
        local line = linematch:get(1)
        if line == "## One-way doors" then
            return true
        end
    end

    return false
end

function M.check(c, ctx)
    local function grep(name, ref)
        local pattern = 'getenv[[:space:]]*\\([[:space:]]*["\']' .. name .. '["\']'
        local _, found, stopped = ctx.run(
            "git grep -q -I -E " .. change.quote(pattern) .. (ref and " " .. change.quote(ref) or "") .. " -- ':!tests'"
        )
        -- A search the bound stopped says nothing, so the name is not flagged
        -- and the row says what it did not reach.
        if stopped then
            ctx.skip("whether the tree reads " .. name)
            return true
        end

        return found
    end

    local function named(path)
        local at = c.commit and " " .. change.quote(c.commit) or ""
        local _, found = ctx.run("git grep -q -I -F -e " .. change.quote(path) .. at .. " -- docs README.md")
        return found
    end

    local found = M.find(c, grep, named)
    if #found == 0 then
        return {}
    end
    local at = c.commit and " " .. change.quote(c.commit) or ""
    local bullets, _, stopped = ctx.run("git grep -h -I -F 'Door:'" .. at .. " -- 'specs/*.md'")
    if stopped then
        ctx.skip("the specs' Door: bullets")
        return {}
    end
    -- Each whole token of the bullets: a name passes only when a bullet
    -- holds it as a word of its own, so `Get` is not `DataGet`.
    local tokens = {}
    for tokenmatch in TOKENPATTERN:each(bullets) do
        local token = tokenmatch.text
        tokens[(CHECKPATTERN:replace(token, ""))] = true
    end
    local heading = M.bodyNames(c.body)
    local problems, warnings, notes = {}, {}, {}
    for _, entry in ipairs(found) do
        local said = ("%s `%s` (%s)"):format(entry.kind, entry.name, entry.where)
        if tokens[entry.name] then
            notes[#notes + 1] = said .. ": a spec's Door: bullet names it"
        elseif heading then
            notes[#notes + 1] = said .. ": the PR body has ## One-way doors"
        elseif c.body then
            problems[#problems + 1] = said .. ": name it under ## One-way doors in the PR body, or in a Door: bullet"
        else
            warnings[#warnings + 1] = said .. ": no Door: bullet names it; the PR body must, under ## One-way doors"
        end
    end

    return {problems = problems, warnings = warnings, notes = notes}
end

return M
