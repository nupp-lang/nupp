-- `nupp duplicates` on the `.nupp` files a change adds or changes, beside
-- the other `.nupp` files of their folders, as the epic pass asks
-- (AGENTS.md, "Landing an epic"). A group with an occurrence on an added line
-- is a `warn`: which repetition to share is the author's judgement.

local regex = require("regex")
local INPUTSPATTERN = regex.compile([[(?s)^(.*)/[^/]+$]])
local LINEPATTERN = regex.compile([[[^\n]+]])
local PUNCTPATTERN = regex.compile([=[[[:punct:]]]=])

local change = dofile("scripts/authorchecks/change.lua")
local json = dofile("scripts/authorchecks/json.lua")
local M = {}

--- The changed `.nupp` source files and their folders' other `.nupp` files,
--- sorted. `list(folder)` names a folder's files.
function M.inputs(c, list)
    local changed, folders = {}, {}
    for _, file in ipairs(c.files) do
        local path = file.path
        if path
            and file.status ~= "D"
            and path:endswith(".nupp")
            and not path:endswith(".d.nupp")
            and #file.added > 0
        then
            changed[#changed + 1] = path
            folders[INPUTSPATTERN:find(path)?.:get(1)] = true
        end
    end
    local set = {}
    for _, path in ipairs(changed) do
        set[path] = true
    end
    for folder in pairs(folders) do
        for _, path in ipairs(list(folder)) do
            if path:endswith(".nupp") and not path:endswith(".d.nupp") then
                set[path] = true
            end
        end
    end
    local out = {}
    for path in pairs(set) do
        out[#out + 1] = path
    end
    table.sort(out)
    table.sort(changed)

    return out, changed
end

--- The groups of report `report` with an occurrence on a line change `c`
--- added, as one line each. `root` is the absolute checkout the report's
--- paths start with.
function M.added(c, report, root)
    local out = {}
    for _, group in ipairs(report.groups or {}) do
        local hit, places = nil, {}
        for _, occurrence in ipairs(group.occurrences or {}) do
            local path = occurrence.file
            if root and path:sub(1, #root + 1) == root .. "/" then
                path = path:sub(#root + 2)
            end
            local first = occurrence.range.start.line
            local last = (occurrence.range["end"] or occurrence.range.start).line
            places[#places + 1] = path .. ":" .. first
            local file = c.byPath[path]
            if file and not hit then
                for _, entry in ipairs(file.added) do
                    if entry.line >= first and entry.line <= last then
                        hit = true
                        break
                    end
                end
            end
        end
        if hit then
            out[#out + 1] = ("%d tokens repeated at %s"):format(group.tokenCount or 0, table.concat(places, ", "))
        end
    end

    return out
end

function M.check(c, ctx)
    local inputs = M.inputs(c, function(folder)
        local out = change.command("git ls-files -- " .. change.quote(folder .. "/*.nupp"))
        local paths = {}
        for pathmatch in LINEPATTERN:each(out) do
            local path = pathmatch.text
            if path:match("^" .. PUNCTPATTERN:replace(folder, "%${0}") .. "/[^/]+$") then
                paths[#paths + 1] = path
            end
        end

        return paths
    end)
    if #inputs == 0 then
        return {notes = {"no changed .nupp source"}}
    end
    local quoted = {}
    for i, path in ipairs(inputs) do
        quoted[i] = change.quote(path)
    end
    -- `nupp duplicates` reads the working tree, so a commit is checked only
    -- when the tree holds it.
    if c.commit then
        local _, same = change.command(
            "git diff --quiet " .. change.quote(c.commit) .. " -- " .. table.concat(quoted, " ")
        )
        if not same then
            return {notRun = "the working tree differs from " .. c.commit:sub(1, 12) .. " in these files"}
        end
    end
    local out, _, stopped = ctx.run(
        "./bin/nupp duplicates --format=json " .. table.concat(quoted, " ") .. " 2>/dev/null"
    )
    if stopped then
        ctx.skip(#inputs .. " files")
        return {}
    end
    local ok, report = pcall(json.decode, out)
    if not ok or type(report) ~= "table" then
        return {notRun = "nupp duplicates wrote no report: " .. tostring(report)}
    end
    local root = change.command("pwd -P"):trimend()
    local found = {warnings = M.added(c, report, root), notes = {}}
    if report.complete == false then
        found.notes[#found.notes + 1] = "the audit ran out of its work budget; groups past it are not listed"
    end
    found.notes[#found.notes + 1] = ("%d files scanned"):format(report.filesScanned or #inputs)

    return found
end

return M
