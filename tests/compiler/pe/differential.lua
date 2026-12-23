-- The differential (specs/done/testing/author-checks.md, "The
-- differential"): every case of the shared lists (differentialcases.lua),
-- each run through two lowerings that must answer the same, with no skip
-- list. A skip names a case and a written reason in differentialskips.lua;
-- a skipped case still runs, and passing fails the run.
--
-- A capped run spends at most its budget on cases: first those whose area
-- the change touches, then the rest in an order seeded by the head commit,
-- and lists what it did not reach. This file holds the order, the cap and
-- the verdict, which take plain case records; pecappeddifferentialtest runs
-- the real cases.

local regex = require("regex")
local NONSPACEPATTERN = regex.compile([=[[^[:space:]]]=])
local RUNPATTERN = regex.compile([[^([A-Za-z]+):]])

local M = {}

-- The source folders each kind of case exercises.
M.AREAS = {
    chunk = {"src/nupp/compiler/pe/", "src/nupp/compiler/vm/"},
    module = {"src/nupp/compiler/pe/", "src/nupp/compiler/vm/"},
    graphstage = {"src/nupp/compiler/pe/", "src/nupp/compiler/s0/"},
}

--- The kinds whose area one of `changed` (repository paths) is under, as a
--- set.
function M.touched(changed)
    local kinds = {}
    for kind, folders in pairs(M.AREAS) do
        for _, path in ipairs(changed) do
            for _, folder in ipairs(folders) do
                if path:sub(1, #folder) == folder then
                    kinds[kind] = true
                end
            end
        end
    end

    return kinds
end

-- A 32-bit FNV-1a hash of `text`, which orders the cases the same way on
-- every host for one seed.
local function hash(text)
    local h = 2166136261
    for i = 1, #text do
        h = ((h ~ text:byte(i)) * 16777619) & 0xffffffff
    end
    -- FNV leaves ids that differ in their last byte close together; this
    -- finish (MurmurHash3's) spreads them over the whole order.
    h = ((h ~ (h >> 16)) * 0x85ebca6b) & 0xffffffff
    h = ((h ~ (h >> 13)) * 0xc2b2ae35) & 0xffffffff

    return h ~ (h >> 16)
end

M.hash = hash

--- The cases in the order a run takes them: those of a touched kind first,
--- each group in the order `seed` gives it.
function M.order(cases, touched, seed)
    local keyed = {}
    for i, case in ipairs(cases) do
        keyed[i] = {case = case, first = touched[case.kind] and 0 or 1, key = hash(tostring(seed) .. ":" .. case.id)}
    end
    table.sort(keyed, function(a, b)
        if a.first ~= b.first then
            return a.first < b.first
        elseif a.key ~= b.key then
            return a.key < b.key
        end

        return a.case.id < b.case.id
    end)
    local out = {}
    for i, entry in ipairs(keyed) do
        out[i] = entry.case
    end

    return out
end

--- Runs `cases` (each `{id, kind, run}`, `run` answering nil when the two
--- lowerings agree and a message when they do not) in `order`'s order,
--- until `budget` seconds of `clock` pass, unless `budget` is nil. `skips`
--- maps a case id to its reason. Returns the report: `failures`, the
--- problems that fail the run; and `passed`, `skippedFailing`, `notReached`
--- and `skips`, for the summary.
function M.run(cases, options)
    local clock = options.clock or os.time
    local skips = options.skips or {}
    local report = {passed = {}, failures = {}, skippedFailing = {}, notReached = {}, skips = {}, ran = 0}
    local known, kinds = {}, {}
    for _, case in ipairs(cases) do
        known[case.id] = true
        kinds[case.kind] = true
    end
    local ids = {}
    for id in pairs(skips) do
        ids[#ids + 1] = id
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local reason = skips[id]
        report.skips[#report.skips + 1] = id .. ": " .. tostring(reason)
        if type(reason) ~= "string" or not NONSPACEPATTERN:test(reason) then
            report.failures[#report.failures + 1] = id .. ": a skip needs a written reason"
        end
        -- A skip of a kind this run did not build, such as graph-stage
        -- cases off arm64, is checked where they run.
        if not known[id] and kinds[RUNPATTERN:find(id)?.:get(1) or ""] then
            report.failures[#report.failures + 1] = id .. ": the skip names no case"
        end
    end
    local started = clock()
    -- A case that cannot finish inside the cap does not start: the longest
    -- case of its kind so far stands for it. Kinds differ by tens of times,
    -- so one slow module instance does not keep the quick cases out.
    local longest = {}
    for _, case in ipairs(M.order(cases, options.touched or {}, options.seed or "0")) do
        local spent = clock() - started
        if options.budget and (spent >= options.budget or spent + (longest[case.kind] or 0) > options.budget) then
            report.notReached[#report.notReached + 1] = case.id
        else
            local before = clock()
            local ok, problem = pcall(case.run)
            longest[case.kind] = math.max(longest[case.kind] or 0, clock() - before)
            if not ok then
                problem = "raised: " .. tostring(problem)
            end
            report.ran = report.ran + 1
            if skips[case.id] then
                if problem then
                    report.skippedFailing[#report.skippedFailing + 1] = case.id .. ": " .. problem
                else
                    report.failures[#report.failures + 1] = case.id .. ": passes, so its skip has outlived its reason"
                end
            elseif problem then
                report.failures[#report.failures + 1] = case.id .. ": " .. problem
            else
                report.passed[#report.passed + 1] = case.id
            end
        end
    end
    report.seconds = clock() - started

    return report
end

--- The report as Markdown, for the job summary.
function M.render(report, options)
    local out = {
        "## Differential",
        "",
        (
            "%d cases ran in %d s%s, seed `%s`: %d passed, %d failed, %d skipped and failing, %d not reached."
        ):format(
            report.ran,
            report.seconds,
            options.budget and (" of a %d s cap"):format(options.budget) or ", no cap",
            tostring(options.seed or "0"),
            #report.passed,
            #report.failures,
            #report.skippedFailing,
            #report.notReached
        ),
    }

    local function list(title, items)
        if #items > 0 then
            out[#out + 1] = ""
            out[#out + 1] = "### " .. title
            out[#out + 1] = ""
            for _, item in ipairs(items) do
                out[#out + 1] = "- " .. item
            end
        end
    end

    list("Failures", report.failures)
    list("Skips", report.skips)
    list("Skipped and failing", report.skippedFailing)
    list("Not reached", report.notReached)

    return table.concat(out, "\n") .. "\n"
end

return M
