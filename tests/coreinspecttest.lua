-- The core listing of one file (nupp.compiler.vm.coreinspect), which `nupp bc`
-- and the language server's artifacts read.
local test = require("assert")
local coreinspect = require("nupp.compiler.vm.coreinspect")
local corebytecode = require("nupp.compiler.vm.corebytecode")
local listing = require("nupp.tools.bytecodelisting")
local fs = require("nupp.compiler.fs")

local M = {}

local SOURCE = table.concat(
    {
        "local function scale(values: {number}, by: number): number",
        "    local total = 0",
        "    for _, value in ipairs(values) do",
        "        total = total + value * by",
        "    end",
        "",
        "    return total",
        "end",
        "",
        "return scale",
    },
    "\n"
) .. "\n"

-- Removes the directory `dir` and what it holds: the check leaves its cache
-- in the project, a tree of its own.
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

-- A project directory `within` a fresh directory, holding `files`, and the
-- fresh directory to remove.
local function project(files, within)
    local top = os.tmpname()
    os.remove(top)
    assert(fs.mkdir(top))
    local dir = top
    for part in (within or ""):gmatch("[^/]+") do
        dir = dir .. "/" .. part
        assert(fs.mkdir(dir))
    end
    files["nupp.lua"] = files["nupp.lua"] or 'return {include = {"."}}\n'
    for name, source in pairs(files) do
        assert(fs.writeFile(dir .. "/" .. name, source))
    end

    return dir, top
end

local function inspected(files, name, text, within, typed)
    local dir, top = project(files, within)
    local ok, result, problem = pcall(coreinspect.inspect, dir, dir .. "/" .. name, text, typed == true)
    removeTree(top)
    assert(not fs.exists(top), "the project is removed")
    assert(ok, tostring(result))

    return result, problem
end

local function named(functions, name)
    for _, fn in ipairs(functions) do
        if fn.name == name then
            return fn
        end
    end
    error("no function " .. name .. " in the listing")
end

function M.listsTheChunkAndEachFunctionWithMonotonicProgramCounters()
    local result, problem = inspected({["sample.nupp"] = SOURCE}, "sample.nupp")
    assert(result, problem and problem.message)
    test.eq(result.backend, "core")
    test.eq(result.functions[1].what, "chunk")
    local scale = named(result.functions, "scale")
    test.eq(scale.what, "function")
    test.eq(scale.firstLine, 1)
    test.eq(scale.lastLine, 8)
    local ids = corebytecode.opcodeIds()
    for _, fn in ipairs(result.functions) do
        assert(#fn.instructions > 0, fn.name .. " lists its instructions")
        for index, ins in ipairs(fn.instructions) do
            test.eq(ins.pc, index - 1, "a program counter is the instruction's index")
            test.eq(ins.text:sub(1, 5), ("%04d "):format(ins.pc))
            test.eq(ins.text:match("^%d+ (%S+)"), ins.op, "the text opens with the opcode")
            assert(ids[ins.op], "an opcode is one of the core's: " .. ins.op)
            assert(ins.line == nil or ins.line >= 1, "a line is a line of the file")
        end
    end
end

function M.aTypedListingUnboxesWhatItsTypesSayAreNumbers()
    local source = "local function add(a: int64, b: int64): int64\n    return a + b\nend\n\nreturn add\n"
    local typed, problem = inspected({["sample.nupp"] = source}, "sample.nupp", nil, nil, true)
    assert(typed, problem and problem.message)
    local add = named(typed.functions, "add")
    local ops = {}
    for _, ins in ipairs(add.instructions) do
        ops[ins.op] = true
    end
    test.eq(add.instructions[1].op, "ENTER", "a typed function opens its windows")
    assert(ops["ADD.I64"], "the sum of two int64 parameters is a typed add")
    assert(add.slots and add.slots.int >= 2, "both parameters take integer slots")
    local untyped = inspected({["sample.nupp"] = source}, "sample.nupp")
    local plain = named(untyped.functions, "add")
    test.eq(plain.slots, nil, "an untyped listing has no typed windows")
    for _, ins in ipairs(plain.instructions) do
        assert(ins.op ~= "ADD.I64", "the default core lists no typed instruction")
    end
end

function M.aTypedLoopKeepsItsCheckedKindsThroughTheBuild()
    -- Finishing a graph forwards, carries and renumbers its values; the kinds
    -- the checker gave them follow, so an element read and the sum it feeds
    -- stay integers rather than landing on other values.
    local source = table.concat(
        {
            "local function sum(t: {integer}): integer",
            "    local total: integer = 0",
            "    for i = 1, #t do",
            "        total = total + t[i]",
            "    end",
            "    return total",
            "end",
            "",
            "return sum",
            ""
        },
        "\n"
    )
    local typed, problem = inspected({["sample.nupp"] = source}, "sample.nupp", nil, nil, true)
    assert(typed, problem and problem.message)
    local ops = {}
    for _, ins in ipairs(named(typed.functions, "sum").instructions) do
        ops[ins.op] = (ops[ins.op] or 0) + 1
    end
    test.eq(ops.Add, nil, "the running total is added as an integer")
    assert(ops["ADD.I64"], "the element joins the total by a typed add")
    assert(ops["UNBOX.I"], "the element read is unboxed where it is added")
end

function M.aLoopBodyInstructionIsOnItsSourceLine()
    local result, problem = inspected({["sample.nupp"] = SOURCE}, "sample.nupp")
    assert(result, problem and problem.message)
    local ops = {}
    for _, ins in ipairs(named(result.functions, "scale").instructions) do
        if ins.line == 4 then
            ops[ins.op] = true
        end
        assert(ins.line == nil or ins.line <= 8, "scale's instructions are within scale")
    end
    assert(ops.Mul, "the multiplication is listed on the loop body's line")
    assert(ops.Add, "and the addition beside it")
end

function M.theListingRendersUnchanged()
    local result, problem = inspected({["sample.nupp"] = SOURCE}, "sample.nupp")
    assert(result, problem and problem.message)
    local aligned, mappings = listing.aligned(result.functions, SOURCE)
    local rows = {}
    for row in aligned:gmatch("([^\n]*)\n") do
        if row:sub(1, 2) ~= "  " then
            rows[#rows + 1] = row
        end
    end
    test.eq(#rows, 10, "one folded row per source line")
    assert(rows[4]:match("^%d%d%d%d %u"), "the loop body's row holds an instruction: " .. rows[4])
    test.eq(rows[6], "")
    assert(#mappings > 0)
    local rendered = listing.render(result.functions, SOURCE, {width = 120})
    assert(rendered:find("total = total + value * by", 1, true), "the source is echoed")
    assert(rendered:find(" | %d%d%d%d Mul "), "beside what it compiled to:\n" .. rendered)
end

function M.theImageMapsItsRowsFromTheRecords()
    local result, problem = inspected({["sample.nupp"] = SOURCE}, "sample.nupp")
    assert(result, problem and problem.message)
    assert(result.image:find("function scale ", 1, true), "the image holds the function")
    assert(result.image:find("\n  lines ", 1, true), "with its line table")
    local rows = {}
    for row in result.image:gmatch("([^\n]*)\n") do
        rows[#rows + 1] = row
    end
    local body = false
    for _, entry in ipairs(result.mapping) do
        local row = rows[entry.generatedLine]
        if entry.role == "exact" then
            assert(row and row:match("^  %u"), "an exact entry is an instruction row: " .. tostring(row))
        else
            test.eq(entry.role, "derived")
            assert(row and row:match("^function "), "a derived entry is a header: " .. tostring(row))
        end
        body = body or entry.sourceLine == 4 and entry.role == "exact" and row:match("^  Mul ") ~= nil
    end
    assert(body, "the multiplication's row is mapped to the loop body")
end

function M.aBrokenFileIsRefusedWithItsReason()
    local result, problem = inspected({["broken.nupp"] = "local value: integer = \n"}, "broken.nupp")
    test.eq(result, nil)
    test.eq(problem.stage, "check")
    assert(problem.message:find("broken.nupp:", 1, true), "the refusal names the file: " .. problem.message)

    local typed, mistyped = inspected(
        {["typed.nupp"] = "local value: integer = \"text\"\nreturn value\n"},
        "typed.nupp"
    )
    test.eq(typed, nil)
    test.eq(mistyped.stage, "check")
    assert(mistyped.message:find("typed.nupp:1:", 1, true), "a type error names its line: " .. mistyped.message)
end

function M.aMissingFileIsRefusedAsUnread()
    local result, problem = inspected({}, "absent.nupp")
    test.eq(result, nil)
    test.eq(problem.stage, "read")
end

function M.unsavedBufferTextIsWhatGetsListed()
    local result, problem = inspected(
        {["unsaved.nupp"] = "return \"onDisk\"\n"},
        "unsaved.nupp",
        "return \"inBuffer\"\n"
    )
    assert(result, problem and problem.message)
    assert(result.image:find("inBuffer", 1, true), "the buffer's text is what was lowered")
    assert(not result.image:find("onDisk", 1, true), "the file on disk is not")
    local hinted = false
    for _, ins in ipairs(result.functions[1].instructions) do
        hinted = hinted or ins.text:find('; "inBuffer"', 1, true) ~= nil
    end
    assert(hinted, "the instruction loading the constant names it")
end

function M.aRequiredModuleIsCheckedAgainstButNotListed()
    local result, problem = inspected(
        {
            [
                "lib.nupp"
            ] = "local lib = {}\nfunction lib.double(value: number): number\n    return value * 2\nend\nreturn lib\n",
            ["main.nupp"] = 'local lib = require("lib")\nreturn lib.double(21)\n',
        },
        "main.nupp"
    )
    assert(result, problem and problem.message)
    test.eq(#result.functions, 1, "only the file's own chunk is listed")
    assert(not result.image:find("function double", 1, true), "the required module is not lowered")
end

function M.numberAndBooleanConstantsAreWrittenAsTheirValues()
    local source = "local function pick(x: number, on: boolean): (number, boolean, integer)\n"
        .. "    return x * 2.5 - 0.1, on == true, 7\n"
        .. "end\n"
        .. "return pick\n"
    local result, problem = inspected({["constants.nupp"] = source}, "constants.nupp")
    assert(result, problem and problem.message)
    assert(result.image:find("\n  const %d+ num 2%.5\n"), "a number constant is written as a number:\n" .. result.image)
    assert(result.image:find("\n  const %d+ num 0%.1\n"), "to the digits that name it:\n" .. result.image)
    assert(not result.image:find("\\000", 1, true), "and never as its bytes:\n" .. result.image)
    assert(not result.image:find('""', 1, true), "a constant with no bytes writes none:\n" .. result.image)
    local hinted = false
    for _, ins in ipairs(named(result.functions, "pick").instructions) do
        hinted = hinted or ins.text:find("; 2.5", 1, true) ~= nil
    end
    assert(hinted, "the instruction loading the number names it")
end

function M.aFileTheProjectCheckRefusesIsNotListed()
    -- An unknown variable: an error to the project's check, and not one to
    -- the lenient check a running module instance gets.
    local result, problem = inspected(
        {["loose.nupp"] = "local value: integer = undeclaredName\nreturn value\n"},
        "loose.nupp"
    )
    test.eq(result, nil)
    test.eq(problem.stage, "check")
    assert(problem.message:find("loose.nupp:1:24: ", 1, true), "the refusal has line and column: " .. problem.message)
    assert(problem.message:find("undeclaredName", 1, true), problem.message)
end

function M.aProjectBelowASrcDirectoryKeepsItsOwnModuleNames()
    local result, problem = inspected({["main.nupp"] = "return 1\n"}, "main.nupp", nil, "src/proj")
    assert(result, problem and problem.message)
    test.eq(result.functions[1].name, "main")
    assert(result.image:find("\n  source main\n", 1, true), result.image)
end

-- The root and the file may be spelled differently and still be one project:
-- `nupp bc` passes "." and whatever path it was given, absolute or through
-- a `..`.
function M.aRootSpelledAnotherWayStillNamesTheFileFromTheProject()
    local dir, top = project({["main.nupp"] = "return 1\n"}, "src/proj")
    assert(fs.mkdir(dir .. "/sub"))
    local ok, result, problem = pcall(coreinspect.inspect, dir, dir .. "/sub/../main.nupp")
    removeTree(top)
    assert(ok, tostring(result))
    assert(result, problem and problem.message)
    assert(result.image:find("\n  source main\n", 1, true), result.image)
end

-- A file outside the project has no name from its root, and is not named by
-- a src directory it happens to be kept below either.
function M.aFileOutsideTheProjectIsNotNamedByWhereItIsKept()
    local dir, top = project({["main.nupp"] = "return 1\n"}, "src/proj")
    assert(fs.mkdir(top .. "/elsewhere"))
    assert(fs.writeFile(top .. "/elsewhere/nupp.lua", 'return {include = {"."}}\n'))
    local ok, result, problem = pcall(coreinspect.inspect, top .. "/elsewhere", dir .. "/main.nupp")
    removeTree(top)
    assert(ok, tostring(result))
    assert(result, problem and problem.message)
    assert(not result.image:find("proj", 1, true), result.image)
end

function M.aListingLeavesTheChunkCompilersCheckingAsItWas()
    local corechunk = require("nupp.compiler.vm.corechunk")
    local before, project = corechunk.environmentInUse(), corechunk.checksInProject()
    local result, problem = inspected({["sample.nupp"] = SOURCE}, "sample.nupp")
    assert(result, problem and problem.message)
    test.eq(corechunk.environmentInUse(), before)
    test.eq(corechunk.checksInProject(), project)
end

return M
