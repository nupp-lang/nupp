local test = require("assert")
-- Lua spellings a .nupp file refuses because they read as something else:
-- `not a == b`, and `;` between table fields. A .lua file keeps both.
local parser = require("nupp.compiler.syntax.parser")
local M = {}

local function errorsOf(src, filename)
    return parser.parse(src, filename or "test.nupp").errors
end

local function applied(src, fix)
    local edits = {}
    for _, edit in ipairs(fix.edits) do
        edits[#edits + 1] = edit
    end
    table.sort(edits, function(a, b)
        return a.span.offset > b.span.offset
    end)
    for _, edit in ipairs(edits) do
        src = src:sub(1, edit.span.offset - 1) .. edit.newText .. src:sub(edit.span.offset + edit.span.length)
    end

    return src
end

function M.aNegatedLeftOperandOfAComparisonIsRefused()
    for _, operator in ipairs({"==", "~=", "<", "<=", ">", ">=", "is"}) do
        local src = "return not a " .. operator .. " b"
        local errors = errorsOf(src)
        test.eq(#errors, 1, src)
        test.eq(errors[1].code, "NUPP1005")
        test.eq(applied(src, errors[1].fixes[1]), "return not (a " .. operator .. " b)")
        test.eq(applied(src, errors[1].fixes[2]), "return (not a) " .. operator .. " b")
        for _, fix in ipairs(errors[1].fixes) do
            test.eq(#errorsOf(applied(src, fix)), 0)
        end
    end
    test.eq(
        applied("return not a.b[1] == c + 1", errorsOf("return not a.b[1] == c + 1")[1].fixes[1]),
        "return not (a.b[1] == c + 1)"
    )
end

function M.aNegationThatSaysWhatItNegatesIsAccepted()
    for _, src in ipairs({
        "return not (a == b)",
        "return (not a) == b",
        "return a == not b",
        "return not a and b == c",
        "return not a or not b",
        "return -a == b",
        "return #a == b"
    }) do
        test.eq(#errorsOf(src), 0, src)
    end
end

function M.tableFieldsAreSeparatedByCommas()
    local src = "return {a = 1; 2; [3] = 4}"
    local errors = errorsOf(src)
    test.eq(#errors, 2)
    test.eq(errors[1].code, "NUPP1005")
    test.eq(applied(applied(src, errors[2].fixes[1]), errors[1].fixes[1]), "return {a = 1, 2, [3] = 4}")
    test.eq(#errorsOf("return {1, 2,}"), 0)
    test.eq(#errorsOf("local a = 1; local b = 2; return a + b;"), 0, "a statement may still end in ;")
end

function M.plainLuaKeepsBoth()
    test.eq(#errorsOf("return not a == b, {1; 2}", "test.lua"), 0)
end

return M
