-- `@inline` as the program graph sees it: no call of an inlined function is left,
-- in its own file or in one that imports it, and an importer is compiled from the
-- body its module's interface names.
local places = require("helpers.places")
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local program = require("nupp.compiler.vm.programgraph")
local route = require("nupp.compiler.pe.route")
local stubmodules = require("nupp.compiler.vm.stubmodules")
local interfacehash = require("nupp.compiler.project.interfacehash")
local recordfactory = require("helpers.recordfactory")
local M = {}

local SHAPES = [[
module inlining.shapes
const SCALE = 3
@inline
export function scaled(value: integer): integer
    return value * SCALE
end
@inline
export function clamp(value: integer, low: integer, high: integer): integer
    if value < low then
        return low
    elseif value > high then
        return high
    end
    return scaled(value)
end
@inline
export function halves(value: integer): (integer, integer)
    local half = value // 2
    return half, value - half
end
]]

local MAIN = [[
module inlining.main
local shapes = require("inlining.shapes")
const {clamp} = require("inlining.shapes")
export function through(value: integer): integer
    return shapes.clamp(value, 0, 10) + clamp(value, 1, 5)
end
export function several(value: integer): integer
    local a, b = shapes.halves(value)
    return a * 100 + b
end
]]

-- Checks each {name, text} in one environment; answers the modules, the messages
-- of the last one's errors, and the interface digest of the first.
local function checked(sources)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local declared = env.ensureProjectIndex(env).declaredModules
    local modules, messages, digest = {}, {}, nil
    for index, source in ipairs(sources) do
        local path = "=" .. source[1] .. ".nupp"
        local parsed = parser.parse(source[2], path)
        test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].message)
        local diagnostics, moduleType = checker.check(parsed, path, env, {
            moduleName = source[1],
            strict = false,
            lints = {["unused-binding"] = "off"}
        })
        messages = {}
        for _, diagnostic in ipairs(diagnostics) do
            if diagnostic.severity == "error" then
                messages[#messages + 1] = places.line(diagnostic, source[2]) .. " " .. diagnostic.code .. ": " .. diagnostic.message
            end
        end
        declared[source[1]] = true
        env.loaded[source[1]] = {type = moduleType, exports = parsed.moduleExports}
        digest = digest or interfacehash.interfaceHash(moduleType, parsed.moduleExports, nil, nil, source[1])
        modules[index] = {name = source[1], path = path, parsed = parsed, diagnostics = diagnostics}
    end

    return modules, table.concat(messages, "\n"), digest
end

-- What the last of the sources given is refused for.
local function refused(...)
    local _, messages = checked({...})

    return messages
end

local function matches(text, pattern)
    assert(text:find(pattern), ("%q does not match %q"):format(text, pattern))
end

-- The names of the functions module `name` of `catalog` calls.
local function called(catalog, name)
    local names = {}
    for _, call in ipairs(catalog.calls) do
        if call.owner.scope.name == name and call.target ~= nil then
            names[#names + 1] = call.target.name
        end
    end

    return table.concat(names, " ")
end

function M.noCallIsLeftInAnyFile()
    local modules, messages = checked({{"inlining.shapes", SHAPES}, {"inlining.main", MAIN}})
    test.eq(messages, "")
    local catalog = program.describe(recordfactory.inputs(modules, "inlining.main"), "inlining.main")
    test.eq(called(catalog, "inlining.main"), "")
    test.eq(called(catalog, "inlining.shapes"), "")
    local built = program.compile(catalog, route.profile())
    local seen = 0
    for index, owner in ipairs(built.catalog.owners) do
        if owner.kind == "function" and owner.scope.name:match("^inlining%.") then
            seen = seen + 1
            for _, block in ipairs(built.graphs[index].blocks) do
                assert(not (block.term and tostring(block.term.kind):find("Call")), owner.name .. " calls")
                for _, op in ipairs(block.op) do
                    assert(op == "LibCall" or not op:find("Call"), owner.name .. " has " .. op)
                end
            end
        end
    end
    test.eq(seen, 5)
end

function M.anImporterNeedsTheTreeOfTheModule()
    local modules = checked({{"inlining.shapes", SHAPES}, {"inlining.main", MAIN}})
    -- As an interface kept on disk gives them: the bodies stay in the source.
    for _, definition in pairs(modules[1].parsed.moduleExports.valueDefs) do
        definition.inlineDeclaration = nil
    end
    local inputs = recordfactory.inputs(modules, "inlining.main")
    for index, input in ipairs(inputs) do
        if input.name == "inlining.shapes" then
            inputs[index] = stubmodules.forModule({name = input.name, path = input.path, loads = {}, exported = 3})
        end
    end
    local ok, problem = pcall(program.describe, inputs, "inlining.main")
    test.eq(ok, false)
    test.eq(stubmodules.needed(problem), "inlining.shapes")
end

function M.aBodyIsPartOfItsModulesInterface()
    local function digest(text)
        local _, messages, found = checked({{"inlining.shapes", text}})
        test.eq(messages, "")

        return found
    end

    local before = digest(SHAPES)
    test.eq(digest((SHAPES:gsub("local half", "-- A comment.\n    local half"))), before)
    local body = SHAPES:gsub("return low\n", "return low + 1\n")
    assert(digest(body) ~= before, "a body edit keeps the interface")
    local constant = SHAPES:gsub("SCALE = 3", "SCALE = 4")
    assert(digest(constant) ~= before, "a constant's edit keeps the interface")
    -- Without `@inline` a body is no one else's business.
    test.eq(digest((body:gsub("@inline\n", ""))), digest((SHAPES:gsub("@inline\n", ""))))
end

function M.anExportedBodyReadsNothingPrivate()
    local function body(text)
        return refused({"inlining.private", "module inlining.private\n" .. text})
    end

    matches(
        body("local count: integer = 0\n@inline\nexport function f(): integer\nreturn count\nend"),
        "^5 NUPP2158: .*reads count"
    )
    matches(body("local function g(): nil end\n@inline\nexport function f(): nil\ng()\nend"), "^5 NUPP2158: .*reads g")
    test.eq(body("@inline\nexport function f(x: integer): string\nreturn tostring(math.max(x, 1))\nend"), "")
end

function M.anImportedInlineFunctionIsOnlyCalled()
    local head = 'module inlining.uses\nlocal shapes = require("inlining.shapes")\n'

    local function uses(text)
        return refused({"inlining.shapes", SHAPES}, {"inlining.uses", head .. text})
    end

    matches(uses("local f = shapes.scaled\nprint(f(1))"), "^3 NUPP2158: .*not used as a value")
    matches(
        uses('const {scaled} = require("inlining.shapes")\nprint(pcall(scaled, 1))'),
        "^4 NUPP2158: .*not used as a value"
    )
    matches(uses("print(shapes.halves(3))"), "^3 NUPP2158: .*gives 2 results")
    test.eq(uses("print((shapes.halves(3)), shapes.scaled(2))"), "")
end

return M
