-- The core listing of one file (nupp.compiler.vm.coreinspect), which `nupp bc`
-- and the language server's artifacts read.
local test = require("assert")
local coreinspect = require("nupp.compiler.vm.coreinspect")
local corebytecode = require("nupp.compiler.vm.corebytecode")
local listing = require("nupp.tools.bytecodelisting")
local fs = require("nupp.compiler.fs")

local regex = require("regex")
local PARTPATTERN = regex.compile([[[^/]+]])
local LISTSTHECHUNKANDEACHFUNCTIONWITHMONOTONICPROGRAMCOUNTERSPATTERN = regex.compile([=[^[0-9]+ ([^[:space:]]+)]=])
local LINEPATTERN = regex.compile([[([^\n]*)\n]])
local THELISTINGRENDERSUNCHANGEDPATTERN = regex.compile([=[^[0-9][0-9][0-9][0-9] [A-Z]]=])
local MULPATTERN = regex.compile([[[ ]\| [0-9][0-9][0-9][0-9] Mul ]])
local THEIMAGEMAPSITSROWSFROMTHERECORDSPATTERN = regex.compile([=[^  [A-Z]]=])
local CONSTNUMPATTERN = regex.compile([[\n  const [0-9]+ num 2\.5\n]])
local CONSTNUMPATTERN2 = regex.compile([[\n  const [0-9]+ num 0\.1\n]])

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
    for partmatch in PARTPATTERN:each(within or "") do
        local part = partmatch.text
        dir = dir .. "/" .. part
        assert(fs.mkdir(dir))
    end
    files["nupp.lua"] = files["nupp.lua"] or 'return {include = {"."}}\n'
    for name, source in pairs(files) do
        assert(fs.writeFile(dir .. "/" .. name, source))
    end

    return dir, top
end

local function inspected(files, name, text, within)
    local dir, top = project(files, within)
    local ok, result, problem = pcall(coreinspect.inspect, dir, dir .. "/" .. name, text)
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
            test.eq(
                LISTSTHECHUNKANDEACHFUNCTIONWITHMONOTONICPROGRAMCOUNTERSPATTERN:find(ins.text)?.:get(1),
                ins.op,
                "the text opens with the opcode"
            )
            assert(ids[ins.op], "an opcode is one of the core's: " .. ins.op)
            assert(ins.line == nil or ins.line >= 1, "a line is a line of the file")
        end
    end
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
    for rowmatch in LINEPATTERN:each(aligned) do
        local row = rowmatch:get(1)
        if row:sub(1, 2) ~= "  " then
            rows[#rows + 1] = row
        end
    end
    test.eq(#rows, 10, "one folded row per source line")
    assert(THELISTINGRENDERSUNCHANGEDPATTERN:test(rows[4]), "the loop body's row holds an instruction: " .. rows[4])
    test.eq(rows[6], "")
    assert(#mappings > 0)
    local rendered = listing.render(result.functions, SOURCE, {width = 120})
    assert(rendered:has("total = total + value * by"), "the source is echoed")
    assert(MULPATTERN:test(rendered), "beside what it compiled to:\n" .. rendered)
end

function M.theImageMapsItsRowsFromTheRecords()
    local result, problem = inspected({["sample.nupp"] = SOURCE}, "sample.nupp")
    assert(result, problem and problem.message)
    assert(result.image:has("function scale "), "the image holds the function")
    assert(result.image:has("\n  lines "), "with its line table")
    local rows = {}
    for rowmatch2 in LINEPATTERN:each(result.image) do
        local row = rowmatch2:get(1)
        rows[#rows + 1] = row
    end
    local body = false
    for _, entry in ipairs(result.mapping) do
        local row = rows[entry.generatedLine]
        if entry.role == "exact" then
            assert(
                row and THEIMAGEMAPSITSROWSFROMTHERECORDSPATTERN:test(row),
                "an exact entry is an instruction row: " .. tostring(row)
            )
        else
            test.eq(entry.role, "derived")
            assert(row and row:startswith("function "), "a derived entry is a header: " .. tostring(row))
        end
        body = body or entry.sourceLine == 4 and entry.role == "exact" and row:startswith("  Mul ")
    end
    assert(body, "the multiplication's row is mapped to the loop body")
end

function M.aBrokenFileIsRefusedWithItsReason()
    local result, problem = inspected({["broken.nupp"] = "local value: integer = \n"}, "broken.nupp")
    test.eq(result, nil)
    test.eq(problem.stage, "check")
    assert(problem.message:has("broken.nupp:"), "the refusal names the file: " .. problem.message)

    local typed, mistyped = inspected({["typed.nupp"] = "local value: integer = 'text'\nreturn value\n"}, "typed.nupp")
    test.eq(typed, nil)
    test.eq(mistyped.stage, "check")
    assert(mistyped.message:has("typed.nupp:1:"), "a type error names its line: " .. mistyped.message)
end

function M.aMissingFileIsRefusedAsUnread()
    local result, problem = inspected({}, "absent.nupp")
    test.eq(result, nil)
    test.eq(problem.stage, "read")
end

function M.unsavedBufferTextIsWhatGetsListed()
    local result, problem = inspected({["unsaved.nupp"] = "return 'onDisk'\n"}, "unsaved.nupp", "return 'inBuffer'\n")
    assert(result, problem and problem.message)
    assert(result.image:has("inBuffer"), "the buffer's text is what was lowered")
    assert(not result.image:has("onDisk"), "the file on disk is not")
    local hinted = false
    for _, ins in ipairs(result.functions[1].instructions) do
        hinted = hinted or ins.text:has("; \"inBuffer\"")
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
    assert(not result.image:has("function double"), "the required module is not lowered")
end

function M.numberAndBooleanConstantsAreWrittenAsTheirValues()
    local source = "local function pick(x: number, on: boolean): (number, boolean, integer)\n"
        .. "    return x * 2.5 - 0.1, on == true, 7\n"
        .. "end\n"
        .. "return pick\n"
    local result, problem = inspected({["constants.nupp"] = source}, "constants.nupp")
    assert(result, problem and problem.message)
    assert(CONSTNUMPATTERN:test(result.image), "a number constant is written as a number:\n" .. result.image)
    assert(CONSTNUMPATTERN2:test(result.image), "to the digits that name it:\n" .. result.image)
    assert(not result.image:has("\\0000"), "and never as its bytes:\n" .. result.image)
    assert(not result.image:has("\"\""), "a constant with no bytes writes none:\n" .. result.image)
    local hinted = false
    for _, ins in ipairs(named(result.functions, "pick").instructions) do
        hinted = hinted or ins.text:has("; 2.5")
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
    assert(problem.message:has("loose.nupp:1:24: "), "the refusal has line and column: " .. problem.message)
    assert(problem.message:has("undeclaredName"), problem.message)
end

function M.aProjectBelowASrcDirectoryKeepsItsOwnModuleNames()
    local result, problem = inspected({["main.nupp"] = "return 1\n"}, "main.nupp", nil, "src/proj")
    assert(result, problem and problem.message)
    test.eq(result.functions[1].name, "main")
    assert(result.image:has("\n  source main\n"), result.image)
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
    assert(result.image:has("\n  source main\n"), result.image)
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
    assert(not result.image:has("proj"), result.image)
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
