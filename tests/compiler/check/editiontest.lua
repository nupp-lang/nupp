local testAssert = require("assert")
-- Editions: one source, checked as a package of each edition. A package names
-- its edition in its manifest, every module in it is checked by that edition,
-- and a module outside the package -- the standard library, a dependency -- is
-- checked by its own, which is edition 1 until it says otherwise.

local parser = require("nupp.compiler.syntax.parser")
local check = require("nupp.compiler.check")
local envMod = require("nupp.compiler.project.env")
local fs = require("nupp.compiler.fs")
local tempProject = require("helpers.projectfixture").tempProject
local remove = require("helpers.projectfixture").remove

-- One environment serves every check: a check of `test.nupp` leaves nothing in
-- it another reads, and building one costs more than the checks it serves.
local sharedEnv

local function diagnostics(src, edition)
    local result = parser.parse(src, "test.nupp")
    testAssert.eq(#result.errors, 0, "syntax errors in test source")
    sharedEnv = sharedEnv or envMod.new(".")
    return check.check(result, "test.nupp", sharedEnv, {edition = edition}), result
end

local function withCode(src, edition, code)
    local found = {}
    for _, diag in ipairs((diagnostics(src, edition))) do
        if diag.code == code then
            found[#found + 1] = diag
        end
    end

    return found
end

local function errorsOf(src, edition)
    local found = {}
    for _, diag in ipairs((diagnostics(src, edition))) do
        if diag.severity == "error" then
            found[#found + 1] = diag.code .. " " .. diag.msg
        end
    end

    return found
end

local function noErrors(src, edition, label)
    local found = errorsOf(src, edition)
    testAssert.eq(#found, 0, label .. ": " .. table.concat(found, "; "))
end

local function onlyFix(diag)
    testAssert.eq(#diag.fixes, 1, "one fix")
    testAssert.eq(#diag.fixes[1].edits, 1, "one edit")
    return diag.fixes[1].title, diag.fixes[1].edits[1].newText
end

local M = {}

function M.aModuleIsCheckedByEditionOneUnlessItsPackageSaysTwo()
    local _, unset = diagnostics("return 1\n", nil)
    testAssert.eq(unset.edition, 1, "a file with no package is edition 1")
    local _, two = diagnostics("return 1\n", 2)
    testAssert.eq(two.edition, 2, "asking for edition 2 checks by it")
end

function M.numberIsRefusedInEditionTwoWithTheTypeItsInitializerImplies()
    local cases = {
        {"local count: number = 1\nreturn count\n", "i64"},
        {"local ratio: number = 0.5\nreturn ratio\n", "f64"},
        {"local function half(x: number): number\n    return x / 2\nend\nreturn half\n", "f64"},
    }
    for _, case in ipairs(cases) do
        local found = withCode(case[1], 2, "NUPP2152")
        testAssert.eq(#found >= 1, true, "number is refused\n" .. case[1])
        testAssert.eq(found[1].line, 1, "at the annotation")
        local title, text = onlyFix(found[1])
        testAssert.eq(text, case[2], "the fix writes the implied type\n" .. case[1])
        testAssert.eq(title, "write `" .. case[2] .. "`", "and says so")
        testAssert.eq(#withCode(case[1], 1, "NUPP2152"), 0, "edition 1 keeps number\n" .. case[1])
    end
end

function M.editionTwoSpellsSizedTypesShort()
    local src = "local small: i32 = 1\nlocal big: u64 = 2\nlocal wide: f64 = 0.5\n"
        .. "local narrow: f32 = 0.25\nreturn small, big, wide, narrow\n"
    noErrors(src, 2, "short names resolve in edition 2")
    testAssert.eq(#errorsOf(src, 1) > 0, true, "and are not names in edition 1")
end

function M.aLongSizedNameIsRewrittenToItsShortOneInEditionTwo()
    local src = "local small: int32 = 1\nlocal wide: float64 = 0.5\nreturn small, wide\n"
    local found = withCode(src, 2, "NUPP2153")
    testAssert.eq(#found, 2, "both long names are reported")
    local title, text = onlyFix(found[1])
    testAssert.eq(text, "i32", "the fix writes the short name")
    testAssert.eq(title, "write `i32`", "and says so")
    testAssert.eq(select(2, onlyFix(found[2])), "f64", "for floats too")
    noErrors(src, 1, "edition 1 spells them long")
end

function M.theUnsizedNamesAreRetiredForTheWidthsTheyMean()
    local src = "local count: integer = 1\nlocal ratio: float = 0.5\nreturn count, ratio\n"
    local found = withCode(src, 2, "NUPP2153")
    testAssert.eq(#found, 2, "integer and float are reported")
    testAssert.eq(select(2, onlyFix(found[1])), "i64", "integer is i64")
    testAssert.eq(select(2, onlyFix(found[2])), "f64", "float is f64")
    noErrors(src, 1, "edition 1 keeps them")
end

-- What the manifest says reaches the checker through the package: one source,
-- two manifests, two results.
function M.thePackageManifestChoosesTheEdition()
    local source = "local count: number = 1\nreturn count\n"

    local function codes(manifestExtra)
        local dir = tempProject({
            ["nupp.lua"] = 'return {include = {"src"}' .. manifestExtra .. "}\n",
            ["src/main.nupp"] = source,
        })
        local found = {}
        require("nupp.tools.build.project").check(dir, {diagnostics = found})
        remove(dir)
        local seen = {}
        for _, diag in ipairs(found) do
            seen[diag.code] = true
        end

        return seen
    end

    testAssert.eq(codes("")["NUPP2152"], nil, "a package with no edition is edition 1")
    testAssert.eq(codes(", edition = 1")["NUPP2152"], nil, "and so is one that names 1")
    testAssert.eq(codes(", edition = 2")["NUPP2152"], true, "edition 2 refuses number")
end

function M.onlyThePackagesOwnModulesTakeItsEdition()
    local dir = tempProject({
        ["nupp.lua"] = 'return {include = {"src"}, edition = 2}\n',
        ["src/main.nupp"] = "return 1\n"
    })
    local env = envMod.new(dir, {config = {include = {"src"}, edition = 2}})
    testAssert.eq(env.editionForPath(env, fs.join(dir, "src/main.nupp")), 2, "the package's module")
    local outside = fs.join(dir, "../elsewhere/edition.nupp")
    testAssert.eq(env.editionForPath(env, outside), 1, "a module outside the package")
    remove(dir)
end

return M
