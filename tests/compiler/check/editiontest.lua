local testAssert = require("assert")
-- Editions: one source, checked as a package of each edition. A package names
-- its edition in its manifest, every module in it is checked by that edition,
-- and a module outside the package -- the standard library, a dependency -- is
-- checked by its own, which is edition 1 until it says otherwise.

local parser = require("nupp.compiler.syntax.parser")
local check = require("nupp.compiler.check")
local envMod = require("nupp.compiler.project.env")
local fs = require("nupp.compiler.fs")
local tempProject = require("helpers.tempproject").create
local remove = require("helpers.scratchdir").remove

local function diagnostics(src, edition)
    local result = parser.parse(src, "test.nupp")
    testAssert.eq(#result.errors, 0, "syntax errors in test source")
    return check.check(result, "test.nupp", envMod.new("."), {edition = edition}), result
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

function M.aTypeThePackageDeclaresWithABuiltinsLongNameIsThatTypeInEditionTwo()
    local alias = "local type int32 = string\nlocal name: int32 = \"x\"\nreturn name\n"
    testAssert.eq(#withCode(alias, 2, "NUPP2153"), 0, "no short name is offered for the package's own int32")
    noErrors(alias, 2, "edition 2 reads it as the package's alias")
    local numbered = "local type number = string\nlocal n: number = \"x\"\nreturn n\n"
    testAssert.eq(#withCode(numbered, 2, "NUPP2152"), 0, "a declared number is no retired number")
    noErrors(numbered, 2, "and is the package's type")
    testAssert.eq(
        #withCode("local small: int32 = 1\nreturn small\n", 2, "NUPP2153"),
        1,
        "the builtin's name is refused"
    )
    testAssert.eq(#errorsOf(alias, 1) > 0, true, "edition 1 still reads int32 as the builtin")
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

function M.anIntegerConstantDefaultsToI64InEditionTwo()
    -- Edition 1 widens an inferred integer to `number`, which a closure reading
    -- the local sees; edition 2 binds `i64`.
    local function source(width)
        return "local count = 1\nlocal function later(): " .. width .. "\n    return count\nend\nreturn later\n"
    end

    testAssert.eq(#errorsOf(source("int64"), 1), 1, "edition 1 binds number")
    noErrors(source("i64"), 2, "edition 2 binds i64")
end

function M.aConstantIsHeldToTheTypeItMeetsExactly()
    local fits = {
        "local small: u8 = 255",
        "local least: i8 = -128",
        "local most: i64 = 9223372036854775807",
        "local least: i64 = -9223372036854775808",
        "local wide: u64 = 18446744073709551615",
        "local mask: u32 = 0xFFFFFFFF",
        "local ratio: f32 = 0.5",
        "local count = 9223372036854775807",
    }
    for _, line in ipairs(fits) do
        testAssert.eq(#withCode(line .. "\nreturn 0\n", 2, "NUPP2155"), 0, line)
    end
    local refused = {
        {"local small: u8 = 256", "the constant 256 does not fit u8"},
        {"local least: i8 = -129", "the constant -129 does not fit i8"},
        {"local positive: u32 = -1", "the constant -1 does not fit u32"},
        {"local wide: u64 = 18446744073709551616", "the constant 18446744073709551616 does not fit u64"},
        {"local count = 9223372036854775808", "the constant 9223372036854775808 does not fit i64"},
        {"local mask: u32 = 0x100000000", "the constant 0x100000000 does not fit u32"},
        {"local huge = 1e400", "the constant 1e400 does not fit f64"},
    }
    for _, case in ipairs(refused) do
        local found = withCode(case[1] .. "\nreturn 0\n", 2, "NUPP2155")
        testAssert.eq(#found, 1, case[1])
        testAssert.eq(found[1].msg, case[2], case[1])
        testAssert.eq(found[1].line, 1, "at the literal")
    end
    testAssert.eq(#withCode("local count = 9223372036854775808\nreturn count\n", 1, "NUPP2155"), 0, "edition 1 rounds")
end

function M.anEmptyTableWithNoTypeIsAnnotatedByItsFirstUse()
    local cases = {
        {"local names = {}\nnames[#names] = \"ada\"\nreturn names\n", "names: {string}"},
        {"local ages = {}\nages[\"ada\"] = 36\nreturn ages\n", "ages: {[string]: i64}"},
        {"local seen = {}\nseen.ada = true\nreturn seen\n", "seen: {[string]: boolean}"},
        {"local list = {}\ntable.insert(list, 0.5)\nreturn list\n", "list: {f64}"},
        {"local bag = {}\nreturn bag\n", "bag: {any}"},
    }
    for _, case in ipairs(cases) do
        local found = withCode(case[1], 2, "NUPP2154")
        testAssert.eq(#found, 1, "an empty {} is refused\n" .. case[1])
        local _, text = onlyFix(found[1])
        testAssert.eq(text, case[2], "the fix annotates it by its use\n" .. case[1])
        testAssert.eq(#withCode(case[1], 1, "NUPP2154"), 0, "edition 1 keeps the untyped table\n" .. case[1])
    end
    for _, src in ipairs({
        "local names: {string} = {}\nreturn names\n",
        "local point = {x = 1}\nreturn point\n",
        "local function take(names: {string}): {string}\n    return names\nend\nreturn take({})\n",
    }) do
        testAssert.eq(#withCode(src, 2, "NUPP2154"), 0, "a {} with a type to take\n" .. src)
    end
end

function M.aFunctionReturningAnEmptyTableNamesItsResult()
    local src = "local function make()\n    return {}\nend\nreturn make\n"
    local found = withCode(src, 2, "NUPP2154")
    testAssert.eq(#found, 1, "the empty {} is refused")
    local _, text = onlyFix(found[1])
    testAssert.eq(text, "): {any}", "the fix annotates the result")
    testAssert.eq(#withCode(src, 1, "NUPP2154"), 0, "edition 1 returns a table")
    testAssert.eq(#withCode("return {}\n", 2, "NUPP2154"), 0, "a module's own return is not a function's")
end

-- Run a source as a module of a package of `edition`, through the compiler `nupp
-- run` uses, which checks it again by that package's edition.
local function run(src, edition)
    local dir = tempProject({["nupp.lua"] = 'return {include = {"."}, edition = ' .. edition .. "}\n"})
    local path = fs.join(dir, "main.nupp")
    local result = parser.parse(src, path)
    testAssert.eq(#result.errors, 0, "syntax errors in test source")
    local env = envMod.new(dir)
    local errors = {}
    for _, diag in ipairs(require("helpers.fragment").check(result, path, env, {})) do
        if diag.severity == "error" then
            errors[#errors + 1] = diag.code .. " " .. diag.msg
        end
    end
    testAssert.eq(result.edition, edition, "checked by the package's edition")
    testAssert.eq(#errors, 0, "check: " .. table.concat(errors, "; ") .. "\n" .. src)
    local results = table.pack(require("program").run(result, "main", path))
    remove(dir)

    return table.unpack(results, 1, results.n)
end

function M.editionTwoIndexesFromZero()
    local first, last, count = run("local a: {i64} = {10, 20, 30}\nreturn a[0], a[2], #a\n", 2)
    testAssert.eq(first, 10, "a[0] is the first element")
    testAssert.eq(last, 30, "a[2] the third")
    testAssert.eq(count, 3, "#a still counts the elements")
    first, last = run("local a: {int64} = {10, 20, 30}\nreturn a[1], a[3]\n", 1)
    testAssert.eq(first, 10, "edition 1 counts from 1")
    testAssert.eq(last, 30, "to #a")
end

function M.editionTwoWritesAndTuplesIndexFromZero()
    local values, written = run("local a: {i64} = {1, 2}\na[0] = 5\na[#a] = 7\nreturn a, a[0]\n", 2)
    testAssert.eq(written, 5, "a[0] = 5 writes the first element")
    testAssert.deepeq(values, {5, 2, 7}, "into the storage edition 1 reads")
    local name = run("local pair: {i64, string} = {1, \"ada\"}\nreturn pair[1]\n", 2)
    testAssert.eq(name, "ada", "a tuple's second element is pair[1]")
end

function M.anArrayBuiltByEditionOneReadsFromEditionTwo()
    local firstOf = run("return function(a: {i64}): i64\n    return a[0]\nend\n", 2)
    testAssert.eq(firstOf({7, 8, 9}), 7, "the same storage, read from 0")
end

function M.ipairsCountsFromZeroInEditionTwo()
    local src = "local out: {i64} = {}\nfor i, v in ipairs({5, 6}) do\n    out[#out] = i * 10 + v\nend\n"
    local a, b = run(src .. "return out[0], out[1]\n", 2)
    testAssert.eq(a, 5, "the first position is 0")
    testAssert.eq(b, 16, "and the second 1")
    a, b = run(src:gsub("i64", "int64"):gsub("#out%]", "#out + 1]") .. "return out[1], out[2]\n", 1)
    testAssert.eq(a, 15, "edition 1 counts from 1")
    testAssert.eq(b, 26, "to #a")
end

function M.libraryPositionsCountFromZeroInEditionTwo()
    local front, removed, count = run(
        "local t: {i64} = {1, 2, 3}\ntable.insert(t, 0, 9)\nlocal removed = table.remove(t, 1)\n"
        .. "return t[0], removed, #t\n",
        2
    )
    testAssert.eq(front, 9, "table.insert at 0 puts it first")
    testAssert.eq(removed, 1, "table.remove at 1 takes the second")
    testAssert.eq(count, 3, "leaving three")
    front, removed = run(
        "local t: {int64} = {1, 2, 3}\ntable.insert(t, 1, 9)\nlocal removed = table.remove(t, 2)\n"
        .. "return t[1], removed\n",
        1
    )
    testAssert.eq(front, 9, "edition 1 inserts at 1")
    testAssert.eq(removed, 1, "and removes at 2")
    local middle, head, tail = run(
        "return (\"hello\"):sub(1, 3), string.sub(\"hello\", 0, 0), (\"hello\"):sub(-2)\n",
        2
    )
    testAssert.eq(middle, "ell", "sub(1, 3) is positions 1 to 3 from 0")
    testAssert.eq(head, "h", "position 0 is the first byte")
    testAssert.eq(tail, "lo", "a negative constant still counts from the end")
    testAssert.eq((run("return (\"hello\"):sub(1, 3)\n", 1)), "hel", "edition 1 counts from 1")
end

function M.findReportsPositionsFromZeroInEditionTwo()
    local first, last = run("return string.find(\"hello\", \"ll\")\n", 2)
    testAssert.eq(first, 2, "the match starts at position 2")
    testAssert.eq(last, 3, "and ends at 3")
    first, last = run("return string.find(\"hello\", \"ll\")\n", 1)
    testAssert.eq(first, 3, "edition 1 reports from 1")
    testAssert.eq(last, 4, "to the last byte")
    first, last = run("return (\"hello\"):find(\"l\", 3)\n", 2)
    testAssert.eq(first, 3, "a method's init is a position from 0 too")
    testAssert.eq(last, 3, "and so is what it reports")
    local start, finish, key = run("return string.find(\"key=v\", \"(%a+)=\")\n", 2)
    testAssert.eq(start, 0, "a match at the front starts at 0")
    testAssert.eq(finish, 3, "its end counts from 0")
    testAssert.eq(key, "key", "and its captures follow")
    testAssert.eq(run("return string.find(\"abc\", \"z\")\n", 2), nil, "a miss is nil")
    local src = "local s = \"hello\"\nlocal from, to = s:find(\"ll\")\nif from and to then\n"
        .. "    return s:sub(from, to)\nend\nreturn nil\n"
    testAssert.eq(run(src, 2), "ll", "what find reports is what sub reads")
    testAssert.eq(run(src, 1), "ll", "in either edition")
end

function M.ipairsAsAValueCountsFromZeroInEditionTwo()
    local src = "local a: {i64} = {5, 6}\nlocal step = ipairs(a)\nlocal out: {i64} = {}\nfor i, v in step do\n"
        .. "    out[#out] = i * 10 + v\nend\nreturn out[0], out[1]\n"
    local a, b = run(src, 2)
    testAssert.eq(a, 5, "the iterator starts at position 0")
    testAssert.eq(b, 16, "and then 1")
end

function M.unpackMatchAndDecodingCountFromZeroInEditionTwo()
    local a, b = run("return table.unpack({1, 2, 3}, 1, 2)\n", 2)
    testAssert.eq(a, 2, "table.unpack's range counts from 0")
    testAssert.eq(b, 3, "to its last position")
    a, b = run("return table.unpack({1, 2, 3}, 1, 2)\n", 1)
    testAssert.eq(a, 1, "edition 1 counts from 1")
    testAssert.eq(b, 2, "to its last position")
    testAssert.eq(run("return string.match(\"a1b2\", \"%d\", 2)\n", 2), "2", "match's init is a position")
    testAssert.eq(run("return string.match(\"a1b2\", \"%d\", 2)\n", 1), "1", "from 1 in edition 1")
    local codepoint, after = run("return utf8.decodeat(\"A\\u{20AC}\", 1)\n", 2)
    testAssert.eq(codepoint, 0x20ac, "decodeat reads the scalar at offset 1")
    testAssert.eq(after, 4, "and reports the offset after it from 0")
    codepoint, after = run("return utf8.decodeat(\"A\\u{20AC}\", 2)\n", 1)
    testAssert.eq(codepoint, 0x20ac, "edition 1 reads it at offset 2")
    testAssert.eq(after, 5, "and reports 5")
    local before, at = run("local text = require(\"utf8\")\nreturn text.decodebefore(\"A\\u{20AC}\", 4)\n", 2)
    testAssert.eq(before, 0x20ac, "decodebefore through a local binding of the module")
    testAssert.eq(at, 1, "reports where the scalar starts, from 0")
end

function M.aPositionTheLibraryCannotMoveIsRefusedInEditionTwo()
    for _, src in ipairs({
        "local at = string.find(\"ab\", \"()b\")\nreturn at\n",
        "local at = (\"ab\"):find(\"(b)()\")\nreturn at\n",
        "local at = string.index(\"ab\", \"b\")\nreturn at\n",
    }) do
        testAssert.eq(#withCode(src, 2, "NUPP2156"), 1, "refused\n" .. src)
        testAssert.eq(#withCode(src, 1, "NUPP2156"), 0, "edition 1 reads 1-based positions\n" .. src)
    end
    for _, src in ipairs({
        "local at = string.find(\"a()b\", \"()\", 1, true)\nreturn at\n",
        "local at = string.find(\"ab\", \"[()]b\")\nreturn at\n",
        "local at = string.find(\"ab\", \"%(%)b\")\nreturn at\n",
    }) do
        testAssert.eq(#withCode(src, 2, "NUPP2156"), 0, "no position capture\n" .. src)
    end
end

-- What the manifest says reaches the checker through the package: one source,
-- two manifests, two results.
-- What running `src` as a module of a package of `edition` raises, or nil.
local function raised(src, edition)
    local ok, problem = pcall(run, src, edition)
    if ok then
        return nil
    end

    return tostring(problem)
end

function M.aStringMadeFromBytesIsCheckedInEditionTwo()
    testAssert.eq(run("return string.char(104, 0xC3, 0xA9)\n", 2), "h\195\169", "valid text passes")
    local problem = raised("return string.char(104, 255)\n", 2)
    testAssert(problem and problem:find("invalid UTF-8", 1, true), "edition 2 refuses a byte that is not text")
    testAssert(problem:find("`bytes`", 1, true), "and names bytes: " .. problem)
    testAssert.eq(run("return string.char(104, 255)\n", 1), "h\255", "edition 1 keeps binary data in a string")
    local buffered = "local buffer = bytes.Buffer.create()\nlocal lease = buffer:reserve(2)\n"
        .. "do\n    local span = lease:span()\n    span[%d], span[%d] = 104, %d\nend\n"
        .. "lease:commit(2)\nreturn buffer:tostring()\n"
    testAssert.eq(run(buffered:format(0, 1, 105), 2), "hi", "a buffer of text makes a string")
    local refused = raised(buffered:format(0, 1, 255), 2)
    testAssert(
        refused and refused:find("invalid UTF-8", 1, true),
        "a buffer's bytes are checked as they become a string"
    )
    testAssert.eq(run(buffered:format(1, 2, 255), 1), "h\255", "edition 1 makes any string of a buffer")
end

function M.aStringReadFromAFileIsCheckedInEditionTwo()
    local dir = tempProject({["text.txt"] = "caf\195\169\n", ["binary.bin"] = "a\255\n"})
    local text, binary = fs.join(dir, "text.txt"), fs.join(dir, "binary.bin")

    local function reading(path, how)
        return (
            'local f = assert(io.open(%q, "rb"))\nlocal got = %s\nf:close()\nreturn tostring(got)\n'
        ):format(path, how)
    end

    testAssert.eq(run(reading(text, 'f:read("a")'), 2), "caf\195\169\n", "a file of text reads")
    testAssert.eq(run(reading(binary, 'f:read("a")'), 1), "a\255\n", "edition 1 reads any bytes")
    for _, how in ipairs({'f:read("a")', 'f:read("l", "l")', 'f:lines()()'}) do
        local problem = raised(reading(binary, how), 2)
        testAssert(problem and problem:find("invalid UTF-8", 1, true), how .. " refuses binary data in edition 2")
    end
    local lines = ("local n = 0\nfor line in io.lines(%q) do n = n + #line end\nreturn n\n")
    testAssert.eq(run(lines:format(text), 2), 5, "io.lines reads text")
    testAssert(raised(lines:format(binary), 2), "io.lines refuses binary data in edition 2")
    remove(dir)
end

-- The call `src`'s first statement makes, checked as edition `edition`.
local function checkedCall(src, edition)
    local result = parser.parse(src, "test.nupp")
    testAssert.eq(#result.errors, 0, "syntax errors in test source")
    check.check(result, "test.nupp", envMod.new("."), {edition = edition})
    local stat = result.root.blocks[1].stats
    local last = stat[#stat]

    return (last.exprs or {})[1]
end

-- The `utf8` function a call was handed to, or nil when it was left alone.
local function checkedBy(call)
    local callee = call and call.kind == "call" and call.obj
    local loader = callee and callee.kind == "dotIndex" and callee.obj
    if loader and loader.kind == "call" and loader.obj.kind == "name" and loader.obj.token.text == "require" then
        return callee.name.text
    end

    return nil
end

function M.aStringReceivedFromCIsCheckedInEditionTwo()
    local src = "cdef function getenv(name: cstring): cstring?\nlocal home = getenv(\"HOME\")\n"
    testAssert.eq(checkedBy(checkedCall(src, 2)), "checkedc", "a C string is checked where it arrives")
    testAssert.eq(checkedBy(checkedCall(src, 1)), nil, "edition 1 takes it as it comes")
    testAssert.eq(
        checkedBy(checkedCall("local function name(): string return \"x\" end\nlocal got = name()\n", 2)),
        nil,
        "a Nupp function's string is text already"
    )
end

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
