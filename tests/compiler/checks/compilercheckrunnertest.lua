local test = require("assert")
local runner = require("compiler.checks.runner")
local M = {}

function M.deadlineIncludesSetupAndListsTheUnreachedCases()
    local now = 58000
    local journal = {}
    local check = runner.new(
        function()
            return now
        end,
        0,
        60000,
        function(event, case)
            journal[#journal + 1] = event .. " " .. case
        end
    )
    check:plan("within")
    check:plan("after deadline")
    check:run("within", function()
        now = 60000
    end)
    check:run("after deadline", function()
        error("expired case started")
    end)
    local rows = {}
    local ok, problem = pcall(check.finish, check, 2, function(row)
        rows[#rows + 1] = row
    end)
    test(not ok and tostring(problem):find("below its case floor", 1, true), tostring(problem))
    test.eq(rows[2], "not reached: after deadline\n")
    test.eq(check.completed, 1)
    test.eq(table.concat(journal, "\n"), "planned within\nplanned after deadline\nstarted within")
end

function M.anIncompleteComparisonDoesNotCountTowardTheFloor()
    local check = runner.new(
        function()
            return 0
        end,
        0,
        60000
    )
    check:run("excluded by the generator's work limit", function()
        return false
    end)
    check:run("compared", function()
    end)
    check:finish(1, function()
    end)
    test.eq(check.completed, 1)
end

function M.aCaseThatOverrunsCannotPass()
    local now = 59000
    local check = runner.new(
        function()
            return now
        end,
        0,
        60000
    )
    check:run("overrun", function()
        now = 60001
    end)
    local ok, problem = pcall(check.finish, check, 1, function()
    end)
    test(not ok and tostring(problem):find("exceeded its wall-time limit", 1, true), tostring(problem))
end

return M
