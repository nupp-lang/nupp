-- The author checks: the checks a change can pass before review, each under
-- a hard time bound, as one table. specs/done/testing/author-checks.md is
-- the design; `scripts/author-checks` is how it is run.
--
--   scripts/author-checks [BASE] [--head COMMIT] [--body FILE] [--summary FILE]
--       [--compiler] [--only CHECK] [--list-cases FILE] [--all-docs]
--
-- BASE defaults to the nearer merge base with origin/main or origin/core-dev.
-- An explicit BASE names the branch the change merges into. The
-- change runs from its merge base to COMMIT, as the pre-push hook checks
-- each commit it pushes, or to the working tree without --head. --body is
-- the PR body, which only CI has. --summary appends the table to FILE as
-- well, as CI's job summary. --compiler adds the rows that need ./bin/nupp,
-- and --only CHECK[,CHECK] runs the rows of those names. --list-cases writes the
-- change's new test cases to FILE, one a line, for CI's Test strength job.
-- --all-docs runs the Doc examples of every page, not only those the change
-- touches, as the nightly run does.
-- The exit status is 1 when a row fails, 2 on a usage error or a base with
-- no merge base, and 0 otherwise: `warn` and `not run` rows inform.
--
-- Plain Lua 5.1 with no dependencies, so it runs under LuaJIT before any
-- compiler is built, and under `./bin/nupp run` on a checkout.

local runner = dofile("scripts/authorchecks/runner.lua")
local change = dofile("scripts/authorchecks/change.lua")

local USAGE = "usage: scripts/author-checks [BASE] [--head COMMIT] [--body FILE] [--summary FILE]"
    .. " [--compiler] [--only CHECK] [--list-cases FILE] [--all-docs]\n"

local options = {}
local args = arg or {}
local i = 1
while i <= #args do
    local value = args[i]
    if value == "--body" or value == "--summary" or value == "--head" then
        options[value:sub(3)] = args[i + 1]
        i = i + 1
    elseif value == "--list-cases" then
        options.listCases = args[i + 1]
        i = i + 1
    elseif value == "--compiler" then
        options.compiler = true
    elseif value == "--all-docs" then
        options.allDocs = true
    elseif value == "--only" then
        options.only = args[i + 1]
        options.compiler = true
        i = i + 1
    elseif value:sub(1, 1) == "-" then
        io.stderr:write(USAGE)
        os.exit(2)
    else
        options.base = value
    end
    i = i + 1
end

options.base = options.base or change.closestTrunk(options.head)
local c, problem = change.fromGit(options.base, options.head)
if not c then
    io.stderr:write("author checks: " .. problem .. "\n")
    os.exit(2)
end
if options.body then
    c.body = change.readFile(options.body)
end

local checks = runner.checks(options)
if options.only then
    local kept = {}
    for _, entry in ipairs(checks) do
        if ("," .. options.only:lower() .. ","):find("," .. entry.name:lower() .. ",", 1, true) then
            kept[#kept + 1] = entry
        end
    end
    checks = kept
end
local rows = runner.run(c, checks)
local text = runner.render(rows)
io.stdout:write(text)
if options.summary then
    local handle = io.open(options.summary, "ab")
    if handle then
        handle:write(text)
        handle:close()
    end
end
os.exit(runner.failed(rows) and 1 or 0)
