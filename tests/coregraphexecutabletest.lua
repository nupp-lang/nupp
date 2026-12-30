local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local program = require("nupp.compiler.vm.programgraph")
local route = require("nupp.compiler.pe.route")
local executable = require("nupp.compiler.vm.coregraphexecutable")
local bytecode = require("nupp.compiler.vm.corebytecode")
local contracts = require("nupp.compiler.vm.coregraphcontracts")
local framearrays = require("nupp.compiler.vm.framearrays")
local target = require("nupp.compiler.vm.coretarget")
local fs = require("nupp.compiler.fs")
local withVariables = require("tests.helpers.variables").with
local library = require("nupp.compiler.vm.corelibrary")
local copies = require("nupp.compiler.vm.graphcopies")
local graph = require("nupp.compiler.vm.graph")
local localrecord = require("nupp.compiler.vm.localrecord")
local recordscalars = require("nupp.compiler.vm.recordscalars")
local linetable = require("nupp.compiler.vm.linetable")
local M = {}

-- `input` derived for today's interpreter, whose instructions this suite reads.
local function derived(input, version)
    return executable.fromChecked(input, version, nil, false)
end

local function checked(text, profile)
    local path, name = "=core_executable.nupp", "core_executable"
    local parsed = parser.parse(text, path)
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].message)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, path, env, {
        moduleName = name,
        strict = false,
        lints = {["unused-binding"] = "off"}
    })
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", diagnostic.message)
    end
    local inputs = {{name = name, path = path, parsed = parsed, diagnostics = diagnostics}}
    if profile then
        inputs = require("tests.helpers.recordfactory").inputs(inputs, name)
    end
    local p = program.describe(inputs, name)

    return program.compile(p, profile or route.profile())
end

local function recordDecisions(source)
    local result = {}
    local input = checked(source, route.profile({keepRecords = true}))
    for _, body in ipairs(input.graphs) do
        for _, decision in ipairs(localrecord.decisions(body)) do
            result[#result + 1] = decision
        end
    end

    return result
end

local plainPair = [[
local record Pair
    left: integer
    right: integer
end
]]

local function recordBody(source, eliminateRecords)
    local input = checked(source, route.profile({keepRecords = eliminateRecords == false}))
    local owner = program.select(input.catalog, "core_executable", "compute")

    return input, input.graphs[owner.id + 1]
end

local function emittedRecords(input)
    local owner = program.select(input.catalog, "core_executable", "compute")
    local output = derived(input, 8).functions[owner.id + 1]
    local allocations = 0
    for _, instruction in ipairs(output.instructions) do
        if instruction[1] == "NewTable" then
            allocations = allocations + 1
        end
    end

    return allocations, output.code
end

local function frameArrayInput()
    return checked(
        [[
local function compute(key: any, left: any, right: any): any
    local items: {any} = {left, right}
    return items[key]
end
return compute(1, 17, 31)
]],
        route.profile()
    )
end

function M.reservesFrameArraySlotsForAProvenDynamicRead()
    local input = frameArrayInput()
    local owner = program.select(input.catalog, "core_executable", "compute")
    local normalized = contracts.normalize(input, 8)
    local g = normalized.graphs[owner.id + 1]
    local block = g.blocks[1]
    local proof = nil
    for at, op in ipairs(block.op) do
        if op == "NewTable" then
            proof = framearrays.prove(g, block, at, false, bytecode.FRAME_ARRAY_LIMIT)
        end
    end
    assert(proof)
    test.eq(proof.size, 2)

    local snapshot = target.capture()
    input.catalog.runtimeTarget = snapshot
    local output = derived(input, 8).functions[owner.id + 1]
    local read, allocation = nil, false
    for _, instruction in ipairs(output.instructions) do
        if instruction[1] == "FrameGet" then
            read = instruction
        elseif instruction[1] == "NewTable" then
            allocation = true
        end
    end
    if framearrays.enabled and target.supports(snapshot, "FrameGet", bytecode.coreOnly().FrameGet) then
        assert(read and not allocation)
        test.eq(read[5], 2)
        test.eq(read[6], 1)
        assert(read[4] + read[5] <= output.copyScratch)
        assert(read[4] + read[5] <= output.valueCount - 4)
    else
        assert(allocation and not read)
    end
end

function M.derivationUsesTheTargetsCapturedFacts()
    if not framearrays.enabled then
        test.suite.skip("needs frame arrays")
    end
    local codec = require("nupp.compiler.project.nativeplaincodec")
    local opcode = bytecode.coreOnly().FrameGet
    local before = codec.encode({dispatch = {[opcode + 1] = "FrameGet"}})
    local after = codec.encode({dispatch = {[opcode + 1] = "Invalid"}})
    local path = os.tmpname()
    withVariables({NUPP_CORE_RUNTIME_FACTS = path, NUPP_CORE_SELF_BUILD_TARGET = false}, function()
        assert(fs.writeFile(path, before))
        local input = frameArrayInput()
        local owner = program.select(input.catalog, "core_executable", "compute")
        input.catalog.runtimeTarget = target.capture()
        assert(fs.writeFile(path, after))

        local function emitsFrameRead()
            local output = derived(input, 8).functions[owner.id + 1]
            for _, instruction in ipairs(output.instructions) do
                if instruction[1] == "FrameGet" then
                    return true
                end
            end

            return false
        end

        test.eq(emitsFrameRead(), true)
        input.catalog.runtimeTarget = target.capture()
        test.eq(emitsFrameRead(), false)
    end)
    os.remove(path)
end

function M.keepsAnArrayThatMayEscapeOnTheHeap()
    local input = checked(
        [[
local function compute(key: any, observe: function({any}): nil): any
    local left, right = 17, 31
    local items: {any} = {left, right}
    observe(items)
    return items[key]
end
return compute(1, function(_: {any}): nil end)
]],
        route.profile()
    )
    local owner = program.select(input.catalog, "core_executable", "compute")
    local output = derived(input, 8).functions[owner.id + 1]
    local allocations = 0
    for _, instruction in ipairs(output.instructions) do
        assert(instruction[1] ~= "FrameGet")
        if instruction[1] == "NewTable" then
            allocations = allocations + 1
        end
    end
    test.eq(allocations, 1)
end

-- Whether the attached runtime dispatches the data stack opcodes. A runtime
-- the trunk's builder lowered (a pull request's first stage) dispatches only
-- the opcodes that builder knew, so an array stays a table there.
local function taskStacksDispatched()
    if not framearrays.taskStacks then
        return false
    end
    local snapshot = target.capture()
    for _, name in ipairs({"DataNew", "DataPut", "DataGet"}) do
        if not target.supports(snapshot, name, assert(bytecode.coreOnly()[name])) then
            return false
        end
    end

    return true
end

-- Twenty elements are more than the frame's private slots hold, so the
-- proven array is reserved on the task's data stack and its last read pops it.
function M.reservesALongProvenArrayOnTheTaskDataStack()
    local elements = {}
    for index = 1, 20 do
        elements[index] = index % 2 == 0 and "left" or "right"
    end
    local input = checked(
        (
            [[
local function compute(key: any, left: any, right: any): any
    local items: {any} = {%s}
    return items[key]
end
return compute(1, 17, 31)
]]
        ):format(table.concat(elements, ", ")),
        route.profile()
    )
    local owner = program.select(input.catalog, "core_executable", "compute")
    local output = derived(input, 8).functions[owner.id + 1]
    local counts, reserve, read = {}, nil, nil
    for _, instruction in ipairs(output.instructions) do
        counts[instruction[1]] = (counts[instruction[1]] or 0) + 1
        if instruction[1] == "DataNew" then
            reserve = instruction
        elseif instruction[1] == "DataGet" then
            read = instruction
        end
    end
    assert(not counts.FrameGet)
    if taskStacksDispatched() then
        assert(reserve and read and not counts.NewTable and not counts.SetIdx)
        test.eq(reserve[3], 20)
        test.eq(counts.DataPut, 20)
        test.eq(read[3], reserve[2])
        test.eq(read[5], 20)
        test.eq(read[6], 1)
    else
        test.eq(counts.NewTable, 1)
        assert(not reserve and not read)
    end
end

-- The same array passed to a call may escape, so it stays a table, while
-- one that cannot escape beside it goes on the task's data stack.
function M.keepsALongArrayThatMayEscapeOnTheHeap()
    local elements = {}
    for index = 1, 20 do
        elements[index] = "item"
    end
    local input = checked(
        (
            [[
local function compute(key: any, item: any, observe: function({any}): nil): any
    local items: {any} = {%s}
    observe(items)
    return items[key]
end
local function kept(key: any, item: any): any
    local items: {any} = {%s}
    return items[key]
end
return compute(1, 17, function(_: {any}): nil end), kept(1, 17)
]]
        ):format(table.concat(elements, ", "), table.concat(elements, ", ")),
        route.profile()
    )
    local functions = derived(input, 8).functions

    local function counts(name)
        local owner = program.select(input.catalog, "core_executable", name)
        local found = {}
        for _, instruction in ipairs(functions[owner.id + 1].instructions) do
            found[instruction[1]] = (found[instruction[1]] or 0) + 1
        end

        return found
    end

    local escaping = counts("compute")
    assert(not escaping.DataNew and not escaping.DataGet)
    test.eq(escaping.NewTable, 1)
    local stacked = counts("kept")
    if taskStacksDispatched() then
        test.eq(stacked.DataNew, 1)
        assert(not stacked.NewTable)
    else
        test.eq(stacked.NewTable, 1)
    end
end

function M.localRecordScalarsRemoveStorageAndCaptureEachReadAtItsUse()
    local source = plainPair
        .. [[
local function compute(a: integer, b: integer): integer
    local p = Pair(left = a, right = b)
    local before = p.left
    local alias = p
    alias.left = 3
    return before * 10 + p.left
end
return compute(2, 3)
]]
    local baseline, allowed = recordBody(source, false)
    local candidate, lowered = recordBody(source)
    test.eq(emittedRecords(baseline), 1)
    test.eq(emittedRecords(candidate), 0)
    assert(#lowered.blocks[1].op < #allowed.blocks[1].op)
    local reads, updated = {}
    for at, op in ipairs(lowered.blocks[1].op) do
        assert(op ~= "NewTable" and op ~= "LibCall" and op ~= "GetIdx" and op ~= "SetIdx")
        if op == "Move" then
            reads[#reads + 1] = lowered.blocks[1].args[at][1]
        end
        if op == "K" and tostring(lowered.constants[lowered.blocks[1].args[at][1] + 1].value) == "3" then
            updated = lowered.blocks[1].dst[at]
        end
    end
    test.eq(reads[1], 1)
    test.eq(reads[2], assert(updated))

    local decision = localrecord.decisions(allowed)[1]
    decision.site.initializers[1] = "unknown"
    local edits, rejected = recordscalars.plan(allowed, {decision})
    test.eq(edits, nil)
    test.eq(rejected[1], decision)
end

function M.localRecordScalarsPreserveRuntimeFieldChecksInOneBlock()
    local source = plainPair
        .. [[
local function compute(supplied: any): any
    local p = Pair(left = 2, right = 3)
    p.left = supplied as integer
    return p.left
end
return compute("wrong")
]]
    local before, beforeCode = emittedRecords(recordBody(source, false))
    local after, afterCode = emittedRecords(recordBody(source))
    test.eq(before, 1)
    test.eq(after, 1)
    test.eq(afterCode, beforeCode)
end

function M.localRecordScalarsKeepTheRefusedBodyByteIdentical()
    local source = plainPair
        .. [[
local function compute(a: integer, key: string): any
    local p = Pair(left = a, right = 3)
    local dynamic: any = p
    return dynamic[key]
end
return compute(2, "right")
]]
    local before, beforeCode = emittedRecords(recordBody(source, false))
    local after, afterCode = emittedRecords(recordBody(source))
    test.eq(before, 1)
    test.eq(after, 1)
    test.eq(afterCode, beforeCode)
end

function M.localRecordScalarsCarryFieldUpdatesAcrossBranchJoins()
    local source = plainPair
        .. [[
local function compute(choice: boolean, a: integer, b: integer): integer
    local p = Pair(left = a, right = b)
    local alias = p
    local before = alias.left
    if choice then
        alias.left = 3
    else
        p.right = 2
    end
    return before * 100 + p.left * 10 + alias.right
end
return compute(true, 2, 3), compute(false, 2, 3)
]]
    test.eq(emittedRecords(recordBody(source, false)), 1)
    test.eq(emittedRecords(recordBody(source)), 0)
end

function M.localRecordScalarsPreserveRuntimeFieldChecksAcrossBranches()
    local source = plainPair
        .. [[
local function compute(choice: boolean, supplied: any): integer
    local p = Pair(left = 2, right = 3)
    if choice then
        p.left = supplied as integer
    end
    return p.left
end
return compute(true, 4), compute(false, "wrong")
]]
    local before, beforeCode = emittedRecords(recordBody(source, false))
    local after, afterCode = emittedRecords(recordBody(source))
    test.eq(before, 1)
    test.eq(after, 1)
    test.eq(afterCode, beforeCode)
end

function M.localRecordScalarsKeepSeparateIdentitiesAtABranchJoin()
    local source = plainPair
        .. [[
local function compute(choice: boolean, a: integer, b: integer): integer
    local first = Pair(left = a, right = b)
    local second = Pair(left = b, right = a)
    local selected = first
    if choice then
        selected = second
    end
    return selected.left
end
return compute(true, 2, 3), compute(false, 2, 3)
]]
    local before, beforeCode = emittedRecords(recordBody(source, false))
    local after, afterCode = emittedRecords(recordBody(source))
    test.eq(before, 2)
    test.eq(after, 2)
    test.eq(afterCode, beforeCode)
end

function M.localRecordScalarsCarryFieldsThroughAWhileLoop()
    local source = plainPair
        .. [[
local function compute(trips: integer): integer
    local p = Pair(left = 2, right = 3)
    local alias = p
    local i: integer = 0
    while i < trips do
        local previousLeft = alias.left
        p.left = p.right + i
        alias.right = previousLeft + 1
        i = i + 1
    end
    return alias.left * 100 + p.right
end
return compute(0), compute(1), compute(4)
]]
    test.eq(emittedRecords(recordBody(source, false)), 1)
    test.eq(emittedRecords(recordBody(source)), 0)
end

function M.localRecordScalarsResetFreshFieldsEachIteration()
    local source = plainPair
        .. [[
local function compute(trips: integer): integer
    local total: integer = 0
    local i: integer = 0
    while i < trips do
        local even = i % 2 == 0
        local p = Pair(left = i + 2, right = i + 3)
        local alias = p
        if even then
            alias.left = p.right + 5
        else
            p.right = alias.left - 1
        end
        total = total + p.left * 10 + alias.right
        i = i + 1
    end
    return total
end
return compute(0), compute(1), compute(4)
]]
    test.eq(emittedRecords(recordBody(source, false)), 1)
    test.eq(emittedRecords(recordBody(source)), 0)
end

function M.localRecordScalarsKeepDifferentIterationsSeparate()
    local source = plainPair
        .. [[
local function compute(trips: integer): integer
    local previous: Pair? = nil
    local total: integer = 0
    local i: integer = 0
    while i < trips do
        local current = Pair(left = i + 2, right = i + 3)
        if i > 0 then
            local prior = previous as Pair
            prior.left = prior.left + 10
            total = total + prior.left * 10 + current.left
        end
        previous = current
        i = i + 1
    end
    return total
end
return compute(0), compute(1), compute(4)
]]
    local before, beforeCode = emittedRecords(recordBody(source, false))
    local after, afterCode = emittedRecords(recordBody(source))
    test.eq(before, 1)
    test.eq(after, 1)
    test.eq(afterCode, beforeCode)
end

local function allocates(block)
    for _, op in ipairs(block.op) do
        if op == "NewTable" then
            return true
        end
    end

    return false
end

local function canAllocate(body, id, visited)
    if visited[id] then
        return false
    end
    visited[id] = true
    local block = body.blocks[id]
    if allocates(block) then
        return true
    end
    for _, edge in ipairs(block.term.edges) do
        if canAllocate(body, edge.target, visited) then
            return true
        end
    end

    return false
end

local function checkConditionalRecord(source)
    local baseline, before = recordBody(source, false)
    local candidate, after = recordBody(source)
    test.eq(emittedRecords(baseline), 1)
    test.eq(emittedRecords(candidate), 1)
    test.eq(allocates(before.blocks[1]), true)
    test.eq(allocates(after.blocks[1]), false)
    local branch = after.blocks[1].term
    test.eq(branch.kind, "branch")
    test.eq(canAllocate(after, branch.edges[1].target, {}), true)
    test.eq(canAllocate(after, branch.edges[2].target, {}), false)
end

function M.localRecordScalarsMaterializeOnlyWhenReturningAliases()
    checkConditionalRecord(
        plainPair
        .. [[
local function compute(escape: boolean, value: integer): (integer, any, any)
    local p = Pair(left = value, right = 3)
    local alias = p
    if escape then
        return alias.right, p, alias
    end
    return p.left, nil, nil
end
return compute(true, 2)
]]
    )
end

function M.localRecordScalarsMaterializeOnlyWhenPassingAliasesToACallback()
    checkConditionalRecord(
        plainPair
        .. [[
local function compute(escape: boolean, callback: function(any, any): integer): integer
    local p = Pair(left = 2, right = 3)
    local alias = p
    if escape then
        return callback(p, alias)
    end
    return alias.right
end
return compute(true, function(a: any, b: any): integer
    if a == b then
        return a.left
    end
    return -1
end)
]]
    )
end

function M.localRecordScalarsMaterializeOnlyWhenPublishingAliases()
    checkConditionalRecord(
        plainPair
        .. [[
local function compute(escape: boolean, sink: {Pair}): integer
    local p = Pair(left = 2, right = 3)
    local alias = p
    if escape then
        sink[1] = p
        sink[2] = alias
        alias.left = 4
        return p.left
    end
    return p.right
end
return compute(true, {})
]]
    )
end

function M.localRecordScalarsMaterializeBeforeSuspension()
    local source = plainPair
        .. [[
local function compute(pause: boolean): integer
    local p = Pair(left = 2, right = 3)
    local alias = p
    if pause then
        coroutine.yield(7)
        alias.left = 4
        return p.left
    end
    return p.right
end
return compute(false)
]]
    local baseline, before = recordBody(source, false)
    local candidate, after = recordBody(source)
    test.eq(emittedRecords(baseline), 2)
    test.eq(emittedRecords(candidate), 2)
    local allocationLine
    for at, op in ipairs(before.blocks[1].op) do
        if op == "NewTable" then
            allocationLine = before.positions[before.blocks[1].pos[at]].line
        end
    end
    assert(allocationLine)
    test.eq(allocates(after.blocks[1]), false)
    local branch = after.blocks[1].term
    test.eq(branch.kind, "branch")
    local suspended = after.blocks[branch.edges[1].target]
    local allocations, suspension = {}, nil
    for at, op in ipairs(suspended.op) do
        if op == "NewTable" then
            allocations[#allocations + 1] = at
        elseif op == "LibCall" and library.split(suspended.args[at][1]) == library.id("COROUTINE_YIELD") then
            suspension = at
        end
    end
    test.eq(#allocations, 2)
    test.eq(after.positions[suspended.pos[allocations[1]]].line, allocationLine)
    assert(suspension and allocations[2] < suspension)
    test.eq(canAllocate(after, branch.edges[2].target, {}), false)
end

function M.localRecordScalarsRefuseIdentityObservationBeforeMaterialization()
    local source = plainPair
        .. [[
local function compute(escape: boolean, other: any): (boolean, any)
    local p = Pair(left = 2, right = 3)
    if escape then
        return p == other, p
    end
    return false, nil
end
return compute(true, nil)
]]
    local before, beforeCode = emittedRecords(recordBody(source, false))
    local after, afterCode = emittedRecords(recordBody(source))
    test.eq(before, 1)
    test.eq(after, 1)
    test.eq(afterCode, beforeCode)
end

function M.localRecordAdmissionTracksAliasesAndEndsAtTheLastUse()
    local plans = recordDecisions(
        plainPair
        .. [[
local function compute(a: integer, b: integer): integer
    local p = Pair(left = a, right = b)
    local alias = p
    alias.left = a + 1
    local result = p.left * 10 + alias.right
    local next = Pair(left = 2, right = 3)
    return result + next.right
end
return compute(2, 3)
]]
    )
    test.eq(#plans, 2)
    local first, second = plans[1], plans[2]
    test.eq(first.reason, nil)
    test.eq(second.reason, nil)
    test.eq(first.site.block, second.site.block)
    test.eq(first.definition, first.site.block.dst[first.site.at])
    test.eq(second.definition, second.site.block.dst[second.site.at])
    assert(first.definition ~= second.definition)
    assert(first.last < second.site.at)
    test.eq(#first.fields, 3)
    test.eq(first.fields[1].name, "left")
    test.eq(first.fields[1].write, true)
    test.eq(first.fields[2].name, "left")
    test.eq(first.fields[3].name, "right")
    test.eq(first.fields[3].at, first.last)
end

function M.localRecordAdmissionRefusesObservableUses()
    local cases = {
        {
            "publication",
            [[
local points: {Pair} = {}
local p = Pair(left = 2, right = 3)
points[1] = p
return points[1].left
]]
        },
        {
            "dynamic field",
            [[
local function run(key: string): any
    local p = Pair(left = 2, right = 3)
    local dynamic: any = p
    return dynamic[key]
end
return run("left")
]]
        },
        {
            "identity",
            [[
local function compare(other: any): boolean
    local p = Pair(left = 2, right = 3)
    return p == other
end
return compare(nil)
]]
        },
        {
            "suspension",
            [[
local function pending(): integer
    local p = Pair(left = 2, right = 3)
    coroutine.yield(nil)
    return p.left
end
return pending
]]
        },
        {
            "call while live",
            [[
local function run(callback: function(): nil): integer
    local p = Pair(left = 2, right = 3)
    callback()
    return p.left
end
return run(function(): nil end)
]]
        },
        {
            "unproved record class exposure",
            [[
(Pair as any).__gc = function(): nil end
local p = Pair(left = 2, right = 3)
return p.left
]]
        }
    }
    for _, item in ipairs(cases) do
        local plans = recordDecisions(plainPair .. item[2])
        test.eq(#plans, 1, item[1])
        test.eq(plans[1].reason, item[1])
    end
end

function M.localRecordAdmissionRequiresAnUnobservableClassAndAllowsDeadTransport()
    local after = recordDecisions(
        plainPair
        .. [[
local function run(callback: function(): nil): integer
    local p = Pair(left = 2, right = 3)
    local result = p.left
    callback()
    return result
end
return run(function(): nil end)
]]
    )
    test.eq(#after, 1)
    test.eq(after[1].reason, nil)

    local shared = recordDecisions(
        plainPair
        .. [[
local function measure(): integer
    local p = Pair(left = 2, right = 3)
    return p.left
end
local function publish(): Pair
    return Pair(left = 5, right = 6)
end
return measure(), publish()
]]
    )
    test.eq(#shared, 2)
    test.eq(shared[1].reason, "unproved record class exposure")
    test.eq(shared[2].reason, "publication")
end

function M.consumedStructUpdatesItsOriginalStorage()
    local source = [[
local struct Point
    x: int32
    y: int32
end

local function dispose(takes _: Point): nil end

local type Owner = affine(Point, dispose)

local function create(): Owner
    return Point(7, 9)
end

local function update(takes source: Point): Owner preserves source
    local sum = source.x + source.y
    source.x = source.y
    source.y = sum
    return source
end

local original = create()
local moved = update(original)
local answer = moved.x * 100 + moved.y
own.drop(moved)
return answer
]]
    local input = checked(source, route.profile())
    local library = require("nupp.compiler.vm.corelibrary")
    local allocation = library.id("STRUCT_NEW")
    local copying = library.id("STORAGE_COPY")
    local store = library.id("STORAGE_STORE")
    local allocations, writes = 0, 0
    local sourceParameter = 1
    local update
    for _, body in ipairs(input.graphs) do
        if body.name == "update" then
            update = body
        end
        for _, block in ipairs(body.blocks) do
            for at, op in ipairs(block.op) do
                if op == "LibCall" then
                    local args = block.args[at]
                    if args[1] == allocation then
                        test.eq(body.name, "create")
                        allocations = allocations + 1
                    elseif body.name == "update" then
                        assert(args[1] ~= copying, "struct update emitted a storage copy")
                        if args[1] == store then
                            test.eq(args[2], sourceParameter)
                            writes = writes + 1
                        end
                    end
                end
            end
        end
    end
    test.eq(allocations, 1)
    test.eq(writes, 2)
    test.eq(assert(update).nparams, 1)
    local entry = update.blocks[1]
    test.eq(entry.term.kind, "return")
    test.eq(entry.term.value, sourceParameter)

    local afterMove = source:gsub("return answer", "return answer + original.x")
    local path = "=struct_move.nupp"
    local diagnostics = checker.check(
        parser.parse(afterMove, path),
        path,
        environment.new(".", {
            memoryOnly = true,
            cache = false,
            nativeCompilerServices = false
        }),
        {moduleName = "struct_move", strict = false}
    )
    test.eq(#diagnostics, 1)
    test.eq(diagnostics[1].code, "NUPP2601")
end

local function refuses(action, message)
    local ok, problem = pcall(action)
    test.eq(ok, false)
    assert(tostring(problem):find(message, 1, true), tostring(problem))
end

local function identity(kind, value)
    return checked(
        "local function identity(value: "
        .. kind
        .. "): "
        .. kind
        .. " return value end\nreturn identity("
        .. value
        .. ")"
    )
end

function M.completeBooleanAndNilInitializersRetainActualClosureAndCall()
    for _, fixture in ipairs({{"boolean", "true"}, {"nil", "nil"}}) do
        local input = identity(fixture[1], fixture[2])
        local output = derived(input)
        executable.validate(output)
        test.eq(#output.functions, #input.catalog.owners)
        test.eq(output.frameDepth, 2)
        test.eq(output.instanceCapacity, 1)
        local root = output.functions[output.entry + 1]
        test.eq(#root.calls, 1)
        test.eq(root.closureCount, 1)
        local call = root.calls[1]
        test.eq(call.resultSlot, call.argumentBase + 1)
        test.eq(call.wanted, 1)
        test.eq(call.argumentCount, 1)
        test.eq(call.resumePC, call.pc + 1)
        test.eq(root.instructions[call.pc + 1][1], "CallK")
        test.eq(root.code:byte(call.pc * 16 + 4), 1)
        test.eq(root.code:byte(call.pc * 16 + 5), 1)
        test.eq(#root.code, root.instructionCount * 16)
        test.eq(executable.checkedOwner(output, call.target), input.catalog.owners[call.target + 1])
        for _, fn in ipairs(output.functions) do
            assert(fn.copyScratch < fn.callBase and fn.callBase + 1 < fn.valueCount)
            assert(fn.valueCount <= 250)
            for _, instruction in ipairs(fn.instructions) do
                assert(instruction[1] ~= "RetNil")
            end
        end
    end
end

function M.discardedResultsStillReserveOneSlotAndPreserveCalls()
    local output = derived(
        checked(
            [[
local function identity(value: boolean): boolean return value end
identity(false)
return identity(true)
]]
        )
    )
    local root = output.functions[output.entry + 1]
    test.eq(#root.calls, 2)
    test.eq(root.calls[1].discarded, true)
    test.eq(root.calls[2].discarded, false)
    for _, call in ipairs(root.calls) do
        test.eq(call.wanted, 1)
        test.eq(call.resultSlot, root.callBase + 1)
    end
end

function M.liveThroughValuesStayOutsideCallWindow()
    local output = derived(
        checked(
            [[
local function identity(value: boolean): boolean return value end
local held = identity(true)
identity(false)
return held
]]
        )
    )
    local root = output.functions[output.entry + 1]
    local call = root.calls[2]
    local answer = root.instructions[#root.instructions]
    test.eq(answer[1], "Ret")
    local kept = 0
    for pc, instruction in ipairs(root.instructions) do
        if instruction[1] == "Move" and instruction[2] == answer[2] then
            test.eq(instruction[3], call.resultSlot)
            assert(pc <= call.pc, "held before the second call")
            kept = kept + 1
        end
    end
    test.eq(kept, 1)
    assert(answer[2] < root.callBase, "held outside the call's window")
end

function M.parallelCopiesPreserveCyclesDuplicatesAndIdentity()
    local moves = copies.schedule({1, 2, 3, 4}, {2, 1, 1, 4}, 5)
    local words = {"first", "second", "third", "fourth"}
    for _, move in ipairs(moves) do
        words[move[1]] = words[move[2]]
    end
    test.eq(words[1], "second")
    test.eq(words[2], "first")
    test.eq(words[3], "first")
    test.eq(words[4], "fourth")
    test.eq(#moves, 4)
    refuses(
        function()
            copies.schedule({1}, {5}, 5)
        end,
        "scratch overlaps"
    )
end

-- base-passes: it covers the lowering that stays, which no test held to this.
function M.stagedCapturesKeepTheirClosuresSourceLine()
    local input = checked(
        [[
local function make(left: string, right: string, hold: function(any): nil): nil
    hold(left)
    hold(function(): string return left .. right end)
    hold(right)
    hold(
        function(): string
            return right .. left
        end
    )
end
return make
]]
    )
    local owner = program.select(input.catalog, "core_executable", "make")
    local output = derived(input, 8).functions[owner.id + 1]
    local found = {}
    for pc, instruction in ipairs(output.instructions) do
        if instruction[1] == "NewClosure" then
            local base, count = instruction[4], instruction[5]
            test.eq(count, 2)
            found[#found + 1] = linetable.at(output.lines, pc)
            -- Each capture is moved into the window just before its closure.
            for index = 1, count do
                local at = pc - count + index - 1
                local move = output.instructions[at]
                test.eq(move[1], "Move")
                test.eq(move[2], base + index)
                test.eq(linetable.at(output.lines, at), linetable.at(output.lines, pc), "capture " .. index .. " of the closure at " .. pc)
                test.eq(output.positions[at], output.positions[pc])
            end
        end
    end
    test.eq(table.concat(found, " "), "3 6")
end

function M.absentReturnsRefuseIncludingUnusedCatalogOwners()
    refuses(
        function()
            derived(checked("local function unused(): nil return end\nreturn true"))
        end,
        "return values"
    )
end

function M.flaggedArgumentCountsAndPhysicalOverflowRefuse()
    local params, args = {}, {}
    for index = 1, 64 do
        params[index], args[index] = "p" .. index .. ": boolean", "true"
    end
    refuses(
        function()
            derived(
                checked(
                    "local function many(" .. table.concat(
                        params,
                        ","
                    ) .. "): boolean return p1 end\nreturn many(" .. table.concat(args, ",") .. ")"
                )
            )
        end,
        "capacity"
    )
    -- Slots are reused after a value's last use, so overflow needs that many
    -- values live at once: every local is transported through the join.
    -- Lua allows 200 active locals, so the widest live set is 63 parameters
    -- plus 190 locals transported through one join, each computed
    -- from a parameter.
    local wide, locals, actual, names = {}, {}, {}, {}
    for index = 1, 63 do
        wide[index], actual[index] = "p" .. index .. ": boolean", "true"
    end
    for index = 1, 190 do
        locals[index] = "local v" .. index .. " = not p" .. (index - 1) % 63 + 1
        names[index] = "v" .. index
    end
    refuses(
        function()
            derived(
                checked(
                    "local function wide(" .. table.concat(
                        wide,
                        ", "
                    ) .. "): boolean\n" .. table.concat(
                        locals,
                        "\n"
                    ) .. "\nif p1 then v1 = false end\nreturn " .. table.concat(
                        names,
                        " and "
                    ) .. "\nend\nreturn wide(" .. table.concat(actual, ", ") .. ")"
                ),
                8
            )
        end,
        "physical slots"
    )
    refuses(
        function()
            bytecode.encode({"CallK", 1, 10, 10, 64, 1})
        end,
        "fixed CallK"
    )
    -- Wanting none is wanting every result as one pack.
    assert(bytecode.encode({"CallK", 1, 10, 10, 0, 0}), "an open CallK encodes")
    refuses(
        function()
            bytecode.encode({"CallK", 1, 10, 10, 0, 17})
        end,
        "fixed CallK"
    )
end

function M.byteRecipesBindCanonicalOperandsAndFieldOffsets()
    local call = bytecode.encode({"CallK", 7, 10, 10, 3, 1})
    local desc = bytecode.describe("CallK")
    test.eq(call:byte(1), desc.id)
    test.eq(call:byte(2), 10)
    test.eq(call:byte(3), 10)
    test.eq(call:byte(4), 3)
    test.eq(call:byte(5), 1)
    test.eq(call:byte(9), 7)
    local closure = bytecode.encode({"NewClosure", 4, 7, 9, 0})
    test.eq(closure:byte(2), 4)
    test.eq(closure:byte(3), 9)
    test.eq(closure:byte(4), 0)
    test.eq(closure:byte(9), 7)
    local back = bytecode.encode({"Jmp", -1})
    for at = 5, 8 do
        test.eq(back:byte(at), 255)
    end
    refuses(
        function()
            bytecode.encode({"RetNil"})
        end,
        "unsupported final-core encoding"
    )
end

function M.protectedCallsEncodeTheirOptionalSpreadRegister()
    local fixed = bytecode.encode({"PCall", 7, 10, 10, 3, 2})
    local spread = bytecode.encode({"PCall", 7, 10, 10, 3, 2, 9})
    test.eq(fixed:byte(6), 0)
    test.eq(spread:byte(6), 9)
    refuses(
        function()
            bytecode.encode({"PCall", 7, 10, 10, 3, 2, 251})
        end,
        "pack register"
    )
    refuses(
        function()
            bytecode.encode({"PCall", 7, 190, 190, 3, 2, 9})
        end,
        "spread window"
    )
end

function M.copiedOrMutatedExecutableDoesNotRetainCheckedBinding()
    local output = derived(identity("boolean", "true"))
    local fake = {}
    for key, value in pairs(output) do
        fake[key] = value
    end
    refuses(
        function()
            executable.checkedOwner(fake, 0)
        end,
        "unissued executable"
    )
    output.functions[1].code = "changed"
    refuses(
        function()
            executable.validate(output)
        end,
        "metadata changed"
    )
end

-- Values a loop carries are one variable across its edges: each keeps one
-- slot, so the back edge copies nothing (assignSlots' classes).
function M.loopCarriedValuesKeepTheirSlots()
    local source = table.concat(
        {
            "local function scan(text: string, n: integer): number",
            "    local a: number, b: number, c: number, d: number = 0, 0, 0, 0",
            "    local i = 1",
            "    while i <= n do",
            "        local ch = string.byte(text, i)",
            "        if ch == 32 then",
            "            a = a + 1",
            "        elseif ch == 10 then",
            "            b = b + 1",
            "        else",
            "            c = c + ch",
            "        end",
            "        d = d + 1",
            "        i = i + 1",
            "    end",
            "    return a + b + c + d",
            "end",
            "return scan(\"hello world\\n\", 12)"
        },
        "\n"
    )
    local parsed = parser.parse(source, "=core_executable.nupp")
    test.eq(#parsed.errors, 0)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, "=core_executable.nupp", env, {
        moduleName = "core_executable",
        strict = false,
        lints = {["unused-binding"] = "off"}
    })
    local p = program.describe(
        {{name = "core_executable", path = "=core_executable.nupp", parsed = parsed, diagnostics = diagnostics}},
        "core_executable"
    )
    local output = derived(program.compile(p, route.profile()), 8)
    executable.validate(output)
    local loops = 0
    for _, fn in ipairs(output.functions) do
        for at, instruction in ipairs(fn.instructions) do
            if instruction[1] == "Jmp" and instruction[2] < 0 then
                loops = loops + 1
                local moves = 0
                for inside = at + 1 + instruction[2], at do
                    moves = moves + (fn.instructions[inside][1] == "Move" and 1 or 0)
                end
                -- Only the call staging the byte read moves values.
                assert(moves <= 2, "a loop's edges copy carried values: " .. moves .. " moves")
            end
        end
    end
    assert(loops > 0, "the loop jumps back")
end

return M
