local testAssert = require("assert")
-- Every Nupp fence in the overload guide is a complete checked program. Invalid
-- examples name their intended diagnostic in a leading `-- reports:` comment.
local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local envMod = require("nupp.compiler.project.env")

local HERE = require("helpers.paths").tests

local regex = require("regex")
local MARKDOWNPATTERN = regex.compile([[\r\n?]])
local SOURCEPATTERN = regex.compile([[(?s)```nupp[^\n]*\n(.*?)\n```]])
local EXPECTEDPATTERN = regex.compile([[^-- reports: ([A-Z0-9 ,]+)]])
local ROOT = HERE .. "/.."
local env = envMod.new(ROOT)

local M = {}

function M.everyOverloadGuideExampleChecksAsDocumented()
    local file = assert(io.open(ROOT .. "/docs/learn/language/types/overloads.md", "rb"))
    local markdown = file:read("*a")
    file:close()
    markdown = MARKDOWNPATTERN:replace(markdown, "\n")

    local count = 0
    -- A fence may carry options, such as the `:refused` examplestest reads.
    for sourcematch in SOURCEPATTERN:each(markdown) do
        local source = sourcematch:get(1)
        count = count + 1
        local expected = EXPECTEDPATTERN:find(source)?.:get(1) or ""
        expected = expected:replace(",", "")

        local result = parser.parse(source, "overloads-example-" .. count .. ".nupp")
        testAssert.eq(#result.errors, 0, "syntax errors in overload guide example " .. count)

        local actual = {}
        for _, diag in ipairs(check.check(result, "overloads-example-" .. count .. ".nupp", env, {strict = true})) do
            if diag.severity == "error" then
                actual[#actual + 1] = diag.code
            end
        end
        testAssert.eq(
            table.concat(actual, " "),
            expected,
            "diagnostics in overload guide example " .. count .. "\n" .. source
        )
    end

    assert(count >= 15, "the overload guide should remain example-rich")
end

return M
