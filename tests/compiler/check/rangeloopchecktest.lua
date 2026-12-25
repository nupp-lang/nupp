-- What the checker makes of `for i in range(n)`: the numeric loop, or a diagnostic.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local check = require("nupp.compiler.check")
local envMod = require("nupp.compiler.project.env")
local env = envMod.new(".")
local M = {}

local function reports(source)
    local parsed = parser.parse(source, "test.nupp")
    test.eq(#parsed.errors, 0)
    local found = {}
    for _, diagnostic in ipairs(check.check(parsed, "test.nupp", env, {})) do
        if diagnostic.severity == "error" then
            found[#found + 1] = diagnostic.code
        end
    end

    return table.concat(found, " ")
end

function M.itIsTheNumericLoop()
    local parsed = parser.parse("local n = 3\nfor i in range(n) do\nprint(i)\nend", "test.nupp")
    for _ = 1, 2 do
        test.eq(#check.check(parsed, "test.nupp", env, {}), 0)
    end
    test.eq(parsed.root.blocks[1].stats[2].kind, "fornumStmt")
end

function M.misuseIsReported()
    test.eq(reports("for i in range(1, 3) do\nprint(i)\nend"), "NUPP2002")
    test.eq(reports("for i in range() do\nprint(i)\nend"), "NUPP2002")
    test.eq(reports("for i, j in range(3) do\nprint(i)\nend"), "NUPP2002")
    test.eq(reports("for i in range(2.5) do\nprint(i)\nend"), "NUPP2001")
    test.eq(reports('for i in range("3") do\nprint(i)\nend'), "NUPP2001")
    test.eq(reports("for i in range(3ULL) do\nprint(i)\nend"), "NUPP2001")
    test.eq(reports("for i in range(3LL) do\nprint(i)\nend"), "")
end

return M
