-- What `nupp bc` and the editor's artifacts show of a file: the executable the
-- native core compiles it to, by direct call.
local inspection = require("nupp.tools.coreinspection")
local corebytecode = require("nupp.compiler.vm.corebytecode")
local fs = require("nupp.compiler.fs")
local test = require("assert")

local M = {}

local SOURCE = table.concat({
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
}, "\n") .. "\n"

local function project(files)
    local root = os.tmpname()
    os.remove(root)
    assert(fs.mkdir(root), "made the project directory")
    assert(fs.writeFile(root .. "/nupp.lua", 'return {include = {"."}}\n'))
    for name, text in pairs(files) do
        assert(fs.writeFile(root .. "/" .. name, text))
    end

    return root
end

local function refusal(root, path, text)
    local ok, problem = pcall(inspection.inspect, root, path, text)
    assert(not ok, "the file is refused")

    return tostring(problem)
end

function M.instructionsAreTheCoresWithTheirSourceLines()
    local root = project({["sample.nupp"] = SOURCE})
    local functions, image = inspection.inspect(root, root .. "/sample.nupp")
    local ids = corebytecode.opcodeIds()
    local byName = {}
    for _, fn in ipairs(functions) do
        byName[fn.name] = fn
        for pc, instruction in ipairs(fn.instructions) do
            assert(ids[instruction.op], "a core opcode: " .. tostring(instruction.op))
            test.eq(instruction.pc, pc - 1)
            assert(instruction.text:match("^%d%d%d%d " .. instruction.op), instruction.text)
        end
    end
    local scale = assert(byName.scale, "the function is listed by name")
    test.eq(scale.what, "function")
    test.eq(scale.firstLine, 1)
    test.eq(scale.lastLine, 8)
    local lines = {}
    for _, instruction in ipairs(scale.instructions) do
        if instruction.line then
            lines[instruction.line] = true
        end
    end
    assert(lines[4], "the loop body's arithmetic is on its own line")
    assert(lines[7], "and so is the return")
    assert(not lines[6], "a blank line compiled to nothing")
    assert(image:find("function scale ", 1, true), "the text holds the function")
    assert(image:find("\n  lines ", 1, true), "with its line table")
    local rendered = require("nupp.tools.bytecodelisting").aligned(functions, SOURCE)
    assert(rendered:find("%d%d%d%d Mul"), "the listing formats the core's instructions")
end

function M.theBufferIsCompiledRatherThanTheFileOnDisk()
    local root = project({["unsaved.nupp"] = "return 'onDisk'\n"})
    local _, image = inspection.inspect(root, root .. "/unsaved.nupp", "return 'inBuffer'\n")
    assert(image:find("inBuffer", 1, true), "the buffer's text is what compiled:\n" .. image)
    assert(not image:find("onDisk", 1, true), "the file on disk is not")
end

function M.aRefusalNamesItsPositionAndCode()
    local root = project({})
    local path = root .. "/typed.nupp"
    local checked = refusal(root, path, "local value: integer = 'text'\nreturn value\n")
    assert(checked:find(path .. ":1:", 1, true), "the check's refusal is positioned: " .. checked)
    assert(checked:match(":1:%d+: [%w-]+ "), "with its column and code: " .. checked)
    local syntax = refusal(root, root .. "/broken.nupp", "local value: integer = \n")
    assert(syntax:find(root .. "/broken.nupp:", 1, true), "a syntax error names the file: " .. syntax)
end

return M
