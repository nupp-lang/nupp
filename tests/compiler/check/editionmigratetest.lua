local testAssert = require("assert")
-- `nupp migrate --edition 2`: each rewrite the editions design lists, shown on a
-- site the tool rewrites and a site it flags instead, the flagged records the
-- command reports, and a package migrated twice changing nothing the second time.

local envMod = require("nupp.compiler.project.env")
local parser = require("nupp.compiler.syntax.parser")
local check = require("nupp.compiler.check")
local fs = require("nupp.compiler.fs")
local migrate = require("nupp.tools.editionmigrate")
local tempProject = require("tests.helpers.tempproject").create
local remove = require("tests.helpers.scratchdir").remove

local function planned(src)
    local plan, why = migrate.planSource(src, "test.nupp", envMod.new(".", {cache = false}))
    testAssert.eq(why, nil, "the source plans")
    -- Nothing a fix of edition 2's could still write is left.
    local again = parser.parse(plan.text, "test.nupp")
    testAssert.eq(#again.errors, 0, "the migrated source parses\n" .. plan.text)
    for _, diagnostic in ipairs(check.check(again, "test.nupp", envMod.new(".", {cache = false}), {edition = 2})) do
        local old = diagnostic.code == "NUPP2173" or diagnostic.code == "NUPP2174"
        local left = old and diagnostic.fixes ~= nil and #diagnostic.fixes > 0
        testAssert.eq(left, false, diagnostic.code .. " is left with a fix in\n" .. plan.text)
    end

    return plan
end

local function rules(list)
    local found = {}
    for _, item in ipairs(list) do
        found[#found + 1] = item.rule .. "@" .. item.line
    end
    table.sort(found)

    return table.concat(found, " ")
end

local function contains(text, piece, label)
    testAssert.eq(text:find(piece, 1, true) ~= nil, true, label .. ": expected `" .. piece .. "` in\n" .. text)
end

local function flaggedOnly(plan, rule)
    local found = {}
    for _, flag in ipairs(plan.flagged) do
        if flag.rule == rule then
            found[#found + 1] = flag
        end
    end

    return found
end

local M = {}

function M.aLoopOverAnArrayCountsFromZeroWhenItsIndexOnlyIndexesTheArray()
    local plan = planned(
        table.concat(
            {
                "local t: {integer} = {1, 2, 3}",
                "local sum = 0",
                "for i = 1, #t do",
                "    sum = sum + t[i] + t[i - 1]",
                "end",
                "for i = 1, #t do",
                "    print(i, t[i])",
                "end",
                "return sum",
                "",
            },
            "\n"
        )
    )
    contains(plan.text, "for i = 0, #t - 1 do\n    sum = sum + t[i] + t[i - 1]", "the loop moves and its keys stay")
    contains(
        plan.text,
        "for i = 1, #t do\n    print(i, t[i - 1])",
        "the loop that prints its index keeps its count, and its key is one less"
    )
    testAssert.eq(rules(plan.flagged), "", "nothing is left to a person")
end

function M.aProgramHeldInAStringMigratesWhereItStands()
    local plan = planned(
        table.concat(
            {
                "local one = \"local t: {integer} = {1, 2}\\nreturn t[1]\\n\"",
                "local long = [[",
                "    local names: {string} = {\"a\"}",
                "    return names[#names]",
                "]]",
                "local word = \"return\"",
                "local lines = {\"local t: {integer} = {1}\", \"return t[1]\"}",
                "return one, long, word, lines",
                "",
            },
            "\n"
        )
    )
    contains(plan.text, "local one = \"local t: Array<i64> = {1, 2}\\nreturn t[0]\\n\"", "a quoted program")
    contains(plan.text, "    local names: Array<string> = {\"a\"}\n    return names[#names - 1]\n]]", "a long one")
    contains(plan.text, "local word = \"return\"", "a word is left")
    contains(plan.text, "{\"local t: {integer} = {1}\", \"return t[1]\"}", "and so are the pieces of a program")
    testAssert.eq(rules(plan.flagged), "", "nothing is flagged")
end

function M.aNumberTheToolCannotFollowKeysAnArrayOneLess()
    local plan = planned(
        table.concat(
            {
                "local t: {integer} = {1, 2, 3}",
                "local s = \"abc\"",
                "local function at(k: integer, name: any): integer",
                "    return t[k] + t[k * 2] + t[name]",
                "end",
                "for i = 1, #s do",
                "    print(i, s:byte(i), s:sub(i, i + 1))",
                "end",
                "for i = 2, #t do",
                "    t[i] = t[i - 1]",
                "end",
                "return at",
                "",
            },
            "\n"
        )
    )
    contains(plan.text, "    return t[k - 1] + t[k * 2 - 1] + t[(name as ", "a numeric key is the same element one less")
    contains(plan.text, ") - 1]\nend", "and a key held as an any is cast to the position it is")
    contains(plan.text, "    print(i, s:byte(i - 1), s:sub(i - 1, i))", "a counter from 1 is never a position from the end")
    contains(plan.text, "for i = 2, #t do\n    t[i - 1] = t[i - 2]", "a loop from elsewhere keeps its count")
    testAssert.eq(rules(plan.flagged), "", "nothing is left to a person")
end

function M.anIpairsLoopKeepsAnIndexThatOnlyIndexesTheArray()
    local plan = planned(
        table.concat(
            {
                "local t: {string} = {\"a\"}",
                "for i, v in ipairs(t) do",
                "    print(t[i], v)",
                "end",
                "for i, v in ipairs(t) do",
                "    print(i, v)",
                "end",
                "return t",
                "",
            },
            "\n"
        )
    )
    contains(plan.text, "    print(t[i], v)", "an index that keys its array is the same in both editions")
    contains(plan.text, "    print((i + 1), v)", "an index printed as a number is the count it was")
    testAssert.eq(rules(plan.flagged), "", "nothing is left to a person")
end

function M.anIpairsIndexUsedAsANumberIsWrittenAsTheCountItWas()
    local plan = planned(
        table.concat(
            {
                "local t: {string} = {\"a\", \"b\"}",
                "local u: {string} = {\"c\", \"d\", \"e\", \"f\"}",
                "local s = \"hello\"",
                "for i, v in ipairs(t) do",
                "    print(i - 1, i + 2, i * 2, u[i * 2], s:sub(i, i + 1), v)",
                "end",
                "return t",
                "",
            },
            "\n"
        )
    )
    contains(
        plan.text,
        "    print(i, i + 3, (i + 1) * 2, u[(i + 1) * 2 - 1], s:sub(i, i + 1), v)",
        "each use reads what edition 1 read"
    )
    testAssert.eq(rules(plan.flagged), "", "nothing is left to a person")
end

function M.anExpressionOfAPositionThatMovesIsFlaggedRatherThanShifted()
    local plan = planned(
        table.concat(
            {
                "local t: {string} = {\"a\"}",
                "local u: {string} = {\"b\", \"c\"}",
                "for i, v in ipairs(t) do",
                "    print(u[i + 1], v)",
                "end",
                "local s = \"hello\"",
                "local at = s:find(\"l\")",
                "return at and s:sub(1, at - 1)",
                "",
            },
            "\n"
        )
    )
    contains(plan.text, "    print(u[i + 1], v)", "a position keys another array alike")
    contains(plan.text, "return at and s:sub(0, at - 1)", "and so is a reported position's arithmetic")
    testAssert.eq(rules(plan.flagged), "", "nothing is left to a person")
end

function M.anAppendCountedFromTheLengthBecomesTheEditionTwoAppend()
    local plan = planned(
        table.concat(
            {"local t: {string} = {}", "t[#t + 1] = \"a\"", "local n = 1", "t[n] = \"b\"", "return t", "",},
            "\n"
        )
    )
    contains(plan.text, "t:push(\"a\")", "the append")
    testAssert.eq(rules(plan.rewrites), "append@2 collection@1 method@2 position@4", "by each rule")
    contains(plan.text, "t[n - 1] = \"b\"", "a counter the tool cannot follow keys one less")
    testAssert.eq(rules(plan.flagged), "", "nothing is left to a person")
end

function M.aTableFilledAtALoopsPositionsIsAList()
    local plan = planned(
        table.concat(
            {
                "local t: {string} = {\"a\"}",
                "local out, seen = {}, {}",
                "for i, v in ipairs(t) do",
                "    out[i] = v",
                "end",
                "for i = 1, #t do",
                "    seen[i] = out[i]",
                "end",
                "return out[1], seen",
                "",
            },
            "\n"
        )
    )
    contains(plan.text, "local out: Array<string>, seen: Array<any> = {}, {}", "both are lists")
    contains(plan.text, "    out[i] = v", "the index counts from 0 on both sides")
    contains(plan.text, "for i = 0, #t - 1 do", "and so does the counter once it moves")
    contains(plan.text, "return out[0], seen", "a constant position into one moves")
    testAssert.eq(rules(plan.flagged), "", "nothing is left to a person")
end

function M.anEmptyTableAppendedToTakesTheArrayAnnotation()
    local plan = planned("local names = {}\nnames[#names + 1] = \"x\"\nreturn names[1]\n")
    contains(plan.text, "local names: Array<string> = {}", "the annotation its use implies")
    contains(plan.text, "names:push(\"x\")", "and the append")
    contains(plan.text, "return names[0]", "and a constant position into it moves")
    testAssert.eq(rules(plan.flagged), "", "nothing is left to a person")
end

function M.constantPositionsAndLibraryPositionsCountFromZero()
    local plan = planned(
        table.concat(
            {
                "local t: {integer} = {1, 2, 3}",
                "local s = \"hello\"",
                "local function tail(k: integer): string",
                "    return s:sub(k)",
                "end",
                "table.insert(t, 1, 0)",
                "return t[1], t[#t], t[#t - 1], s:sub(2, 3), string.sub(s, -2), select(2, \"a\", \"b\"), tail",
                "",
            },
            "\n"
        )
    )
    contains(plan.text, "t:insert(0, 0)", "an inserted position")
    contains(
        plan.text,
        "t[0], t[#t - 1], t[#t - 2], s:sub(1, 2), string.sub(s, -2), select(1, \"a\", \"b\")",
        "the rest"
    )
    contains(plan.text, "    return s:sub(k - 1)", "a position passed in from elsewhere is one less, whatever its sign")
    testAssert.eq(rules(plan.flagged), "", "nothing is left to a person")
end

function M.thePositionsFindReportsAreFollowedToTheLibraryPositionsTheyFeed()
    local plan = planned(
        table.concat(
            {
                "local s = \"hello\"",
                "local a, b = s:find(\"l\")",
                "if a then",
                "    print(s:sub(a, b))",
                "end",
                "local at = s:find(\"o\")",
                "return at and at + 1",
                "",
            },
            "\n"
        )
    )
    contains(plan.text, "    print(s:sub(a, b))", "followed positions are left as they are")
    contains(plan.text, "return at and at + 2", "a reported position used as a number is the count it was")
    testAssert.eq(rules(plan.flagged), "", "nothing is left to a person")
end

function M.aTableMeasuredByItsOwnLengthIsAList()
    local plan = planned(
        table.concat(
            {
                "local seen, stack = {}, {}",
                "for _, name in ipairs({\"a\", \"b\"}) do",
                "    seen[name], stack[#stack + 1] = true, name",
                "end",
                "local top = stack[#stack]",
                "stack[#stack] = nil",
                "return seen, top",
                "",
            },
            "\n"
        )
    )
    contains(plan.text, "seen: Map<string, boolean>, stack: Array<string> = {}, {}", "each table by its own use")
    contains(plan.text, "seen[name], stack[#stack] = true, name", "an append beside another assignment")
    contains(plan.text, "local top = stack[#stack - 1]\nstack:pop()", "the last value read and taken away")
    testAssert.eq(rules(plan.flagged), "", "nothing is left to a person")
end

function M.numberAndSizedNamesTakeTheTypesEditionTwoNames()
    local plan = planned(
        table.concat(
            {
                "local n: number = 3",
                "local ratio: number = 0.5",
                "local w: int32 = 2",
                "local u: uint8 = 1",
                "local big = 18446744073709551615",
                "return n, ratio, w, u, big",
                "",
            },
            "\n"
        )
    )
    contains(
        plan.text,
        "local n: i64 = 3\nlocal ratio: f64 = 0.5\nlocal w: i32 = 2\nlocal u: u8 = 1",
        "the short names"
    )
    testAssert.eq(rules(plan.rewrites), "number@1 number@2 sized@3 sized@4", "by rule")
    testAssert.eq(rules(plan.flagged), "constant@5", "a constant no edition 2 type holds is flagged")
end

-- Reads, stores and loops the compiler writes against an array's list say what its
-- numbers are as the ones it writes through the array's methods do.
function M.numbersAreInferredThroughAnArraysElements()
    local plan = planned(
        table.concat(
            {
                "local function sum(): number",
                "    local values: {number} = {1, 2, 3}",
                "    local total: number = 0",
                "    for i = 1, #values do",
                "        total = total + values[i]",
                "    end",
                "    for _, value in ipairs(values) do",
                "        total = total + value",
                "    end",
                "    values[1] = 4",
                "    return total + values[2]",
                "end",
                "local halves: {number} = {}",
                "halves[1] = 0.5",
                "local first: number = halves[1]",
                "local kept: number = 0",
                "for _, half in ipairs(halves) do",
                "    kept = half",
                "end",
                "local grown: {number} = {1}",
                "for i = 1, #grown do",
                "    grown[i] = grown[i] / 4",
                "end",
                "return sum(), first, kept, grown",
                "",
            },
            "\n"
        )
    )
    contains(plan.text, "sum(): i64", "a result added from elements")
    contains(plan.text, "values: Array<i64>", "whole elements")
    contains(plan.text, "total: i64", "a total of elements")
    contains(plan.text, "halves: Array<f64>", "a fraction stored in an element")
    contains(plan.text, "first: f64", "a read of that element")
    contains(plan.text, "kept: f64", "a loop over those elements")
    contains(plan.text, "grown: Array<f64>", "a fraction stored in a loop")
end

function M.aStoreToSeveralElementsMigrates()
    local plan = planned(
        table.concat(
            {
                "local lists: {[string]: {integer}} = {}",
                "local counts: {[string]: integer} = {}",
                "lists.a, counts.a = {}, 0",
                "local names = {\"a\", \"b\"}",
                "for index = 1, #names do",
                "    lists[names[index]], counts[names[index]] = {}, index",
                "end",
                "return lists, counts",
                "",
            },
            "\n"
        )
    )
    contains(plan.text, "= {}, 0", "the tables stored take the type of their place")
    contains(plan.text, "]] = {}, index", "in a loop too")
end

function M.aDeclaredTypeNamedLikeASizedOneIsFlagged()
    local plan = planned("local type int32 = string\nlocal name: int32 = \"x\"\nreturn name\n")
    contains(plan.text, "local name: int32 = \"x\"", "a package's own int32 is not renamed")
    testAssert.eq(#plan.rewrites, 0, "nothing is rewritten")
    testAssert.eq(rules(plan.flagged), "sized@2", "the use, which edition 1 read as the builtin, is flagged")
end

function M.aStringMadeFromBytesAndReadAsBytesBecomesABuffer()
    local plan = planned(
        table.concat(
            {
                "local header = string.char(137, 80, 78)",
                "local first = header:byte(1)",
                "local rest = header:sub(2, 3)",
                "local size = #header",
                "local pad = string.rep(string.char(0), 4)",
                "local zero = string.byte(pad, 4)",
                "local shown = string.char(255)",
                "print(shown)",
                "return first, rest, size, zero",
                "",
            },
            "\n"
        )
    )
    testAssert.eq(
        plan.text,
        table.concat(
            {
                "import bytes",
                "",
                "local header = bytes.Buffer.create(3)",
                "header:resize(3)",
                "header:writeu8(0, 137)",
                "header:writeu8(1, 80)",
                "header:writeu8(2, 78)",
                "local first = header:readu8(0)",
                "local rest = header:readstring(1, 2)",
                "local size = #header",
                "local pad = bytes.Buffer.create(4)",
                "pad:resize(4)",
                "for offset = 0, 4 - 1 do",
                "    pad:writeu8(offset, 0)",
                "end",
                "local zero = pad:readu8(3)",
                "local shown = string.char(255)",
                "print(shown)",
                "return first, rest, size, zero",
                "",
            },
            "\n"
        ),
        "byte values become a buffer and their reads its API"
    )
    testAssert.eq(rules(plan.rewrites), "bytes@1 bytes@5", "by the bytes rule")
    local flags = flaggedOnly(plan, "bytes")
    testAssert.eq(#flags, 1, "a made string printed as text is flagged")
    testAssert.eq(flags[1].line, 7, "at the call")
    testAssert.eq(flags[1].col, 15, "its column")
    local parsed = parser.parse(plan.text, "test.nupp")
    local errors = {}
    for _, diag in ipairs(check.check(parsed, "test.nupp", envMod.new(".", {cache = false}), {edition = 2})) do
        if diag.severity == "error" then
            errors[#errors + 1] = diag.code .. " " .. diag.message
        end
    end
    testAssert.eq(table.concat(errors, "; "), "", "the output checks by edition 2")
end

function M.aLiteralThatIsNotTextIsFlagged()
    local plan = planned("local magic = \"\\x89PNG\"\nreturn magic\n")
    local flags = flaggedOnly(plan, "bytes")
    testAssert.eq(#flags, 1, "its bytes belong in `bytes`")
    testAssert.eq(flags[1].line, 1, "at the literal")
end

function M.aFlaggedSiteIsADiagnosticWithItsRuleReasonAndPosition()
    local src = "local function at(s: string): string\n    return s:sub(0)\nend\nreturn at\n"
    local dir = tempProject({["nupp.lua"] = "return {}\n", ["at.nupp"] = src})
    local path = dir .. "/at.nupp"
    local plan = assert(migrate.planSource(src, path, envMod.new(dir, {cache = false})))
    testAssert.eq(#plan.flagged, 1, "one flag")
    local flag = plan.flagged[1]
    testAssert.eq(flag.diagnostic.code, migrate.FLAGGED, "under the migration's code")
    testAssert.eq(flag.diagnostic.severity, "warning", "as a warning")
    testAssert.eq(flag.rule, "position", "with its rule")
    testAssert.eq(flag.diagnostic.notes[1], "rule: position", "which --json carries as a note")
    testAssert.eq(
        flag.diagnostic.message,
        "`0` is a position the tool cannot follow to where it was counted",
        "and its reason"
    )
    testAssert.eq(flag.line, 2, "at its line")
    testAssert.eq(flag.col, 18, "and column")
    testAssert.eq(flag.diagnostic.span.file, path, "in its file")
    local values = require("nupp.tools.cli.report").diagnosticValues({flag.diagnostic})
    testAssert.eq(values[1].code, migrate.FLAGGED, "the JSON record has the code")
    testAssert.eq(values[1].severity, "warning", "the severity")
    testAssert.eq(values[1].range.start.line, 2, "the line")
    testAssert.eq(values[1].range.start.column, 18, "the column")
    testAssert.eq(values[1].message, flag.diagnostic.message, "the reason")
    testAssert.eq(values[1].notes[1], "rule: position", "and the rule")
    remove(dir)
end

function M.thePackageMigratedAgainChangesNothing()
    local dir = tempProject({
        ["nupp.lua"] = "return {\n    include = {\"src\"},\n}\n",
        [
            "src/main.nupp"
        ] = "local t: {integer} = {1, 2}\nlocal sum = 0\nfor i = 1, #t do\n"
        .. "    sum = sum + t[i]\nend\nlocal n: number = sum\nreturn t[1], n\n",
    })
    local plan, why = migrate.planPackage(dir)
    testAssert.eq(why, nil, "the package plans")
    testAssert.eq(plan.edition, 1, "it was edition 1")
    testAssert.eq(#plan.files, 1, "one module")
    testAssert.eq(migrate.write(plan), nil, "it is written")
    local manifest = assert(fs.readFile(dir .. "/nupp.lua"))
    testAssert.eq(manifest, "return {\n    edition = 2,\n    include = {\"src\"},\n}\n", "the manifest names edition 2")
    local written = assert(fs.readFile(dir .. "/src/main.nupp"))
    contains(written, "for i = 0, #t - 1 do", "the loop")
    contains(written, "return t[0], n", "the constant position")
    contains(written, "local n: i64 = sum", "the number")

    local again = assert(migrate.planPackage(dir))
    testAssert.eq(again.edition, 2, "the output is edition 2")
    testAssert.eq(#again.files, 0, "so nothing is planned")
    testAssert.eq(migrate.write(again), nil, "and writing it changes nothing")
    testAssert.eq(fs.readFile(dir .. "/src/main.nupp"), written, "the module is as it was")
    testAssert.eq(fs.readFile(dir .. "/nupp.lua"), manifest, "and so is the manifest")
    remove(dir)
end

function M.aPackagesModulesOutsideItsIncludeRootsMigrateWithIt()
    local dir = tempProject({
        ["nupp.lua"] = "return {\n    include = {\"src\"},\n}\n",
        ["src/main.nupp"] = "return 1\n",
        ["tests/onetest.nupp"] = "local t: {integer} = {1, 2}\nreturn t[1]\n",
        ["tests/fixtures/other/nupp.lua"] = "return {}\n",
        ["tests/fixtures/other/main.nupp"] = "local t: {integer} = {1, 2}\nreturn t[1]\n",
    })
    local plan = assert(migrate.planPackage(dir))
    testAssert.eq(#plan.files, 2, "the module and the test, and not the package inside")
    contains(plan.files[2].path, "tests/onetest.nupp", "the test")
    contains(plan.files[2].text, "return t[0]", "is rewritten")
    remove(dir)
end

function M.anEmptyTablesKeysFollowWhatItIs()
    local plan = planned(
        table.concat(
            {
                "local function run(ids: {integer}, at: integer): boolean",
                "    local seen = {}",
                "    local order = {}",
                "    for _, id in ipairs(ids) do",
                "        seen[id] = true",
                "        order[#order + 1] = id",
                "    end",
                "    return seen[at] == true and order[at] == at",
                "end",
                "return run",
                "",
            },
            "\n"
        )
    )
    contains(plan.text, "seen[id] = true", "a map's key is written as it was")
    contains(plan.text, "return seen[at] == true and order[at - 1] == at", "and read so, while a list's moves")
    testAssert.eq(rules(plan.flagged), "", "nothing is left to a person")
end

function M.aRunGoesOnFromThePlansAnEarlierOneKept()
    local dir = tempProject({
        ["nupp.lua"] = "return {\n    include = {\"src\"},\n}\n",
        ["src/main.nupp"] = "local t: {integer} = {1, 2}\nlocal function at(s: string, k: integer): string\n"
        .. "    return s:sub(0)\nend\nreturn t[1], at\n",
        ["src/broken.nupp"] = "local = 1\n",
    })
    local first = assert(migrate.planPackage(dir))
    testAssert.eq(#first.files, 1, "the module that parses is planned")
    testAssert.eq(rules(first.flagged), "failed@1 position@3", "and the one that does not is flagged, not the end of the run")
    local again = assert(migrate.planPackage(dir))
    testAssert.eq(again.files[1].text, first.files[1].text, "the kept plan is the same text")
    testAssert.eq(rules(again.files[1].rewrites), rules(first.files[1].rewrites), "the same rewrites")
    testAssert.eq(rules(again.flagged), rules(first.flagged), "and the same flags")
    testAssert.eq(again.flagged[#again.flagged].diagnostic.message, first.flagged[#first.flagged].diagnostic.message, "word for word")
    assert(fs.writeFile(dir .. "/src/main.nupp", "return 1\n"))
    local changed = assert(migrate.planPackage(dir))
    testAssert.eq(changed.files[1].text, "return 1\n", "a module that changed since is planned again")
    remove(dir)
end

-- A package whose `tests/groups.lua` is `groups`, planned and written.
local function groupsMigrated(groups, manifest)
    local dir = tempProject({
        ["nupp.lua"] = manifest or "return {\n    include = {\"src\"},\n}\n",
        ["src/main.nupp"] = "return 1\n",
        ["tests/groups.lua"] = groups,
    })
    local plan, why = migrate.planPackage(dir)
    testAssert.eq(why, nil, "the package plans")
    testAssert.eq(migrate.write(plan), nil, "it is written")
    local moved, kept = fs.readFile(dir .. "/tests/groups.nupp"), fs.readFile(dir .. "/tests/groups.lua")
    remove(dir)

    return plan, moved, kept
end

function M.testGroupsThatCheckAsNuppAreRenamed()
    local groups = "-- What runs together.\nlocal groups = {fast = {\"onetest\", \"two*test\"}}\nreturn groups\n"
    local plan, moved, kept = groupsMigrated(groups)
    testAssert.eq(moved, groups, "the text is the same under the new name")
    testAssert.eq(kept, nil, "and the old name is gone")
    testAssert.eq(rules(plan.flagged), "", "nothing is flagged")
    local _, late = groupsMigrated(groups, "return {\n    edition = 2,\n    include = {\"src\"},\n}\n")
    testAssert.eq(late, groups, "in a package that is edition 2 already too")
end

function M.testGroupsThatAreNotNuppStayAndAreFlagged()
    local groups = "local groups = {}\ngroups.fast = names()\nreturn groups\n"
    local plan, moved, kept = groupsMigrated(groups)
    testAssert.eq(moved, nil, "the file is not renamed")
    testAssert.eq(kept, groups, "and is left as it was")
    testAssert.eq(plan.flagged[1].rule, "groups", "what is in the way is flagged")
    testAssert.eq(plan.flagged[1].line, 2, "where the unknown name is")
    contains(plan.flagged[1].diagnostic.span.file, "groups.lua", "in the file that is there")
    local notes = ""
    for _, flag in ipairs(plan.flagged) do
        notes = notes .. table.concat(flag.diagnostic.notes, "\n") .. "\n"
    end
    contains(notes, "reported as NUPP2105", "with the check's code")
    local broken = groupsMigrated("return {fast = {\"onetest\"\n")
    testAssert.eq(#flaggedOnly(broken, "groups") > 0, true, "and so is a file that does not parse")
    local counted = "local names: {string} = {\"onetest\"}\nreturn {fast = {names[1]}}\n"
    local plan2, other = groupsMigrated(counted)
    testAssert.eq(other, nil, "groups edition 2 would read differently stay")
    testAssert.eq(rules(plan2.flagged), "groups@1", "at the first line that changes")
end

function M.theManifestTakesTheEditionKeyWhereverItCan()
    testAssert.eq(
        migrate.manifestWithEdition("return { edition = 1 }\n"),
        "return { edition = 2 }\n",
        "a key is replaced"
    )
    testAssert.eq(
        migrate.manifestWithEdition("return {\n  include = {},\n}\n"),
        "return {\n  edition = 2,\n  include = {},\n}\n",
        "at the table's indentation"
    )
    testAssert.eq(migrate.manifestWithEdition("return {}\n"), "return { edition = 2,}\n", "an empty table")
    testAssert.eq(migrate.manifestWithEdition("return config\n"), nil, "no table, no edit")
end

function M.anIntegerDivisionKeepsItsFraction()
    local plan = planned(
        table.concat(
            {
                "local function mean(sum: integer, count: integer): number",
                "    return sum / count",
                "end",
                "local function part(a: integer, b: integer, c: integer): number",
                "    return a * 2 / b / c",
                "end",
                "return mean, part",
                "",
            },
            "\n"
        )
    )
    contains(plan.text, "return f64(sum) / f64(count)", "both operands are converted")
    contains(plan.text, "return f64(a * 2) / f64(b) / f64(c)", "and the quotient's divisor")
    testAssert.eq(#flaggedOnly(plan, "slash"), 0, "nothing is left to a person")
    testAssert.eq(rules(plan.rewrites):find("slash@2", 1, true) ~= nil, true, "the rule is named")
end

function M.mixedNumberTypesAreConverted()
    local plan = planned(
        table.concat(
            {
                "local function scale(count: integer, by: float): float",
                "    return count * by",
                "end",
                "local function nested(count: integer, by: float, over: integer): float",
                "    return count * by / over",
                "end",
                "return scale, nested",
                "",
            },
            "\n"
        )
    )
    contains(plan.text, "return f64(count) * by\n", "the integer is converted")
    contains(plan.text, "return f64(count) * by / f64(over)", "and each operand once")
    testAssert.eq(#flaggedOnly(plan, "width"), 0, "nothing is left to a person")
end

function M.theTableTypesBecomeArraysAndMaps()
    local plan = planned(
        table.concat(
            {
                "local record Shelf",
                "    names: {string}",
                "    byName: {[string]: {integer}}",
                "end",
                "local function fill(shelf: Shelf, names: {string}): {string}",
                "    for _, name in ipairs(names) do",
                "        table.insert(shelf.names, name)",
                "        shelf.byName[name] = {1, 2}",
                "    end",
                "    shelf.byName[\"none\"] = nil",
                "    table.sort(names)",
                "    print(table.concat(names, \",\"))",
                "    for key, _ in pairs(shelf.byName) do",
                "        shelf.names[#shelf.names + 1] = key",
                "    end",
                "    return names",
                "end",
                "return fill",
                "",
            },
            "\n"
        )
    )
    contains(plan.text, "    names: Array<string>\n    byName: Map<string, Array<i64>>", "the types of fields")
    contains(plan.text, "fill(shelf: Shelf, names: Array<string>): Array<string>", "and of a signature")
    contains(plan.text, "for _, name in names do", "a loop over an array")
    contains(plan.text, "shelf.names:push(name)", "table.insert at the end")
    contains(plan.text, "shelf.byName[name] = {1, 2}", "a literal is written as it was")
    contains(plan.text, "shelf.byName:remove(\"none\")", "a key taken out of a map")
    contains(plan.text, "    names:sort()", "table.sort")
    contains(plan.text, "table.concat(names:toList(), \",\")", "a list for a function that reads one")
    contains(plan.text, "for key, _ in shelf.byName do", "a loop over a map")
    contains(plan.text, "shelf.names:push(key)", "and an append")
    testAssert.eq(rules(plan.flagged), "", "nothing is left to a person")
end

function M.aTableUsedAsAListAndAMapIsFlagged()
    local plan = planned("local both = {}\nboth[#both + 1] = \"a\"\nboth[\"b\"] = \"c\"\nreturn both\n")
    contains(plan.text, "local both = {}", "it is left as it was")
    testAssert.eq(rules(plan.flagged), "table@1", "and flagged where it is made")
    local mixed = planned("local both = {\"a\", b = \"c\"}\nreturn both\n")
    testAssert.eq(rules(mixed.flagged), "table@1", "a literal of both kinds too")
end

function M.aListThatHoldsNilIsFlagged()
    local plan = planned("local names: {string?} = {\"a\", nil, \"b\"}\nreturn #names\n")
    testAssert.eq(#flaggedOnly(plan, "list"), 2, "its type and its literal")
    plan = planned("local names: {string} = {\"a\", \"b\"}\nnames[1] = nil\nreturn names\n")
    testAssert.eq(rules(plan.flagged), "method@2", "a store of nil anywhere but at the end")
    plan = planned("local names: {string} = {\"a\", \"b\"}\nnames[#names] = nil\nreturn names\n")
    contains(plan.text, "names:pop()", "at the end it takes the last one out")
    testAssert.eq(rules(plan.flagged), "", "and nothing is flagged")
end

return M
