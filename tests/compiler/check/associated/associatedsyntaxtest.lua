local testAssert = require("assert")
-- The `associated type` surface: parsing, round-tripping, formatting, erasure.
--
-- What an occurrence means -- stating a requirement or answering one -- is not the
-- parser's to decide, so nothing here asserts it. These are the shapes only.
local parser = require("nupp.compiler.syntax.parser")
local cst = require("nupp.compiler.syntax.cst")
local fmt = require("nupp.tools.fmt")
local semantic = require("nupp.tools.lsp.semantic")
local program = require("program")
local coreinspect = require("nupp.compiler.vm.coreinspect")
local fs = require("nupp.compiler.fs")
local check = require("helpers.fragment")
local envMod = require("nupp.compiler.project.env")

local HERE = require("helpers.paths").tests
local env = envMod.new(HERE .. "/..")

local function parse(src)
    local result = parser.parse(src, "test.nupp")
    return result
end

local function roundtrip(src)
    local result = parse(src)
    testAssert.eq(#result.errors, 0, "parse errors: " .. (result.errors[1] and result.errors[1].msg or ""))
    testAssert.eq(cst.textOf(result.root), src, "round trip")
    return result
end

-- Every entry of the declaration, by kind, so a test can say what the body holds.
local function entryKinds(src)
    local result = roundtrip(src)
    local decl
    for _, stat in ipairs(result.root.blocks[1].stats) do
        if stat.kind == "recordDecl" then
            decl = stat
        end
    end
    assert(decl, "no declaration parsed")
    local kinds = {}
    for j, e in ipairs(decl.entries) do
        kinds[j] = e.kind
    end

    return table.concat(kinds, " "), decl
end

local M = {}

function M.everyFormParsesAndRoundTrips()
    local kinds = entryKinds(
        table.concat(
            {
                "local interface Reader",
                "    associated type Item",
                "    associated type Chunk is Named",
                "    associated type Error = string",
                "    associated type Tag is Named = Label",
                "end",
                "return Reader",
            },
            "\n"
        ) .. "\n"
    )
    testAssert.eq(kinds, "associatedDecl associatedDecl associatedDecl associatedDecl")
end

function M.theBoundAndTheValueAreBothRecorded()
    local _, decl = entryKinds(
        table.concat(
            {"local interface Reader", "    associated type Tag is Named = Label", "end", "return Reader",},
            "\n"
        ) .. "\n"
    )
    local entry = decl.entries[1]
    testAssert.eq(entry.name.text, "Tag")
    assert(entry.bound, "the bound was dropped")
    assert(entry.value, "the value was dropped")
    -- `textOf` carries a node's leading trivia, so the spacing is part of it.
    testAssert.eq((cst.textOf(entry.bound):gsub("^%s+", "")), "Named")
    testAssert.eq((cst.textOf(entry.value):gsub("^%s+", "")), "Label")
end

-- Contextual, on the same rule as the rest of the added words.
function M.aFieldMayStillBeCalledAssociatedOrType()
    local kinds = entryKinds(
        table.concat(
            {"local record Row", "    associated: boolean", "    type: string", "end", "return Row",},
            "\n"
        ) .. "\n"
    )
    testAssert.eq(kinds, "fieldDecl fieldDecl")
end

-- `type` has to sit on the introducer's own line, or a field named `type` following
-- a field named `associated` would be swallowed.
function M.aNewlineBetweenTheWordsIsNotTheConstruct()
    local kinds = entryKinds(
        table.concat(
            {
                "local record Row",
                "    associated: boolean",
                "    type: string",
                "    other: integer",
                "end",
                "return Row",
            },
            "\n"
        ) .. "\n"
    )
    testAssert.eq(kinds, "fieldDecl fieldDecl fieldDecl")
end

function M.nestedGenericBoundsAndValuesClose()
    roundtrip(
        table.concat(
            {
                "local interface Holder",
                "    associated type Item is Box<Box<integer>>",
                "    associated type Held = Box<Box<Box<string>>>",
                "end",
                "return Holder",
            },
            "\n"
        ) .. "\n"
    )
end

-- Recovery: a broken member must not eat the ones after it.
function M.aMalformedMemberDoesNotSwallowTheRest()
    local result = parse(
        table.concat(
            {
                "local interface Reader",
                "    associated type",
                "    count: integer",
                "    name: string",
                "end",
                "return Reader",
            },
            "\n"
        ) .. "\n"
    )
    assert(#result.errors > 0, "a nameless requirement parsed cleanly")
    local decl
    for _, stat in ipairs(result.root.blocks[1].stats) do
        if stat.kind == "recordDecl" then
            decl = stat
        end
    end
    local fields = 0
    for _, e in ipairs(decl.entries) do
        if e.kind == "fieldDecl" then
            fields = fields + 1
        end
    end
    testAssert.eq(fields, 2, "the members after the broken one were swallowed")
end

function M.commentsAndAnnotationsSurvive()
    roundtrip(
        table.concat(
            {
                "local interface Reader",
                "    --- What it reads.",
                "    associated type Item",
                "",
                "    -- a trailing note",
                "    associated type Error = string",
                "end",
                "return Reader",
            },
            "\n"
        ) .. "\n"
    )
end

function M.formattingIsCanonicalAndIdempotent()
    local ugly = table.concat(
        {"local interface Reader", "    associated   type   Tag   is   Named   =   Label", "end", "return Reader",},
        "\n"
    ) .. "\n"
    local formatted, errors = fmt.format(ugly, "test.nupp")
    testAssert.eq(#errors, 0, "formatting reported: " .. (errors[1] and errors[1].msg or ""))
    assert(formatted:find("associated type Tag is Named = Label", 1, true), "not canonically spaced:\n" .. formatted)
    local again = fmt.format(formatted, "test.nupp")
    testAssert.eq(again, formatted, "formatting is not idempotent")
end

-- Removes the directory `dir` and what it holds.
local function removeTree(dir)
    local names = {}
    for name, kind in fs.children(dir) do
        names[#names + 1] = {name, kind}
    end
    for _, entry in ipairs(names) do
        local path = dir .. "/" .. entry[1]
        if entry[2] == "directory" then
            removeTree(path)
        else
            os.remove(path)
        end
    end
    os.remove(dir)
end

-- The core listing of `source` as `test.nupp`, in a project of its own, which
-- the check leaves its cache in.
local function listed(source)
    local dir = os.tmpname()
    os.remove(dir)
    assert(fs.mkdir(dir))
    assert(fs.writeFile(dir .. "/nupp.lua", 'return {include = {"."}}\n'))
    local ok, result, problem = pcall(coreinspect.inspect, dir, dir .. "/test.nupp", source)
    removeTree(dir)
    assert(ok, tostring(result))

    return assert(result, problem and problem.message).functions
end

-- Erasure. An associated declaration is a fact for the checker and nothing at
-- all at run time, so the program has to lower to what the same program
-- without them lowers to: the same functions, instruction for instruction.
-- One constant is left out of that. A record's factory carries the record's
-- reflection blueprint, and reflection does answer a type's associated types
-- (`reflection.describe`), so the two blueprints differ and the chunks cannot
-- be compared byte for byte, as the images of the legacy lowering were.
function M.associatedDeclarationsEraseCompletely()
    local lines = {
        "local interface Reader",
        "    associated type Item",
        "    associated type Error = string",
        "    count: integer",
        "end",
        "",
        "local record Lines is Reader",
        "    associated type Item = string",
        "    count: integer",
        "end",
        "",
        "return Lines",
    }
    -- The control keeps every other byte where it was, because a listing
    -- carries its source's lines and names a record by where its declaration
    -- starts: removing the declarations outright would compare two different
    -- layouts and prove nothing about erasure.
    local blanked = {}
    for j, line in ipairs(lines) do
        blanked[j] = line:find("associated type", 1, true) and (" "):rep(#line) or line
    end
    local withThem = listed(table.concat(lines, "\n") .. "\n")
    local without = listed(table.concat(blanked, "\n") .. "\n")

    local BLUEPRINT = '; "NUPPSAV1'
    local blueprints = 0
    testAssert.eq(#withThem, #without, "an associated declaration made a function")
    for index, fn in ipairs(withThem) do
        local control = without[index]
        testAssert.eq(fn.name, control.name, "function " .. index)
        testAssert.eq(#fn.instructions, #control.instructions, "an associated declaration reached " .. fn.name)
        for at, instruction in ipairs(fn.instructions) do
            local text, expected = instruction.text, control.instructions[at].text
            local constant = text:find(BLUEPRINT, 1, true)
            if constant and expected:find(BLUEPRINT, 1, true) == constant then
                blueprints = blueprints + 1
                text, expected = text:sub(1, constant - 1), expected:sub(1, constant - 1)
            end
            testAssert.eq(text, expected, "an associated declaration reached " .. fn.name .. " at " .. at)
            testAssert.eq(instruction.line, control.instructions[at].line, fn.name .. " line at " .. at)
        end
    end
    testAssert.eq(blueprints, 1, "only the record's blueprint is left out of the comparison")
end

-- An interface's own associated declarations reach nothing a chunk holds:
-- the chunk is, byte for byte, the one the interface without them lowers to.
-- The record here implements nothing, so its blueprint names no associated
-- type and nothing is left out of the comparison. Each declaration is blanked
-- to spaces of its own length, as above.
local function generate(src)
    local result = parser.parse(src, "test.nupp")
    testAssert.eq(#result.errors, 0, "syntax errors: " .. (result.errors[1] and result.errors[1].msg or ""))
    env.loaded = {}
    local diagnostics = check.check(result, "test.nupp", env)
    testAssert.eq(#diagnostics, 0, diagnostics[1] and diagnostics[1].msg)

    return program.image(result, "test")
end

function M.anInterfacesAssociatedDeclarationsLeaveTheChunkUnchanged()
    local interface = {
        "local interface Reader",
        "    associated type Item",
        "    associated type Error = string",
        "    count: integer",
        "end",
        "",
        "local record Lines",
        "    count: integer",
        "end",
        "",
        "return Lines",
    }
    local blanked = {}
    for j, line in ipairs(interface) do
        blanked[j] = line:find("associated type", 1, true) and (" "):rep(#line) or line
    end
    local withThem = generate(table.concat(interface, "\n") .. "\n")
    local without = generate(table.concat(blanked, "\n") .. "\n")

    testAssert.eq(withThem, without, "an associated declaration reached the output")
end

-- A record holding an associated declaration is built and read as the record
-- without one is.
function M.aRecordHoldingAnAssociatedDeclarationRuns()
    local result = parser.parse(
        table.concat(
            {
                "local interface Reader",
                "    associated type Item",
                "    count: integer",
                "end",
                "local record Lines is Reader",
                "    associated type Item = string",
                "    count: integer",
                "end",
                "return Lines(count = 2).count",
            },
            "\n"
        ) .. "\n",
        "test.nupp"
    )
    testAssert.eq(#result.errors, 0, "syntax errors: " .. (result.errors[1] and result.errors[1].msg or ""))
    env.loaded = {}
    local diagnostics = check.check(result, "test.nupp", env)
    testAssert.eq(#diagnostics, 0, diagnostics[1] and diagnostics[1].msg)
    testAssert.eq(program.run(result, "test"), 2, "the record's field")
end

function M.functionSignaturesKeepProjectionEqualities()
    local source = [[local function read<S is Source, T is Source>(source: S): S.Item
    where S.Item == T.Item, T.Item == string
    return source:next()
end
local readType: function<S is Source>(source: S) yields (string) resumes (integer): string where S.Item == string
local function ordinary(where: function(): nil)
    where()
end
]]
    local result = roundtrip(source)
    local first, annotation, ordinary = table.unpack(result.root.blocks[1].stats)
    local equalities = first.body.equalities.equalities
    testAssert.eq(#equalities, 2)
    testAssert.eq((cst.textOf(equalities[1].left):gsub("^%s+", "")), "S.Item")
    testAssert.eq((cst.textOf(equalities[1].right):gsub("^%s+", "")), "T.Item")
    testAssert.eq((cst.textOf(equalities[2].right):gsub("^%s+", "")), "string")
    testAssert.eq(#annotation.types[1].equalities.equalities, 1)
    testAssert.eq(ordinary.body.equalities, nil)
    local kinds = semantic.syntaxKinds(result)
    testAssert.eq(kinds[first.body.equalities[1]], semantic.keywordType)
    testAssert.eq(kinds[ordinary.body.params[1].name], "parameter")

    local formatted, errors = fmt.format(source, "test.nupp")
    testAssert.eq(#errors, 0)
    roundtrip(formatted)
    testAssert.eq(fmt.format(formatted, "test.nupp"), formatted)
end

function M.functionEqualitiesEraseFromTheRuntimeImage()
    local withEquality = [[local interface Source
    associated type Item
end
local function identity<S is Source>(source: S, value: string): string
    where S.Item == string
    return value
end
return identity
]]
    local clause = "    where S.Item == string"
    local withoutEquality = withEquality:gsub(clause, string.rep(" ", #clause))
    testAssert.eq(generate(withEquality), generate(withoutEquality), "a function equality reached the output")
end

return M
