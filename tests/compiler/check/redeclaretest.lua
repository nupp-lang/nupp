local places = require("helpers.places")
local test = require("assert")
-- One scope declares a name once: a second `local` of it in the same block, or one
-- in a function's body that repeats a parameter, is refused.
local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local envMod = require("nupp.compiler.project.env")
local env = envMod.new(".")
local M = {}

local function reports(src, filename)
    local result = parser.parse(src, filename or "test.nupp")
    test.eq(#result.errors, 0, result.errors[1] and result.errors[1].message)
    local found = {}
    for _, diagnostic in ipairs(check.check(result, filename or "test.nupp", env, {})) do
        if diagnostic.code == "NUPP2159" then
            found[#found + 1] = places.line(diagnostic, src) .. ":" .. diagnostic.message:match("^%S+")
        end
    end

    return table.concat(found, " ")
end

function M.aSecondDeclarationInOneBlockIsRefused()
    test.eq(reports("local x = 1\nlocal x = 2\nprint(x)"), "2:x")
    test.eq(reports("local x = 1\nlocal function x(): nil end\nprint(x)"), "2:x")
    test.eq(reports("local a, a = 1, 2\nprint(a)"), "1:a")
    test.eq(reports("do\nlocal x = 1\nconst y = 1\nlocal x = y\nprint(x)\nend"), "4:x")
    test.eq(reports("local {name} = {name = 1}\nlocal name = 2\nprint(name)"), "2:name")
end

function M.whatAnotherErrorSaysIsNotRepeated()
    test.eq(reports("const x = 1\nlocal x = 2\nprint(x)"), "")
    test.eq(reports("local f = |...args| -> do\nlocal args = {}\nprint(args)\nend\nprint(f)"), "")
    test.eq(reports("local {a as x, b as x} = {a = 1, b = 2}\nprint(x)"), "")
end

function M.aBodyCannotDeclareItsParameterAgain()
    test.eq(reports("local function f(x: integer?): integer\nlocal x = x ?? 1\nreturn x\nend\nprint(f)"), "2:x")
    test.eq(reports("local f = |x: integer| -> do\nlocal x = x + 1\nreturn x\nend\nprint(f)"), "2:x")
end

function M.anInnerBlockMayShadow()
    test.eq(reports("local x = 1\ndo\nlocal x = 2\nprint(x)\nend\nprint(x)"), "")
    test.eq(reports("local function f(x: integer): nil\nif x > 0 then\nlocal x = 2\nprint(x)\nend\nend\nprint(f)"), "")
    test.eq(reports("for i = 1, 2 do\nlocal i = i * 2\nprint(i)\nend"), "")
    test.eq(reports("local x = 1\nlocal function f(x: integer): integer\nreturn x\nend\nprint(f(x))"), "")
end

function M.siblingBlocksAndUnwantedValuesAreFree()
    test.eq(reports("do\nlocal x = 1\nprint(x)\nend\ndo\nlocal x = 2\nprint(x)\nend"), "")
    test.eq(reports("local _, b = 1, 2\nlocal _, c = 3, 4\nprint(b, c)"), "")
end

function M.plainLuaKeepsItsRule()
    test.eq(reports("local x = 1\nlocal x = 2\nprint(x)", "test.lua"), "")
end

function M.aTreeCheckedTwiceReportsTheSame()
    local result = parser.parse(
        "local x = 1\nfor i, v in ipairs({1}) do\nlocal i = v\nprint(i)\nend\nlocal x = 2\nprint(x)",
        "test.nupp"
    )
    for _ = 1, 2 do
        local count = 0
        for _, diagnostic in ipairs(check.check(result, "test.nupp", env, {})) do
            if diagnostic.code == "NUPP2159" then
                count = count + 1
                test.eq(places.line(diagnostic, result.source), 6)
                assert(diagnostic.related and #diagnostic.related == 1, "names the first declaration")
            end
        end
        test.eq(count, 1)
    end
end

return M
