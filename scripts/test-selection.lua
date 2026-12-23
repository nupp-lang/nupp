-- Repository policy only. The CI classifier remains the source of surfaces.
local regex = require("regex")
local TESTSTESTPATTERN = regex.compile([[(?s)^tests/.*/([A-Za-z0-9_]+test)\.lua$]])
local TESTSTESTPATTERN2 = regex.compile([[^tests/([A-Za-z0-9_]+test)\.lua$]])
local TESTSTESTPATTERN3 = regex.compile([[(?s)^tests/.*/([A-Za-z0-9_]+test)\.nupp$]])
local TESTSTESTPATTERN4 = regex.compile([[^tests/([A-Za-z0-9_]+test)\.nupp$]])
local PATHPATTERN = regex.compile([[([^\x00]+)]])

local classifier = dofile(".github/scripts/classify-changes.lua")
local M = {}

local function suiteName(path)
    return TESTSTESTPATTERN:find(path)?.:get(1)
        or TESTSTESTPATTERN2:find(path)?.:get(1)
        or TESTSTESTPATTERN3:find(path)?.:get(1)
        or TESTSTESTPATTERN4:find(path)?.:get(1)
end

-- The suite files of the checkout, by path, with their text.
local function checkedOutSuites()
    local suites = {}
    local listing = io.popen("git ls-files --cached --others --exclude-standard -- tests")
    for path in listing:lines() do
        if suiteName(path) then
            local file = io.open(path, "rb")
            if file then
                suites[path] = file:read("*a")
                file:close()
            end
        end
    end
    listing:close()

    return suites
end

--- The suites a change reaches when every path in it is a suite file: those
--- suites and each suite that requires or loads one of them, transitively.
--- Nil for any other change, or a suite file that is gone. `suites` maps each
--- suite file of the checkout to its text; the checkout's when nil.
function M.suitesReached(paths, suites)
    for _, path in ipairs(paths) do
        if not suiteName(path) then
            return nil
        end
    end
    suites = suites or checkedOutSuites()
    local reached, order, pending = {}, {}, {}
    for _, path in ipairs(paths) do
        if suites[path] == nil then
            return nil
        end
        if not reached[path] then
            reached[path] = true
            pending[#pending + 1] = path
        end
    end
    -- These suites hold every suite file to the tree's own records, which an
    -- added, renamed or removed suite can break: `cichangeclassifiertest` to
    -- `tests/groups.lua`, and `testcachetest` to a package policy for its
    -- directory.
    for _, checker in ipairs({
        "tests/tools/repository/cichangeclassifiertest.lua",
        "tests/tools/test/testcachetest.lua",
    }) do
        if suites[checker] ~= nil and not reached[checker] then
            reached[checker] = true
            pending[#pending + 1] = checker
        end
    end
    while #pending > 0 do
        local path = table.remove(pending)
        order[#order + 1] = suiteName(path)
        -- Required as `integration.reload.hotreloadtest`, loaded by its path.
        local relative = ((path:cutprefix("tests/")):cutsuffix(".lua")):cutsuffix(".nupp")
        local module = relative:replace("/", ".")
        for other, text in pairs(suites) do
            -- Lua admits single quotes and long strings too. Match the name
            -- itself in either form. An extra match only schedules more tests.
            if not reached[other] and (text:has(module) or text:has(relative)) then
                reached[other] = true
                pending[#pending + 1] = other
            end
        end
    end
    table.sort(order)

    return order
end

function M.select(paths, suites)
    if #paths == 0 then
        return {groups = {}}
    end
    -- A suite file reaches only itself and the suites that require it.
    local reached = M.suitesReached(paths, suites)
    if reached then
        return {groups = {}, suites = reached}
    end
    local selection = classifier.classify(paths)
    local surfaces = selection.surfaces
    if surfaces["local-validation"] or surfaces["vscode-manifest"] then
        local rest = {}
        for _, path in ipairs(paths) do
            local own = classifier.surfacesOf(path)
            if not own["local-validation"] and not own["vscode-manifest"] then
                rest[#rest + 1] = path
            end
        end
        local result = M.select(rest, suites)
        result.validator = surfaces["local-validation"]
        result.extension = surfaces["vscode-manifest"]

        return result
    end
    local prose = true
    for _, path in ipairs(paths) do
        prose = prose and (path:endswith(".md") or path:endswith(".css"))
    end
    if prose and not surfaces.unclassified and not surfaces.everything then
        return {groups = {}, inspect = true}
    end
    -- These surfaces select CI's broad fast and integration jobs. Locally one
    -- broad run covers their union, rather than repeating it per platform.
    for _, surface in ipairs({
        "everything",
        "unclassified",
        "compiler",
        "library",
        "native",
        "tests",
        "cli",
        "editors",
        "browser",
        "aot",
        "gpu",
        "packaging"
    }) do
        if surfaces[surface] then
            local excludeGroups = {}
            if not surfaces.everything and not surfaces.unclassified then
                for _, group in ipairs({"measurement", "tier-up"}) do
                    if not surfaces[group] then
                        excludeGroups[#excludeGroups + 1] = group
                    end
                end
            end
            return {all = true, groups = {}, excludeGroups = excludeGroups, fixpoint = selection.jobs.fixpoint == true,}
        end
    end
    local groups, suites = {}, {}
    if surfaces.docs then
        groups[#groups + 1] = "docs"
    end
    if surfaces.measurement then
        groups[#groups + 1] = "measurement"
        suites = {"benchtest", "benchprojectstest"}
    end
    if surfaces["tier-up"] then
        groups[#groups + 1] = "tier-up"
    end
    -- An unhandled classifier surface must never turn into an empty green run.
    if surfaces.evals or #groups == 0 then
        return {all = true, groups = {}}
    end

    return {groups = groups, suites = suites}
end

if arg and arg[0] and arg[0]:endswith("test-selection.lua") then
    local file = assert(io.open(assert(arg[1]), "rb"))
    local paths = {}
    for pathmatch in PATHPATTERN:each((file:read("*a"))) do
        local path = pathmatch:get(1)
        paths[#paths + 1] = path
    end
    file:close()
    local result = M.select(paths)
    if result.validator then
        print("local-validation")
    end
    if result.extension then
        print("vscode-manifest")
    end
    if result.all then
        print("all")
    end
    for _, group in ipairs(result.groups) do
        print("group=" .. group)
    end
    for _, group in ipairs(result.excludeGroups or {}) do
        print("exclude-group=" .. group)
    end
    for _, suite in ipairs(result.suites or {}) do
        print("suite=" .. suite)
    end
    if result.fixpoint then
        print("fixpoint")
    end
    if result.inspect then
        print("inspect")
    end
end
return M
