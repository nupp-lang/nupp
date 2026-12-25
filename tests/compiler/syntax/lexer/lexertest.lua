local testAssert = require("assert")
local lexer = require("nupp.compiler.syntax.lexer")

local function kindsOf(src, filename)
    local tokens = select(1, lexer.lex(src, filename))
    local out = {}
    for _, t in ipairs(tokens) do
        if t.kind ~= "eof" then
            out[#out + 1] = t.kind
        end
    end

    return table.concat(out, " ")
end

local function assertRoundtrip(src)
    local tokens = select(1, lexer.lex(src))
    testAssert.eq(lexer.textOf(tokens), src, "round-trip failed for " .. ("%q"):format(src))
end

local CORPUS = {
    "",
    "   \n\t \n",
    "local x = 1 + 2  -- comment\n",
    "--[[ long\ncomment ]] return 1\n",
    "--[==[ nested ]] ]==]--tail",
    "#!/usr/bin/env luajit\nprint(\"hi\")\n",
    "\239\187\191local bom = true",
    'local s = "a\\"b\\\\" .. "c"',
    "local long = [[raw\nlines]] .. [=[with ]] inside]=]",
    "if a ~= b and c ~= d then return not e end",
    "local f = |a, b| -> a + b",
    "local g = |x| -> x * 2",
    "local s = `sum: ${1 + 2} done`",
    "local t = `nested ${ {a = 1}.a } braces`",
    "local u = `deep ${`inner ${x}`} nesting`",
    "local plain = `no interpolation`",
    "local multi = `line one\nline ${x}\nthree`",
    "local bad = `unterminated ${expr",
    "local v = cond ? left : right",
    "local n = t?.field?.other",
    "goto done ::done::",
    "local h = 0xFFULL + 10LL + 3i + 0x1p4 + 12.5e-3 + .5",
    "y = a & b | c ~ d << 2 >> 3 ~>> 4",
    "q = a // b / c",
    "f(...)",
    "local bad = 'unterminated",
    "--[[ never closed",
    "weird @ $ chars",
}

local M = {}

function M.triviaArenaProvidersShareOneContract()
    local providers = {require("nupp.compiler.syntax.triviaarena.table")}
    -- The ffi arena exists only where LuaJIT's FFI does.
    if pcall(require, "ffi") then
        providers[#providers + 1] = require("nupp.compiler.syntax.triviaarena.ffi")
    end
    for _, provider in ipairs(providers) do
        local arena = provider.new("  -- note\nvalue")
        testAssert.eq(arena.count, 0, "a new arena is empty")
        testAssert.eq(arena:append(1, 1, 2, 1, 1), 1, "the first record index")
        for index = 2, 80 do
            testAssert.eq(
                arena:append(index % 4 + 1, index, index + 1, index + 2, index + 3),
                index,
                "append grows the arena"
            )
        end
        local kind, offset, length, line, col = arena:record(65)
        testAssert.eq(kind, 2, "record kind")
        testAssert.eq(offset, 65, "record offset")
        testAssert.eq(length, 66, "record length")
        testAssert.eq(line, 67, "record line")
        testAssert.eq(col, 68, "record column")
        testAssert.eq(arena.source, "  -- note\nvalue", "the source is retained")
        -- An out-of-range index is refused, not answered from memory the record
        -- never reached: past `count` the ffi block holds zeroes that pass for a
        -- record, and before it lies foreign memory.
        for _, index in ipairs({0, -1, 81}) do
            local ok, err = pcall(function()
                return arena:record(index)
            end)
            testAssert.eq(ok, false, "record " .. index .. " must be refused")
            testAssert.eq(
                tostring(err):match("outside 1%.%.80") ~= nil,
                true,
                "record " .. index .. " names the range: " .. tostring(err)
            )
        end
    end
end

function M.packedFieldsAndPlainCopies()
    local source = '  local name = "café"\n-- trailing\n'
    local tokens, errors = lexer.lex(source)
    testAssert.eq(#errors, 0)
    local word = tokens[1]
    testAssert.eq(rawget(word, "offset"), nil)
    testAssert.eq(word.kind, "local")
    testAssert.eq(word.text, "local")
    testAssert.eq(word.offset, 3)
    testAssert.eq(word.line, 1)
    testAssert.eq(word.col, 3)

    local eof = tokens[#tokens]
    testAssert.eq(eof.line, 3)
    testAssert.eq(eof.col, 1)
    testAssert.eq(eof.text, "")
    testAssert.eq(lexer.textOf(tokens), source)

    word.definition = {name = "example"}
    local copy = lexer.copyToken(word)
    testAssert.eq(rawget(copy, "offset"), 3)
    testAssert.eq(copy.trivia, word.trivia)
    testAssert.eq(copy.definition, word.definition)
    copy.text = "return"
    testAssert.eq(word.text, "local")
end

function M.roundtripCorpus()
    for _, src in ipairs(CORPUS) do
        assertRoundtrip(src)
    end
end

function M.basicKinds()
    testAssert.eq(kindsOf("local x = 1 + 2"), "local name = number + number")
    testAssert.eq(kindsOf('return "s" .. [[l]]'), "return string .. string")
    testAssert.eq(kindsOf("const x = 1"), "name name = number", "const must remain a soft keyword")
    testAssert.eq(
        kindsOf("local sealed interface Token end", "plain.lua"),
        "local name name name end",
        "sealed is a soft keyword in Lua"
    )
    testAssert.eq(
        kindsOf("local sealed interface Token end"),
        "local sealed interface name end",
        "and reserved in a .nupp file"
    )
end

function M.luajit3Operators()
    testAssert.eq(kindsOf("a ~>> 2"), "name ~>> number")
    testAssert.eq(kindsOf("a >> b << c"), "name >> name << name")
    testAssert.eq(kindsOf("t?.x"), "name ?. name")
    testAssert.eq(kindsOf("a ? b : c"), "name ? name : name")
    testAssert.eq(kindsOf("a // b"), "name // name")
    testAssert.eq(kindsOf("::top::"), ":: name ::")
    testAssert.eq(kindsOf("|a| -> a"), "| name | -> name")
end

function M.customaryOperators()
    -- A customary form lexes as its classic operator, so nothing
    -- downstream has to know both forms.
    testAssert.eq(kindsOf("!a"), "not name")
    testAssert.eq(kindsOf("a && b"), "name and name")
    testAssert.eq(kindsOf("a || b"), "name or name")
    testAssert.eq(kindsOf("a != b"), "name ~= name")
    -- The bytes that were written survive for the round trip and the formatter.
    local tokens = lexer.lex("a && b")
    testAssert.eq(tokens[2].text, "&&")
    testAssert.eq(lexer.textOf(tokens), "a && b")
    -- Longest match keeps the one-character forms apart from the two-character ones.
    testAssert.eq(kindsOf("a & b"), "name & name")
    testAssert.eq(kindsOf("a | b"), "name | name")
end

function M.byteBoundariesPreserveTriviaAndPositions()
    local bom = "\239\187\191"
    local tokens = lexer.lex(bom .. "local value")
    testAssert.eq(lexer.triviaKind(tokens[1], 1), "bom")
    testAssert.eq(lexer.triviaText(tokens[1], 1), bom)
    testAssert.eq(tokens[1].offset, 4)
    testAssert.eq(tokens[1].line, 1)
    testAssert.eq(tokens[1].col, 4)

    tokens = lexer.lex("#!/usr/bin/env nupp\r\nlocal value")
    testAssert.eq(lexer.triviaKind(tokens[1], 1), "hashbang")
    testAssert.eq(lexer.triviaText(tokens[1], 1), "#!/usr/bin/env nupp\r\n")
    testAssert.eq(tokens[1].offset, 22)
    testAssert.eq(tokens[1].line, 2)
    testAssert.eq(tokens[1].col, 1)
    assertRoundtrip(bom .. "local value")
    assertRoundtrip("#!/usr/bin/env nupp\r\nlocal value")
end

function M.everySourceByteMakesProgress()
    for value = 0, 255 do
        local source = string.char(value)
        local tokens = lexer.lex(source)
        assert(#tokens >= 1 and #tokens <= 2, "one byte produces at most one token and eof")
        testAssert.eq(tokens[#tokens].kind, "eof", "byte " .. value .. " reaches eof")
        testAssert.eq(lexer.textOf(tokens), source, "byte " .. value .. " round trips")
    end

    local source = "\192\175name"
    local tokens, errors = lexer.lex(source)
    testAssert.eq(#errors, 2, "each malformed UTF-8 lead byte is one lexical error")
    testAssert.eq(errors[1].offset, 1)
    testAssert.eq(errors[2].offset, 2)
    testAssert.eq(tokens[3].kind, "name")
    testAssert.eq(lexer.textOf(tokens), source)
end

function M.interpolatedStrings()
    testAssert.eq(kindsOf("`a ${x} b`"), "istringOpen name istringClose")
    testAssert.eq(kindsOf("`${a} and ${b}`"), "istringOpen name istringMid name istringClose")
    testAssert.eq(kindsOf("`plain`"), "string")
    -- braces inside the interpolation are matched
    testAssert.eq(kindsOf("`v ${ {n = 1}.n }`"), "istringOpen { name = number } . name istringClose")
    -- nested interpolated strings
    testAssert.eq(kindsOf("`o ${`i ${x}`}`"), "istringOpen istringOpen name istringClose istringClose")
    local _, errors = lexer.lex("`open ${x")
    testAssert.eq(errors[#errors].msg, "unterminated interpolated string")
    local trailing, trailingErrors = lexer.lex("`\\")
    testAssert.eq(trailing[#trailing].kind, "eof", "a final escape still reaches eof")
    testAssert.eq(trailingErrors[#trailingErrors].msg, "unterminated interpolated string")
    testAssert.eq(lexer.textOf(trailing), "`\\", "the malformed string still round trips")
end

function M.numberLiterals()
    testAssert.eq(kindsOf("10LL 0xffULL 3i 0x1p4 12.5e-3 .5 1e3i"), "number number number number number number number")
    local tokens = lexer.lex("0xffULL")
    testAssert.eq(tokens[1].text, "0xffULL", "suffix text")
    -- '1..2' must lex as number .. number (concat), not a malformed number
    testAssert.eq(kindsOf("1..2"), "number .. number")
end

function M.numberLiteralSeparators()
    local src = "1_234 1_ 1__2 0_x_ff 0x_ff_ 1_.5 1._5 " .. "1_e_3 0x1_p_2 1_U_L_L"
    testAssert.eq(kindsOf(src), "number number number number number number number number number number")
    assertRoundtrip(src)
end

function M.malformedNumbers()
    local tokens, errors = lexer.lex("local a = 0x")
    testAssert.eq(tokens[4].kind, "error")
    testAssert.eq(#errors, 1)
    testAssert.eq(errors[1].msg, "malformed number")
    assertRoundtrip("local a = 0x + 12abc")
end

function M.triviaPreserved()
    local tokens = lexer.lex("  -- lead\nlocal x")
    local tok = tokens[1]
    testAssert.eq(tok.triviaCount, 3, "trivia count") -- spaces, comment, newline
    testAssert.eq(lexer.triviaKind(tok, 1), "whitespace")
    testAssert.eq(lexer.triviaKind(tok, 2), "comment")
    testAssert.eq(lexer.triviaText(tok, 2), "-- lead")
    testAssert.eq(lexer.triviaKind(tok, 3), "whitespace")
    local eof = tokens[#tokens]
    testAssert.eq(eof.kind, "eof")
end

function M.trailingTriviaOnEof()
    local tokens = lexer.lex("return 1 -- done\n")
    local eof = tokens[#tokens]
    testAssert.eq(eof.triviaCount, 3) -- space, comment, newline
    testAssert.eq(lexer.triviaKind(eof, 2), "comment")
end

function M.positions()
    local tokens = lexer.lex("local x\n  return y")
    -- tokens: local x return y eof
    testAssert.eq(tokens[1].line, 1);
    testAssert.eq(tokens[1].col, 1)
    testAssert.eq(tokens[2].line, 1);
    testAssert.eq(tokens[2].col, 7)
    testAssert.eq(tokens[3].line, 2);
    testAssert.eq(tokens[3].col, 3)
    testAssert.eq(tokens[4].line, 2);
    testAssert.eq(tokens[4].col, 10)
    testAssert.eq(tokens[3].offset, 11)
end

function M.multilineStringPositions()
    local tokens = lexer.lex("local s = [[a\nb]] return 1")
    -- token after the multi-line string must be on line 2
    testAssert.eq(tokens[5].kind, "return")
    testAssert.eq(tokens[5].line, 2)
    testAssert.eq(tokens[5].col, 5)
end

function M.unterminatedString()
    local tokens, errors = lexer.lex("local s = 'oops\nreturn 1")
    testAssert.eq(tokens[4].kind, "error")
    testAssert.eq(errors[1].msg, "unterminated string")
    testAssert.eq(errors[1].code, "NUPP1001")
    assert(errors[1].length > 1, "lexical range covers the malformed token")
    -- lexing continues on the next line
    testAssert.eq(tokens[5].kind, "return")
    assertRoundtrip("local s = 'oops\nreturn 1")
end

function M.escapedNewlineInString()
    testAssert.eq(kindsOf("local s = \"a\\\nb\""), "local name = string")
end

function M.unterminatedLongComment()
    local tokens, errors = lexer.lex("--[[ open")
    testAssert.eq(errors[1].msg, "unterminated long comment")
    testAssert.eq(tokens[#tokens].kind, "eof")
    testAssert.eq(lexer.triviaKind(tokens[#tokens], 1), "comment")
end

function M.unexpectedCharacters()
    local tokens, errors = lexer.lex("a $ b")
    testAssert.eq(tokens[2].kind, "error")
    testAssert.eq(#errors, 1)
    assertRoundtrip("a $ b")
end

-- A backtick body becomes the one Lua literal both the generator and the value
-- reader agree on: an escaped quote is left as the escape it already is, and an
-- escaped backslash before a quote does not hide the quote from escaping.
function M.backtickBodiesQuoteEscapedQuotesOnce()
    local cases = {
        {[[a\"b]], [["a\"b"]], 'a"b'},
        {[[a\\"b]], [["a\\\"b"]], [[a\"b]]},
        {[[a"b]], [["a\"b"]], 'a"b'},
        {[[a\`b\$c]], [["a`b$c"]], "a`b$c"},
        {"a\nb", [["a\nb"]], "a\nb"},
        {[[a\tb]], [["a\tb"]], "a\tb"},
    }
    for _, case in ipairs(cases) do
        local body, quoted, value = case[1], case[2], case[3]
        testAssert.eq(lexer.quoteBacktickBody(body), quoted, "quoting " .. body)
        testAssert.eq(lexer.stringValue("`" .. body .. "`"), value, "value of " .. body)
        testAssert.eq(lexer.stringValue(quoted), value, "the quoted form agrees")
    end
end

-- The errors `lex` reports for `src`, as "line:col message" strings.
local function errorsOf(src)
    local _, errors = lexer.lex(src)
    local out = {}
    for _, e in ipairs(errors) do
        out[#out + 1] = ("%d:%d %s"):format(e.line, e.col, e.msg)
    end

    return table.concat(out, "; ")
end

-- A short string continues past a line break the way LuaJIT reads it: `\z` skips the
-- whitespace after it, newlines included, and a backslash before CR LF or LF CR
-- escapes that one line break. Both leave a raw newline after the escape.
function M.stringContinuationsFollowLuaJIT()
    for _, src in ipairs({
        'local s = "a\\z\n   b"\nprint(s)',
        'local s = "a\\z\r\n\r\n   b"\r\nprint(s)',
        'local s = "a\\\r\nb"\r\nprint(s)',
        'local s = "a\\\n\rb"\nprint(s)',
        'local s = "a\\\rb"',
    }) do
        testAssert.eq(
            kindsOf(src):match("^local name = (%a+)"),
            "string",
            "one string token for " .. ("%q"):format(src)
        )
        testAssert.eq(errorsOf(src), "", "no error for " .. ("%q"):format(src))
        assertRoundtrip(src)
    end
    local tokens = select(1, lexer.lex('local s = "a\\z\n   b"\nprint(s)'))
    testAssert.eq(tokens[5].line, 3, "lines after a continued string are counted")
end

-- An escape LuaJIT refuses is refused here, at the escape, rather than passing the
-- check and failing when the generated chunk loads.
function M.invalidEscapesAreErrorsAtTheEscape()
    for src, want in pairs({
        ['print("\\q")'] = "1:8 invalid escape sequence '\\q'",
        ['x = "ab\\300"'] = "1:8 invalid escape sequence '\\300'",
        ['x = "\\x4g"'] = "1:6 invalid escape sequence '\\x4g'",
        ['x = "\\u{110000}"'] = "1:6 invalid escape sequence '\\u{110000}'",
        ['x = "\\u{7FFFFFFF}"'] = "1:6 invalid escape sequence '\\u{7FFFFFFF}'",
        ['x = "\\u{}"'] = "1:6 invalid escape sequence '\\u{}'",
        ['x = "\\u41"'] = "1:6 invalid escape sequence '\\u4'",
    }) do
        testAssert.eq(errorsOf(src), want, src)
        assertRoundtrip(src)
    end
    for _, src in ipairs({
        'x = "\\a\\b\\f\\n\\r\\t\\v\\\\\\"\\\'"',
        'x = "\\255\\0\\9\\x41\\xfF"',
        'x = "\\u{10FFFF}\\u{0000000041}"',
    }) do
        testAssert.eq(errorsOf(src), "", src)
    end
end

-- `LL`, `ULL` make an integer cdata literal; LuaJIT refuses them on a numeral with a
-- fraction or an exponent.
function M.integerSuffixesNeedAnIntegerNumeral()
    for _, src in ipairs({"x = 1.5LL", "x = 1e5LL", "x = 2.ULL", "x = 0x1p4LL", "x = 0x1.8ll"}) do
        testAssert.eq(errorsOf(src), "1:5 malformed number", src)
    end
    for _, src in ipairs({"x = 15LL", "x = 0xFFULL", "x = 1.5i", "x = 1e5i", "x = 1_000LL"}) do
        testAssert.eq(errorsOf(src), "", src)
    end
end

-- A byte that starts no token is named in the message as ASCII, so the message is
-- valid UTF-8 whatever the source is.
function M.unexpectedBytesAreNamedInASCII()
    local _, errors = lexer.lex("local \255\254 = 2")
    testAssert.eq(#errors, 2)
    testAssert.eq(errors[1].msg, 'unexpected character "\\xFF"')
    testAssert.eq(errors[2].msg, 'unexpected character "\\xFE"')
    local _, others = lexer.lex("x = $")
    testAssert.eq(others[1].msg, 'unexpected character "$"')
end

-- LuaJIT skips a hashbang line after a byte-order mark too.
function M.aHashbangMayFollowAByteOrderMark()
    local src = "\239\187\191#!/usr/bin/env nupp\nprint(1)\n"
    testAssert.eq(errorsOf(src), "")
    testAssert.eq(kindsOf(src), "name ( number )")
    assertRoundtrip(src)
end

-- Rows no other case pins: a long bracket closes only at its own level, a numeral
-- running into name characters is malformed, and vertical tab and form feed are
-- whitespace.
function M.longBracketsNumeralsAndWhitespaceEdges()
    local tokens = select(1, lexer.lex("x = [==[ a ]] b ]=] c ]==] y"))
    testAssert.eq(tokens[3].text, "[==[ a ]] b ]=] c ]==]", "the string runs to its own level's closer")
    testAssert.eq(tokens[4].text, "y")
    testAssert.eq(errorsOf("x = 12abc"), "1:5 malformed number")
    testAssert.eq(errorsOf("x = 0x"), "1:5 malformed number")
    testAssert.eq(kindsOf("a\vb\fc"), "name name name")
    testAssert.eq(errorsOf("a\vb\fc"), "")
end

-- `stringValue` decodes escapes itself. Compare the shared string syntax with
-- Lua; the language's Unicode limit is tested separately below.
function M.stringValueAgreesWithLua()
    local literals = {
        [["plain"]],
        [['single']],
        [["a\nb\tc\\d\"e"]],
        [['it\'s']],
        [["\65\066\0677"]],
        [["\x41\x7A\xff"]],
        [["\u{41}\u{E9}\u{20AC}\u{1F600}\u{10FFFF}"]],
        [["tab\z
            continued"]],
        "\"line\\\ncontinued\"",
        "\"crlf\\\r\ncontinued\"",
        [["\1\12\123"]],
        [["\a\b\f\r\v"]],
        [["\256"]],
        [["\xZZ"]],
        [["\u{}"]],
        [["\q"]],
        [["unterminated]],
        [["\"]],
        [["raw
newline"]],
        "",
        "\"",
        [["mismatch']],
        [[`a\`b\$c`]],
        [[`tick "quoted"`]],
    }
    for _, literal in ipairs(literals) do
        -- A backtick literal is judged through the Lua literal the generator emits for
        -- it.
        local lua = literal
        if literal:sub(1, 1) == "`" and #literal >= 2 and literal:sub(-1) == "`" then
            lua = lexer.quoteBacktickBody(literal:sub(2, -2))
        end
        local chunk = loadstring("return " .. lua)
        local want = nil
        if chunk then
            local ok, value = pcall(chunk)
            if ok and type(value) == "string" then
                want = value
            end
        end
        testAssert.eq(lexer.stringValue(literal), want, "value of " .. literal)
    end
end

function M.unicodeEscapesRespectTheLanguageLimit()
    testAssert.eq(lexer.stringValue([["\u{10FFFF}"]]), "\244\143\191\191")
    testAssert.eq(lexer.stringValue([["\u{110000}"]]), nil)
    testAssert.eq(lexer.stringValue([["\u{7FFFFFFF}"]]), nil)
end

return M
