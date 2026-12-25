-- The edition 2 dry run over the whole repository: every tracked `.nupp` module
-- planned by `nupp migrate --edition 2` without writing, counted by rule and by
-- top-level directory. Writes `bench/edition-migration/dry-run.md`.
--
--     ./bin/nupp run bench/edition-migration/dry-run.lua
--
-- A module is planned in the package whose manifest is the nearest one above
-- it, and a module under no package in the repository's root package. Each
-- module's counts are appended to `build/edition-dry-run.tsv` as it is
-- planned, so an interrupted run keeps what it reached; `--summarize` writes
-- the page from that file alone.

local fs = require("nupp.compiler.fs")
local envMod = require("nupp.compiler.project.env")
local migrate = require("nupp.tools.editionmigrate")

local RECORDS = "build/edition-dry-run.tsv"
local PAGE = "bench/edition-migration/dry-run.md"
local COMMAND = "./bin/nupp run bench/edition-migration/dry-run.lua"

local function tracked(pattern)
    local list = assert(io.popen("git ls-files"))
    local found = {}
    for line in list:lines() do
        if line:match(pattern) then
            found[#found + 1] = line
        end
    end
    list:close()
    table.sort(found)
    return found
end

local function packageOf(path, roots)
    local best = "."
    for _, root in ipairs(roots) do
        if root ~= "." and path:sub(1, #root + 1) == root .. "/" and #root > #best then
            best = root
        end
    end
    return best
end

local function plan(limit)
    local roots = {}
    for _, manifest in ipairs(tracked("nupp%.lua$")) do
        roots[#roots + 1] = manifest == "nupp.lua" and "." or manifest:gsub("/nupp%.lua$", "")
    end
    local envs = {}
    local out = assert(io.open(RECORDS, "wb"))
    local planned = 0
    for _, path in ipairs(tracked("%.nupp$")) do
        if not path:match("%.d%.nupp$") and (not limit or planned < limit) then
            planned = planned + 1
            local root = packageOf(path, roots)
            envs[root] = envs[root] or envMod.new(root, {cache = false})
            local source = assert(fs.readFile(path))
            local ok, filePlan, why = pcall(migrate.planSource, source, path, envs[root])
            local record = {path = path, package = root, rewritten = {}, flagged = {}}
            if not ok then
                record.failed = tostring(filePlan)
            elseif not filePlan then
                record.failed = tostring(why)
            else
                for _, rewrite in ipairs(filePlan.rewrites) do
                    record.rewritten[rewrite.rule] = (record.rewritten[rewrite.rule] or 0) + 1
                end
                for _, flag in ipairs(filePlan.flagged) do
                    record.flagged[flag.rule] = (record.flagged[flag.rule] or 0) + 1
                end
            end
            local function counts(map)
                local parts = {}
                for rule, count in pairs(map) do
                    parts[#parts + 1] = rule .. "=" .. count
                end
                table.sort(parts)
                return table.concat(parts, ",")
            end
            out:write(
                table.concat({path, counts(record.rewritten), counts(record.flagged), record.failed and "failed" or ""}, "\t"),
                "\n"
            )
            out:flush()
        end
    end
    out:close()
end

local function summarize()
    local byRule, byDir, files, failed = {}, {}, 0, {}
    for line in io.lines(RECORDS) do
        local path, rewrittenText, flaggedText, status = line:match("^([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)$")
        local function counts(text)
            local map = {}
            for rule, count in (text or ""):gmatch("([%w_]+)=(%d+)") do
                map[rule] = tonumber(count)
            end
            return map
        end
        local record = {
            path = path or line,
            rewritten = counts(rewrittenText),
            flagged = counts(flaggedText),
            failed = status == "failed" or path == nil,
        }
        files = files + 1
        local top = record.path:match("^([^/]+)/") or "."
        byDir[top] = byDir[top] or {rewritten = 0, flagged = 0, files = 0}
        byDir[top].files = byDir[top].files + 1
        if record.failed then
            failed[#failed + 1] = record.path
        end
        for kind, counts in pairs({rewritten = record.rewritten, flagged = record.flagged}) do
            for rule, count in pairs(counts or {}) do
                byRule[rule] = byRule[rule] or {rewritten = 0, flagged = 0}
                byRule[rule][kind] = byRule[rule][kind] + count
                byDir[top][kind] = byDir[top][kind] + count
            end
        end
    end
    local lines = {
        "# Edition 2 dry run",
        "",
        ("Every tracked `.nupp` module in the repository, %d of them, planned by"):format(files),
        "`nupp migrate --edition 2` without writing. A flagged site is hand work for",
        "the flip; a rewritten one is the tool's. Produced by:",
        "",
        "```sh",
        COMMAND,
        "```",
        "",
        "## By rule",
        "",
        "| Rule | Rewritten | Flagged |",
        "| --- | ---: | ---: |",
    }
    local rules = {}
    for rule in pairs(byRule) do
        rules[#rules + 1] = rule
    end
    table.sort(rules)
    local totalRewritten, totalFlagged = 0, 0
    for _, rule in ipairs(rules) do
        lines[#lines + 1] = ("| `%s` | %d | %d |"):format(rule, byRule[rule].rewritten, byRule[rule].flagged)
        totalRewritten = totalRewritten + byRule[rule].rewritten
        totalFlagged = totalFlagged + byRule[rule].flagged
    end
    lines[#lines + 1] = ("| All | %d | %d |"):format(totalRewritten, totalFlagged)
    lines[#lines + 1] = ""
    lines[#lines + 1] = "## By top-level directory"
    lines[#lines + 1] = ""
    lines[#lines + 1] = "| Directory | Modules | Rewritten | Flagged |"
    lines[#lines + 1] = "| --- | ---: | ---: | ---: |"
    local dirs = {}
    for dir in pairs(byDir) do
        dirs[#dirs + 1] = dir
    end
    table.sort(dirs)
    for _, dir in ipairs(dirs) do
        local counts = byDir[dir]
        lines[#lines + 1] = ("| `%s` | %d | %d | %d |"):format(dir, counts.files, counts.rewritten, counts.flagged)
    end
    if #failed > 0 then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "## Modules the tool could not plan"
        lines[#lines + 1] = ""
        for _, path in ipairs(failed) do
            lines[#lines + 1] = "- `" .. path .. "`"
        end
    end
    lines[#lines + 1] = ""
    local page = assert(io.open(PAGE, "wb"))
    page:write(table.concat(lines, "\n"))
    page:close()
end

-- `--summarize` writes the page from the records alone; `--limit N` plans the
-- first N modules, to time a run before making one.
local args = {...}
if args[1] == "--limit" then
    plan(tonumber(args[2]))
elseif args[1] ~= "--summarize" then
    plan(nil)
end
summarize()
