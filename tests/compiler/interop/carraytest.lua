local testAssert = require("assert")
-- Reified arrays: the contiguous layout that makes reifying a struct worth
-- it, and the checking that keeps it honest.
local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local program = require("program")
local envMod = require("nupp.compiler.project.env")

local HERE = require("helpers.paths").tests
local env = envMod.new(HERE .. "/..")

local P = table.concat({"local struct P", "    x: float", "    y: float", "end",}, "\n")

local function diagsOf(src)
    local result = parser.parse(src, "test.nupp")
    testAssert.eq(#result.errors, 0, "syntax: " .. (result.errors[1] and result.errors[1].msg or ""))
    local out = {}
    for j, d in ipairs(check.check(result, "test.nupp", env)) do
        out[j] = d.code
    end

    return table.concat(out, " ")
end

local fragments = 0

local function run(src)
    fragments = fragments + 1
    local name = "carraytest" .. fragments
    local result = parser.parse(src, name .. ".nupp")
    testAssert.eq(#result.errors, 0, "syntax errors")
    local diags = check.check(result, name .. ".nupp", env, {moduleName = name})
    testAssert.eq(#diags, 0, "check: " .. (diags[1] and diags[1].msg or ""))

    return program.run(result, name)
end

local M = {}

function M.elementsAreReachableAndTyped()
    testAssert.eq(diagsOf(P .. "\nlocal ps = carray(P, 4)\nlocal v: number = ps[0].x"), "")
    testAssert.eq(diagsOf(P .. "\nlocal ps = carray(P, 4)\nlocal s: string = ps[0].x"), "NUPP2001")
    testAssert.eq(diagsOf(P .. "\nlocal ps = carray(P, 4)\nlocal v = ps[0].nope"), "NUPP2004")
end

function M.indexMustBeNumericAndElementTypeIsAStruct()
    testAssert.eq(diagsOf(P .. "\nlocal ps = carray(P, 4)\nps[\"k\"].x = 1"), "NUPP2004")
    testAssert.eq(diagsOf(P .. "\nlocal q = carray(4, 8)"), "NUPP2401")
    testAssert.eq(diagsOf(P .. "\nlocal q = carray(P, \"many\")"), "NUPP2401")
    -- a record is not reifiable, so it cannot back a carray
    testAssert.eq(diagsOf("local record R\n    n: number\nend\nlocal q = carray(R, 2)"), "NUPP2401")
end

function M.valuesRoundTripThroughTheArray()
    testAssert.eq(
        run(
            P .. table.concat(
                {"", "local ps = carray(P, 3)", "for i = 0, 2 do", "    ps[i].x = i * 2", "end", "return ps[2].x",},
                "\n"
            )
        ),
        4
    )
end

function M.elementsAreReferencesIntoTheArray()
    -- taking an element and writing through it changes the array, which is
    -- what makes the layout worth having
    testAssert.eq(
        run(P .. table.concat({"", "local ps = carray(P, 2)", "local p = ps[1]", "p.x = 9", "return ps[1].x",}, "\n")),
        9
    )
end

function M.fixedAndVariableLengthAreDistinct()
    testAssert.eq(
        diagsOf(P .. "\nlocal ps: P[4] = carray(P, 4)"),
        "",
        "a literal allocation count carries its fixed bound"
    )
    testAssert.eq(
        diagsOf(P .. "\nlocal n = 4\nlocal ps: P[4] = carray(P, n)"),
        "NUPP2001",
        "a dynamic allocation remains variable-length"
    )
    testAssert.eq(
        diagsOf(P .. "\nlocal a: P[4] = nil as any\nlocal b: P[?] = a"),
        "",
        "a fixed array fits where any length is accepted"
    )
    testAssert.eq(diagsOf(P .. "\nlocal a: P[?] = nil as any\nlocal b: P[4] = a"), "NUPP2001")
end

function M.arrayTypeIsWritableInAnnotations()
    testAssert.eq(diagsOf(P .. "\nlocal ps: P[?] = carray(P, 4)"), "")
    testAssert.eq(
        diagsOf(
            P .. table.concat({"", "local struct Q", "    n: float", "end", "local ps: Q[?] = carray(P, 4)",}, "\n")
        ),
        "NUPP2001"
    )
end

function M.elementReadBorrowsTheArray()
    -- an element of a reified array is a reference into the array's memory
    testAssert.eq(
        diagsOf(
            P .. table.concat(
                {"", "local function grab(): P", "   local ps = carray(P, 4)", "   return ps[3]", "end",},
                "\n"
            )
        ),
        "NUPP2608"
    )
    testAssert.eq(
        diagsOf(
            P .. table.concat(
                {
                    "",
                    "local ps = carray(P, 4)",
                    "local first = ps[0]",
                    "first.x = 1.5",
                    "ps[1] = ps[0]",
                    "ps[2].y = ps[1].x",
                    "print(first.x, ps[2].y)",
                },
                "\n"
            )
        ),
        ""
    )
    testAssert.eq(
        run(
            P .. table.concat(
                {
                    "",
                    "local ps = carray(P, 4)",
                    "local first = ps[0]",
                    "first.x = 1.5",
                    "ps[1] = ps[0]",
                    "return ps[1].x",
                },
                "\n"
            )
        ),
        1.5
    )
end

function M.constCArrayStoresAreRejectedAtFixedAndDynamicExtents()
    for _, extent in ipairs({"[4]", "[?]"}) do
        local function write(element)
            return "local function use(pointer: "
                .. element
                .. extent
                .. "): nil\n"
                .. " @unsafe do pointer[0] = 90 as uint32 end\nend"
        end

        testAssert.eq(diagsOf(write("const uint8")), "NUPP2009", extent .. " const elements are read-only")
        testAssert.eq(diagsOf(write("uint8")), "", extent .. " mutable elements remain writable")
    end
end

function M.constCArrayReadsRetainTheirElementQualification()
    for _, extent in ipairs({"[4]", "[?]"}) do
        testAssert.eq(
            diagsOf(
                "local function use(pointer: const uint8"
                .. extent
                .. "): nil\n"
                .. " @unsafe do local byte = pointer[0]; print(byte) end\nend"
            ),
            ""
        )
        testAssert.eq(
            diagsOf(
                "local function use(pointer: const uint8"
                .. extent
                .. "): uint32\n"
                .. " @unsafe do return pointer[0] end\nend"
            ),
            "NUPP2002",
            "a read must not erase const"
        )
        testAssert.eq(
            diagsOf(
                "local function use(pointer: uint8"
                .. extent
                .. "): uint32\n"
                .. " @unsafe do return pointer[0] end\nend"
            ),
            ""
        )
    end
end

function M.constCArrayAggregateReadsKeepTheirFieldProtection()
    for _, extent in ipairs({"[4]", "[?]"}) do
        local function fields(element)
            return P
                .. "\nlocal function use(pointer: "
                .. element
                .. extent
                .. "): nil\n"
                .. " @unsafe do pointer[0].x = 1 end\nend"
        end

        testAssert.eq(diagsOf(fields("const P")), "NUPP2009")
        testAssert.eq(diagsOf(fields("P")), "")
    end
end

function M.constPointerStoresKeepTheirExistingGuard()
    testAssert.eq(
        diagsOf("local function use(pointer: const uint8*): nil\n" .. " @unsafe do pointer[0] = 90 as uint32 end\nend"),
        "NUPP2009"
    )
    testAssert.eq(
        diagsOf("local function use(pointer: uint8*): nil\n" .. " @unsafe do pointer[0] = 90 as uint32 end\nend"),
        ""
    )
    testAssert.eq(
        diagsOf("local function use(pointer: const uint8*): uint32\n" .. " @unsafe do return pointer[0] end\nend"),
        ""
    )
end

function M.publicStringSpanRefsRejectDirectUnsafeStores()
    testAssert.eq(
        diagsOf(
            [[
local span = require("bytes.span")
local function use(text: string): nil
    local view = span.fromstring(text)
    local pointer = view:ref()
    @unsafe do pointer[0] = 90 as uint32 end
end
]]
        ),
        "NUPP2009"
    )
end

return M
