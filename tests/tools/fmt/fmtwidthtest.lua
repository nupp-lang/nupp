local testAssert = require("assert")
-- Width-aware formatting, docblocks, and the safety invariant.
local fmt = require("nupp.tools.fmt")
local formatter = fmt.new()
local lexer = require("nupp.compiler.syntax.lexer")
local displayWidth = require("nupp.tools.fmt.displaywidth")

local regex = require("regex")
local LINEPATTERN = regex.compile([[[^\n]+]])
local BODYPATTERN = regex.compile([=[(?s)^---[[:space:]]*(.*)$]=])
local THESECONDPATTERN = regex.compile([[\n*?-*? - the second option\n]])

local function fmt1(src)
    local text, errors = formatter:format(src, "test")
    assert(#errors == 0, "unexpected format errors: " .. (errors[1] and errors[1].msg or ""))
    return text
end

local function lines(...)
    return table.concat({...}, "\n") .. "\n"
end

-- Every case must be idempotent, parse-stable, and within the width where
-- the formatter can manage it.
local function check(src, want, label)
    local got = fmt1(src)
    testAssert.eq(got, want, label)
    testAssert.eq(fmt1(got), got, (label or "case") .. " (idempotency)")

    local function kinds(text)
        local out = {}
        for _, tok in ipairs(lexer.lex(text)) do
            out[#out + 1] = tok.kind .. tok.text
        end

        return table.concat(out, " ")
    end

    testAssert.eq(kinds(got), kinds(src), (label or "case") .. " (token stability)")
end

local M = {}

function M.internalInnerAnnotationStaysTightAndAtFileScope()
    local got = fmt1("@!internal\nlocal x=1\n")
    testAssert.eq(got, "@!internal\nlocal x = 1\n", "internal inner annotation")
end

function M.indentIsFourSpaces()
    check("if x then\nf()\nend\n", lines("if x then", "    f()", "end"))
    check(
        "while a do\nif b then\nc()\nend\nend\n",
        lines("while a do", "    if b then", "        c()", "    end", "end")
    )
end

function M.shortLinesAreLeftAlone()
    local src = lines("local x = 1 + 2", "print(x, 3)")
    check(src, src)
end

function M.softBreaksJoinWhenTheyFit()
    check(
        lines("return {diags = result.errors, moduleType = nil, syntax = true,", "    result = result}"),
        "return {diags = result.errors, moduleType = nil, syntax = true, result = result}\n"
    )
end

function M.fileNofmtTagLeavesSourceUntouched()
    local src = "@!nofmt\nlocal x=1\n"
    testAssert.eq(fmt1(src), src)
end

function M.callArgumentsBreakOnePerLine()
    check(
        "local v = compute(alphaArgument, betaArgument, gammaArgument, "
        .. "deltaArgument, epsilonArgument, zetaArgument, etaLongerArgument)\n",
        lines(
            "local v = compute(",
            "    alphaArgument,",
            "    betaArgument,",
            "    gammaArgument,",
            "    deltaArgument,",
            "    epsilonArgument,",
            "    zetaArgument,",
            "    etaLongerArgument",
            ")"
        )
    )
end

function M.parameterListsBreak()
    check(
        "local function f(firstParameter: number, secondParameter: string, "
        .. "thirdParameter: boolean, fourthParameter: {number}): number\nreturn 1\nend\n",
        lines(
            "local function f(",
            "    firstParameter: number,",
            "    secondParameter: string,",
            "    thirdParameter: boolean,",
            "    fourthParameter: {number}",
            "): number",
            "    return 1",
            "end"
        )
    )
end

-- `fmt.new` resolves options once into a reusable formatter; its `width` overrides the
-- default 120 columns.
function M.customWidthBreaksALineThatFitsTheDefault()
    local src = "local function f(firstParameter: number, secondParameter: string): number\n"
        .. "    return 1\n"
        .. "end\n"
    -- fits the default 120-column width untouched
    check(src, src)

    local narrow = fmt.new({width = 40})
    local got, errors = narrow:format(src, "test")
    assert(#errors == 0, "unexpected format errors: " .. (errors[1] and errors[1].msg or ""))
    testAssert.eq(
        got,
        lines(
            "local function f(",
            "    firstParameter: number,",
            "    secondParameter: string",
            "): number",
            "    return 1",
            "end"
        ),
        "width 40 breaks what width 120 would not"
    )
end

-- The same instance answers for every call, each with the width it was built with.
function M.reusableInstanceAppliesTheSameWidthToEveryCall()
    local narrow = fmt.new({width = 40})
    local a = narrow:format(
        "local function f(firstParameter: number, secondParameter: string): number\n" .. "return 1\nend\n",
        "a"
    )
    local b = narrow:format(
        "local function g(firstParameter: number, secondParameter: string): number\n" .. "return 2\nend\n",
        "b"
    )
    assert(a:has("\n    firstParameter"), "first call broke at width 40: " .. a)
    assert(b:has("\n    firstParameter"), "second call broke at width 40 too, from the same instance: " .. b)
end

function M.tableConstructorsBreak()
    check(
        "local t = { alphaValue = 1, betaValue = 2, gammaValue = 3, "
        .. "deltaValue = 4, epsilonValue = 5, zetaValue = 6, etaValue = 77 }\n",
        lines(
            "local t = {",
            "    alphaValue = 1,",
            "    betaValue = 2,",
            "    gammaValue = 3,",
            "    deltaValue = 4,",
            "    epsilonValue = 5,",
            "    zetaValue = 6,",
            "    etaValue = 77",
            "}"
        )
    )
end

function M.shapeFieldsAlwaysBreak()
    check(
        "type Pair = {first: string, second: number}\n",
        lines("type Pair = {", "    first: string,", "    second: number", "}")
    )
end

function M.parenthesizedTablesKeepTheirCloserTogether()
    check(
        "local t = ({ alphaValue = 1, betaValue = 2, gammaValue = 3, "
        .. "deltaValue = 4, epsilonValue = 5, zetaValue = 6, etaValue = 77 })\n",
        lines(
            "local t = ({",
            "    alphaValue = 1,",
            "    betaValue = 2,",
            "    gammaValue = 3,",
            "    deltaValue = 4,",
            "    epsilonValue = 5,",
            "    zetaValue = 6,",
            "    etaValue = 77",
            "})"
        )
    )
end

function M.multilineShapesCloseAndDropTrailingComma()
    local src = lines(
        "type Options = {anExceptionallyLongOptionNameOne: string,",
        "anotherExceptionallyLongOptionNameTwo: string,",
        "finalOption: boolean?,}"
    )
    local want = lines(
        "type Options = {",
        "    anExceptionallyLongOptionNameOne: string,",
        "    anotherExceptionallyLongOptionNameTwo: string,",
        "    finalOption: boolean?",
        "}"
    )
    local got = fmt1(src)
    testAssert.eq(got, want)
    testAssert.eq(fmt1(got), got, "multiline shape idempotency")
end

function M.nestedGroupsBreakOutermostFirst()
    local got = fmt1(
        "local v = outerCall(innerCall(oneArgument, twoArgument, "
        .. "threeArgument), anotherOuterArgument, aThirdOuterEvenLongerArgument)\n"
    )
    testAssert.eq(
        got,
        lines(
            "local v = outerCall(",
            "    innerCall(oneArgument, twoArgument, threeArgument),",
            "    anotherOuterArgument,",
            "    aThirdOuterEvenLongerArgument",
            ")"
        )
    )
    testAssert.eq(fmt1(got), got, "nested idempotency")
end

function M.operatorFallbackWhenNoGroup()
    check(
        "local s = someVeryLongVariableName .. anotherQuiteLongVariableName "
        .. ".. aThirdRatherLongVariableName .. aFourthLongVariableName .. tail\n",
        lines(
            "local s = someVeryLongVariableName",
            "    .. anotherQuiteLongVariableName",
            "    .. aThirdRatherLongVariableName",
            "    .. aFourthLongVariableName",
            "    .. tail"
        )
    )
end

-- A chain of method calls breaks between its steps, not inside the first call's
-- arguments: the receiver keeps the call that heads the chain and every later
-- step lines up under it.
function M.methodChainsBreakBetweenTheirSteps()
    check(
        "local production = endpoint:withuserinfo(nil):withhost(\"api.example.com\")"
        .. ":withport(nil):withquery(nil):withfragment(nil):withscheme(\"https\")\n",
        lines(
            "local production = endpoint:withuserinfo(nil)",
            "    :withhost(\"api.example.com\")",
            "    :withport(nil)",
            "    :withquery(nil)",
            "    :withfragment(nil)",
            "    :withscheme(\"https\")"
        )
    )
end

-- A call heading the chain is a step like any other, and indexing between two
-- steps does not end the chain.
function M.methodChainsHeadedByACallBreakTheSameWay()
    check(
        "local names = registry.lookup(\"identifier\"):resolve(context).entries"
        .. ":filter(predicate):map(transform):collect(sink, extraArgument)\n",
        lines(
            "local names = registry.lookup(\"identifier\")",
            "    :resolve(context).entries",
            "    :filter(predicate)",
            "    :map(transform)",
            "    :collect(sink, extraArgument)"
        )
    )
end

-- Inside a broken group a step must not land at the group's own indent, where it
-- would read as another element rather than the rest of one.
function M.methodChainStepsInsideAGroupTakeAContinuationIndent()
    check(
        "local wrapped = wrap(endpoint:withuserinfo(nil):withhost(\"api.example.com\")"
        .. ":withport(nil):withquery(nil):withfragment(nil):withscheme(\"https\")"
        .. ":withpath(\"/v1\"), fallbackValue)\n",
        lines(
            "local wrapped = wrap(",
            "    endpoint:withuserinfo(nil)",
            "        :withhost(\"api.example.com\")",
            "        :withport(nil)",
            "        :withquery(nil)",
            "        :withfragment(nil)",
            "        :withscheme(\"https\")",
            "        :withpath(\"/v1\"),",
            "    fallbackValue",
            ")"
        )
    )
end

-- An operator joining two operands is looser than the chain inside either of
-- them, so it is where the line parts first.
function M.operatorsOutrankTheChainTheyJoin()
    check(
        "local resolved = endpoint:withuserinfo(nil):withhost(\"api.example.com\")"
        .. " or fallback:withport(nil):withquery(nil):withfragment(nil)\n",
        lines(
            "local resolved = endpoint:withuserinfo(nil):withhost(\"api.example.com\")",
            "    or fallback:withport(nil):withquery(nil):withfragment(nil)"
        )
    )
end

-- One method call is not a chain: its arguments are what breaks.
function M.aLoneMethodCallStillBreaksItsArguments()
    check(
        "local computed = self:computeSomething(firstArgumentValue, secondArgumentValue,"
        .. " thirdArgumentValue, fourthArgumentValue, fifthArgumentValue)\n",
        lines(
            "local computed = self:computeSomething(",
            "    firstArgumentValue,",
            "    secondArgumentValue,",
            "    thirdArgumentValue,",
            "    fourthArgumentValue,",
            "    fifthArgumentValue",
            ")"
        )
    )
end

function M.carriedIfConditionsStartWithAnd()
    check(
        lines(
            "if calleeTok and calleeTok.text == \"ipairs\" and global",
            "    and calleeTok.definition == global.definition and operand",
            "    and global.definition and global.definition.stable",
            "    and operand.kind == \"name\" and operandType",
            "    and operandType.tag == \"array\" then",
            "    stat.builtinIpairs = {operand = operand, type = operandType}",
            "end"
        ),
        lines(
            "if calleeTok",
            "    and calleeTok.text == \"ipairs\"",
            "    and global",
            "    and calleeTok.definition == global.definition",
            "    and operand",
            "    and global.definition",
            "    and global.definition.stable",
            "    and operand.kind == \"name\"",
            "    and operandType",
            "    and operandType.tag == \"array\"",
            "then",
            "    stat.builtinIpairs = {operand = operand, type = operandType}",
            "end"
        )
    )
end

function M.finalReturnsInLongFunctionsAreSeparated()
    check(
        lines(
            "local function total()",
            "local first = 1",
            "local second = 2",
            "local third = 3",
            "local fourth = 4",
            "return first + second + third + fourth",
            "end"
        ),
        lines(
            "local function total()",
            "    local first = 1",
            "    local second = 2",
            "    local third = 3",
            "    local fourth = 4",
            "",
            "    return first + second + third + fourth",
            "end"
        )
    )

    check(
        lines(
            "local function total()",
            "local first = 1",
            "local second = 2",
            "local third = 3",
            "return first + second + third",
            "end"
        ),
        lines(
            "local function total()",
            "    local first = 1",
            "    local second = 2",
            "    local third = 3",
            "    return first + second + third",
            "end"
        )
    )
end

function M.functionDeclarationsHaveBlankAfterTheirEnd()
    check(
        lines("local function first()", "end", "local function second()", "end"),
        lines("local function first()", "end", "", "local function second()", "end")
    )

    check(
        lines("local function outer()", "local function inner()", "end", "end"),
        lines("local function outer()", "    local function inner()", "    end", "end")
    )
end

function M.unbreakableLineIsLeftLong()
    -- a single enormous string literal has nothing to break on
    local src = "local s = '" .. ("x"):rep(140) .. "'\n"
    check(src, src)
end

function M.docblockRewrapsAtEightyEight()
    local got = fmt1(
        "--- This description is deliberately long so that the "
        .. "formatter has to rewrap it at the documentation width rather than "
        .. "the code width at all.\nlocal x = 1\n"
    )
    for linematch in LINEPATTERN:each(got) do
        local line = linematch.text
        if line:sub(1, 3) == "---" then
            assert(#line <= 88, "doc line over 88 columns: " .. line)
        end
    end
    assert(got:has("--- This description"), "prefix preserved")
    testAssert.eq(fmt1(got), got, "doc idempotency")
end

function M.docblockRefillsTheParagraphRatherThanTheLine()
    -- The second line is one word too long. Breaking it alone left that word on a
    -- line by itself with the author's short third line still sitting under it.
    local src = lines(
        "--- The target's own name, filled in by `nupp.tools.build.tasks` when it",
        "--- merges the build's keys with the target's own keys and then hands it back.",
        "--- A docs target takes `targetName` instead.",
        "local x = 1"
    )
    local got = fmt1(src)
    for linematch2 in LINEPATTERN:each(got) do
        local line = linematch2.text
        if line:sub(1, 3) == "---" then
            assert(#line <= 88, "doc line over 88 columns: " .. line)
            local body = BODYPATTERN:find(line)?.:get(1)
            assert(body == "" or body:has(" "), "a word was stranded alone:\n" .. got)
        end
    end
    assert(got:has("takes `targetName` instead."), "the paragraph is intact")
    testAssert.eq(fmt1(got), got, "refill idempotency")
end

function M.docblockKeepsAuthorsBreaksWhenTheParagraphFits()
    local src = lines(
        "--- A short opening line.",
        "--- A second line the author chose to break here.",
        "--- And a third.",
        "local x = 1"
    )
    check(src, src, "a paragraph within the width is left as written")
end

function M.docblockDoesNotJoinAListIntoAParagraph()
    -- One item runs past the width. Refilling the run would fold every bullet into
    -- one line and turn a list into a sentence, so a run holding any of them wraps
    -- a line at a time the way it always did.
    local src = lines(
        "--- - the first option, whose description is deliberately long enough that it "
        .. "has to wrap somewhere or other",
        "--- - the second option",
        "local x = 1"
    )
    local got = fmt1(src)
    assert(THESECONDPATTERN:test(got), "the second bullet stays a bullet:\n" .. got)
    assert(got:has("--- - the first option"), "the first bullet keeps its marker")
    for linematch3 in LINEPATTERN:each(got) do
        local line = linematch3.text
        if line:sub(1, 3) == "---" then
            assert(#line <= 88, "doc line over 88 columns: " .. line)
        end
    end
    testAssert.eq(fmt1(got), got, "list idempotency")
end

function M.docblockAnnotationsHangUnderTheirTag()
    local got = fmt1(
        "--- Summary line.\n"
        .. "--- @param samples the samples to average, which carries a long "
        .. "description that has to wrap under its own tag\n"
        .. "--- @return the weighted mean\n"
        .. "local function f(samples) return samples end\n"
    )
    assert(got:has("--- @param samples the samples"), "annotation kept on its own line:\n" .. got)
    assert(got:has("\n---     "), "continuation hangs under the tag:\n" .. got)
    assert(got:has("--- @return the weighted mean"), "second annotation intact")
    testAssert.eq(fmt1(got), got, "annotation idempotency")
end

function M.docblockBlankLineSeparation()
    local got = fmt1(
        lines("local before = 1", "--- Documented.", "local function f()", "    return 1", "end", "local after = 2")
    )
    testAssert.eq(
        got,
        lines(
            "local before = 1",
            "",
            "--- Documented.",
            "local function f()",
            "    return 1",
            "end",
            "",
            "local after = 2"
        )
    )
    testAssert.eq(fmt1(got), got, "separation idempotency")
end

function M.docblockCodeBlocksStayVerbatim()
    local src = lines("--- Example:", "---", "---     local x = compute(1)", "---", "--- Done.", "local x = 1")
    local got = fmt1(src)
    assert(got:has("---     local x = compute(1)"), "indented code preserved:\n" .. got)
    testAssert.eq(fmt1(got), got, "verbatim idempotency")
end

function M.tildeDocFencesKeepTagShapedExamplesVerbatim()
    local example = "@param this line is example source and stays exactly as authored"
    local src = lines("--- Example:", "--- ~~~~nupp", "--- " .. example, "--- ~~~", "--- ~~~~", "local x = 1")
    local got = fmt1(src)
    assert(got:has("--- " .. example), got)
    testAssert.eq(fmt1(got), got, "tilde fence idempotency")
end

function M.plainCommentLinesArePreserved()
    local src = "-- This ordinary comment is deliberately split by its author.\n"
        .. "-- Its second source line must remain a separate line.\nlocal x = 1\n"
    check(src, src)
end

function M.commentsBreakOnlyWhenSafeAndNeeded()
    local prose = "-- " .. ("ordinary prose words "):rep(5) .. "ordinary prose words\nlocal x = 1\n"
    local got = fmt1(prose)
    assert(got ~= prose, "an over-width prose line should break")
    for linematch4 in LINEPATTERN:each(got) do
        local line = linematch4.text
        if line:sub(1, 2) == "--" then
            assert(#line <= 88, "safe prose line over 88 columns: " .. line)
        end
    end
    testAssert.eq(fmt1(got), got, "safe comment break idempotency")

    local spaced = "-- " .. ("two  spaces "):rep(8) .. "two  spaces\nlocal x = 1\n"
    check(spaced, spaced, "intentional comment spacing")
    local word = "-- " .. ("x"):rep(100) .. "\nlocal x = 1\n"
    check(word, word, "unbreakable comment word")
end

function M.plainCommentCodeStaysVerbatim()
    local src = lines("-- Example:", "--", "--     local x = compute(1)", "--", "-- Done.", "local x = 1")
    check(src, src)
end

function M.unicodeUsesDisplayColumns()
    -- Precomposed and combining characters each occupy one display column,
    -- irrespective of their UTF-8 byte count.
    local precomposed = "local result = wrap('" .. ("é"):rep(52) .. "')\n"
    check(precomposed, precomposed, "precomposed width")
    local combining = "local result = wrap('" .. ("é"):rep(52) .. "')\n"
    check(combining, combining, "combining width")

    local words = (("é "):rep(40)):cutsuffix(" ")
    check("--- " .. words .. "\nlocal x = 1\n", lines("--- " .. words, "local x = 1"), "docblock display width")

    -- East Asian wide characters occupy two columns, so merely counting code
    -- points would incorrectly leave this call on one line.
    local wide = "local result = wrap('" .. ("界"):rep(50) .. "', fallback)\n"
    check(
        wide,
        lines("local result = wrap(", "    '" .. ("界"):rep(50) .. "',", "    fallback", ")"),
        "wide character width"
    )
end

function M.joinedEmojiOccupyOneGlyphAndClipTogether()
    local family = "👨‍👩‍👧‍👦"
    testAssert.eq(displayWidth.displayWidth(family), 2, "joined emoji width")
    testAssert.eq(displayWidth.clip(family .. "!", 2), family, "joined emoji clipping")
    testAssert.eq(displayWidth.clip(family, 1), "", "a joined emoji is not split")
    testAssert.eq(displayWidth.clip("👨‍A", 2), "👨", "clipping drops an unmatched joiner")
end

function M.joinersDoNotCollapseOrdinaryCharacters()
    local joined = "A‍B"
    testAssert.eq(displayWidth.displayWidth(joined), 2, "ordinary joined width")
    testAssert.eq(displayWidth.clip(joined, 1), "A", "ordinary clipping drops an unmatched joiner")
    testAssert.eq(displayWidth.clip(joined, 2), joined, "ordinary characters remain separately counted")
end

function M.longTernariesBreakBeforeQuestionAndColon()
    check(
        "local result = conditionWithAnExceptionallyLongAndDescriptiveName "
        .. "? valueReturnedWhenThatLongConditionIsTrue "
        .. ": valueReturnedWhenThatLongConditionIsFalse\n",
        lines(
            "local result = conditionWithAnExceptionallyLongAndDescriptiveName",
            "    ? valueReturnedWhenThatLongConditionIsTrue",
            "    : valueReturnedWhenThatLongConditionIsFalse"
        )
    )
end

function M.trailingCommentsStayOnTheirLine()
    check("local x = 1 -- why\nlocal y = 2\n", lines("local x = 1 -- why", "local y = 2"))
end

function M.blockCommentsAndHashbang()
    local src = lines("#!/usr/bin/env nupp", "local x = 1")
    check(src, src)
end

function M.safetyBailOnSyntaxErrors()
    local src = "if broken(\n"
    local text, errors = formatter:format(src, "test")
    testAssert.eq(text, src, "unparseable input is returned untouched")
    assert(#errors > 0, "errors reported")
end

return M
