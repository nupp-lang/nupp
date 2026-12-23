local testAssert = require("assert")
-- `@raises`, and the lint that asks a documented function to write one.

local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local envMod = require("nupp.compiler.project.env")
local docblock = require("nupp.compiler.syntax.docblock")

local regex = require("regex")
local NONSPACEPATTERN = regex.compile([=[^([^[:space:]]+)]=])

-- One environment for the whole suite.
--
-- Every case checks against an environment built exactly this way, and
-- building one means checking the prelude from source. Per case that was
-- most of what this suite cost; the cases share it the way the other
-- checker suites do.
local sharedEnv = envMod.new(".")

-- Every NUPP2506 the source produces.
local function lint(src, config)
    local result = parser.parse(src, "test.nupp")
    testAssert.eq(#result.errors, 0, "syntax errors in test source")
    local diags = check.check(result, "test.nupp", sharedEnv, config or {})
    local found = {}
    for _, diag in ipairs(diags) do
        if diag.code == "NUPP2506" then
            found[#found + 1] = diag
        end
    end

    return found
end

local function diagnosticsOf(src)
    local result = parser.parse(src, "test.nupp")
    testAssert.eq(#result.errors, 0, "syntax errors in test source")
    return check.check(result, "test.nupp", sharedEnv, {})
end

local function assertFlagged(src, label)
    local found = lint(src)
    testAssert.eq(#found, 1, (label or "expected one report") .. "\n" .. src)
    testAssert.eq(found[1].lint, "undocumented-raise", "lint name")
    return found[1]
end

local function assertQuiet(src, label)
    local found = lint(src)
    if #found ~= 0 then
        error(
            ("%s: reported %s at line %d\n%s"):format(label or "expected no report", found[1].code, found[1].line, src),
            2
        )
    end
end

local M = {}

function M.rejectsDocblocksNamingMissingParameters()
    local diags = diagnosticsOf(
        table.concat(
            {
                "--- @param valeu the value",
                "local function keep(value: integer): integer",
                "   return value",
                "end",
                "return keep(1)",
            },
            "\n"
        )
    )
    assert(#diags == 1 and diags[1].code == "NUPP1007", "misspelled @param did not report NUPP1007")
    assert(diags[1].msg:has("valeu"), diags[1].msg)
end

function M.acceptsTheContextualSelfParameterInFunctionTypes()
    local diags = diagnosticsOf(
        table.concat(
            {
                "record Matcher",
                "   --- @param self the matcher",
                "   --- @param subject text to match",
                "   match: function(self, subject: string): boolean",
                "end",
                "return Matcher",
            },
            "\n"
        )
    )
    for _, diag in ipairs(diags) do
        assert(diag.code ~= "NUPP1007", diag.msg)
    end
end

function M.flagsADocumentedFunctionThatRaises()
    local at = assertFlagged(
        [[
--- Reads a file.
--- @param path where to read from
local function load(path)
   if not path then error("no path") end
   return path
end
]]
    )
    testAssert.eq(at.line, 3, "reported at the declaration")
    testAssert.eq(at.severity, "warning", "suspicious lints warn by default")
end

function M.pointsAtTheRaise()
    local at = assertFlagged(
        [[
--- Reads a file.
local function load(path)
   if not path then error("no path") end
   return path
end
]]
    )
    testAssert.eq(#at.related, 1, "the raise is a related location")
    testAssert.eq(at.related[1].line, 3, "which is where the error call is")
    testAssert.eq(at.related[1].message, "raises here", "labelled")
end

function M.namesTheMemberRatherThanItsTable()
    local at = assertFlagged([[
local m = {}
--- Gets one.
function m.Q:get(name)
   error("unknown query")
end
]])
    testAssert.eq(at.col, 14, "reported at `get`, not at `m`")
    testAssert.eq(NONSPACEPATTERN:find(at.msg)?.:get(1), "m.Q:get", "named by its whole path")
end

function M.isQuietWhenTheRaiseIsDocumented()
    assertQuiet(
        [[
--- Reads a file.
--- @raises string when the path is missing
local function load(path)
   if not path then error("no path") end
   return path
end
]],
        "a documented raise is what the lint asks for"
    )
end

-- The lint judges a promise, and a function that says nothing has made none. Asking
-- every function in a gradually typed language for a docblock would be a different
-- lint with a different name.
function M.isQuietWithoutADocblock()
    assertQuiet(
        [[
local function load(path)
   if not path then error("no path") end
   return path
end
]],
        "an undocumented function has promised nothing"
    )
end

function M.ignoresAnOrdinaryComment()
    assertQuiet(
        [[
-- Reads a file.
local function load(path)
   if not path then error("no path") end
end
]],
        "only a `---` run is documentation"
    )
end

-- A raise inside a callback belongs to the callback. This is also what keeps a
-- function that hands a raising body to `pcall` from being asked to document it.
function M.doesNotReachIntoANestedFunction()
    assertQuiet(
        [[
--- Runs one.
local function attempt(f)
   return pcall(function() error("inner") end)
end
]],
        "a nested function's raises are its own"
    )
end

function M.doesNotReachIntoAShortFunction()
    assertQuiet(
        [[
--- Runs one.
local function attempt(xs)
   return map(xs, |x| -> error("inner"))
end
]],
        "a short function is a function"
    )
end

-- `assert` means both "the caller passed the wrong thing" and "this cannot happen",
-- and the call does not say which. Reading the second as a documented raise would ask
-- for a promise about something that never occurs.
function M.doesNotCountAssert()
    assertQuiet(
        [[
--- Reads a digest.
local function digest(hex)
   assert(#hex == 64, "a digest is 32 bytes")
   return hex
end
]],
        "assert is not a documented raise"
    )
end

function M.doesNotCountAShadowedErrorFunction()
    assertQuiet(
        [[
local function error(message: string): string
   return message
end

--- Formats a message.
local function format(message: string): string
   return error(message)
end
]],
        "a local named error is not the raising built-in"
    )
end

function M.findsARaiseInsideControlFlow()
    assertFlagged(
        [[
--- Reads a file.
local function load(path)
   for _, p in ipairs(path) do
      if not p then
         error("no path")
      end
   end
end
]],
        "a raise nested in blocks is still this function's"
    )
end

function M.flagsANamedFunction()
    assertFlagged([[
local m = {}
--- Reads a file.
function m.load(path)
   error("no path")
end
]])
end

function M.flagsAnInlineMethod()
    assertFlagged(
        [[
record R
   --- Reads a file.
   function load(self)
      error("no path")
   end
end
]],
        "an inline method documents like the function it is"
    )
end

function M.canBeAllowed()
    assertQuiet(
        [[
--- Reads a file.
@allow("undocumented-raise")
local function load(path)
   error("no path")
end
]],
        "a lint is a judgement a statement may disagree with"
    )
end

function M.canBeAllowedByCode()
    assertQuiet(
        [[
--- Reads a file.
@allow("NUPP2506")
local function load(path)
   error("no path")
end
]],
        "either spelling reaches the lint"
    )
end

function M.canBeTurnedOff()
    local found = lint([[
--- Reads a file.
local function load(path)
   error("no path")
end
]], {
        lints = {["undocumented-raise"] = "off"}
    })
    testAssert.eq(#found, 0, "a lint set to off says nothing")
end

-- The tag itself, which `nupp doc` renders and the lint reads.

function M.parsesOneRaises()
    local doc = docblock.parse({"Reads a file.", "@raises string when the path is missing"})
    testAssert.eq(#doc.raises, 1, "one condition")
    testAssert.eq(doc.raises[1].type, "string", "the type it names")
    testAssert.eq(doc.raises[1].text, "when the path is missing", "its text")
    testAssert.eq(doc.text, "Reads a file.", "the prose keeps the rest")
end

function M.parsesSeveralRaises()
    local doc = docblock.parse({
        "@raises string when the path is missing",
        "@raises io.Problem when the file cannot be read",
    })
    testAssert.eq(#doc.raises, 2, "one entry per occurrence, unlike @param")
    testAssert.eq(doc.raises[2].type, "io.Problem", "a qualified type is one word")
    testAssert.eq(doc.raises[2].text, "when the file cannot be read", "in the order written")
end

-- base-passes: preserve existing whitespace, tag and fence handling.
function M.docCommentsPreserveIndentationAndFencedTags()
    local result = parser.parse(
        "--- ignored\n\n---\r\n---  prose\r\n---\t~~~nupp\r\n--- @raises never\r\n---\t~~~\r\n---  \r\n"
        .. "--- @raises\tstring when invalid\r\nlocal x = 1\n",
        "test.nupp"
    )
    testAssert.eq(#result.errors, 0)
    local doc, attached = docblock.of(result.root)
    assert(attached)
    testAssert.eq(doc.text, " prose\n\t~~~nupp\n@raises never\n\t~~~")
    testAssert.eq(#doc.raises, 1)
    testAssert.eq(doc.raises[1].type, "string")
    testAssert.eq(doc.raises[1].text, "when invalid")
    testAssert.eq(docblock.parse({"", " ", "\t"}).text, "")
end

-- A type with no condition beside it is the whole of what some raises have to say.
function M.parsesARaisesWithNoCondition()
    local doc = docblock.parse({"@raises never"})
    testAssert.eq(#doc.raises, 1, "still an entry")
    testAssert.eq(doc.raises[1].type, "never", "the type")
    testAssert.eq(doc.raises[1].text, "", "and nothing after it")
end

function M.wrapsARaisesDescription()
    local doc = docblock.parse({
        "@raises string when the path is missing,",
        "    which a caller cannot always tell in advance",
    })
    testAssert.eq(#doc.raises, 1, "a continuation joins rather than starting a second")
    testAssert.eq(doc.raises[1].type, "string", "the type stays where the first line put it")
    testAssert.eq(
        doc.raises[1].text,
        "when the path is missing, which a caller cannot always tell in advance",
        "joined with a single space"
    )
end

function M.aWrappedTypelessRaiseStaysTypeless()
    local doc = docblock.parse({"@raises", "    when validation fails",})
    testAssert.eq(#doc.raises, 1)
    testAssert.eq(doc.raises[1].type, "", "a continuation is not borrowed as the type")
    testAssert.eq(doc.raises[1].text, "when validation fails")
end

function M.wrapsAnExtensionTagValue()
    local doc = docblock.parse({"@since version 1.0,", "    including portable targets",})
    testAssert.eq(doc.tags.since, "version 1.0, including portable targets")
    testAssert.eq(doc.text, "", "the tag continuation does not leak into prose")
end

function M.keepsRaisesApartFromReturns()
    local doc = docblock.parse({"@return the contents", "@raises string when the path is missing",})
    testAssert.eq(#doc.returns, 1, "the return is its own list")
    testAssert.eq(#doc.raises, 1, "and so is the raise")
    testAssert.eq(doc.returns[1], "the contents", "neither collected the other")
end

-- The type a raise names, which the checker resolves once the file is read through.

local function raiseTypeDiagnostics(src)
    local found = {}
    for _, diag in ipairs(diagnosticsOf(src)) do
        if diag.code == "NUPP1010" then
            found[#found + 1] = diag
        end
    end

    return found
end

function M.acceptsAResolvableRaiseType()
    local found = raiseTypeDiagnostics(
        [[
--- Reads a file.
--- @raises string when the path is missing
local function load(path)
   if not path then error("no path") end
   return path
end
]]
    )
    testAssert.eq(#found, 0, "`string` names a type")
end

function M.rejectsARaiseTypeThatNamesNothing()
    local found = raiseTypeDiagnostics(
        [[
--- Reads a file.
--- @raises when the path is missing
local function load(path)
   if not path then error("no path") end
   return path
end
]]
    )
    testAssert.eq(#found, 1, "one report")
    testAssert.eq(found[1].msg, "@raises when on load names no type here", "names the word it read")
end

function M.rejectsARaiseWithNothingAfterIt()
    local found = raiseTypeDiagnostics(
        [[
--- Reads a file.
--- @raises
local function load(path)
   if not path then error("no path") end
   return path
end
]]
    )
    testAssert.eq(#found, 1, "one report")
    testAssert.eq(found[1].msg, "@raises on load names no type", "says the line named none")
end

-- A raise may name a declaration written below the function that raises it, which is
-- why the type is resolved after the file is read rather than where the run is.
function M.resolvesARaiseTypeDeclaredLater()
    local found = raiseTypeDiagnostics(
        [[
--- Reads a file.
--- @raises Problem when the path is missing
local function load(path)
   if not path then error("no path") end
   return path
end

record Problem
   why: string
end
]]
    )
    testAssert.eq(#found, 0, "declaration order does not decide it")
end

-- A qualified name is split on its dots rather than having them skipped, so a
-- spelling with an empty segment is reported rather than quietly resolving to
-- something shorter than what was written.
function M.rejectsARaiseTypeWithAnEmptySegment()
    local found = raiseTypeDiagnostics(
        [[
--- Reads a file.
--- @raises string. when the path is missing
local function load(path)
   if not path then error("no path") end
   return path
end
]]
    )
    testAssert.eq(#found, 1, "a trailing dot is not `string`")
    testAssert.eq(found[1].msg, "@raises string. on load names no type here", "says what it read")
end

-- Not a lint: a docblock that promises a type it does not have is the same mistake
-- `@param` makes, and neither is configurable.
function M.raiseTypeIsNotSuppressible()
    local found = {}
    local result = parser.parse(
        [[
--- Reads a file.
--- @raises Missing when the path is missing
local function load(path)
   if not path then error("no path") end
   return path
end
]],
        "test.nupp"
    )
    testAssert.eq(#result.errors, 0, "syntax errors in test source")
    local diags = check.check(result, "test.nupp", sharedEnv, {lints = {["undocumented-raise"] = "off"}})
    for _, diag in ipairs(diags) do
        if diag.code == "NUPP1010" then
            found[#found + 1] = diag
        end
    end
    testAssert.eq(#found, 1, "turning the lint off does not turn this off")
end

return M
