local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local cst = require("nupp.compiler.syntax.cst")
local executable = require("nupp.compiler.vm.coregraphexecutable")
local fs = require("nupp.compiler.fs")

local regex = require("regex")
local ROOTPATTERN = regex.compile([=[(?s)^@(.*)[/\\]]=])
local ROOT = fs.absolute(assert(ROOTPATTERN:find(debug.getinfo(1, "S").source)?.:get(1)) .. "/..")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local program = require("nupp.compiler.vm.programgraph")
local route = require("nupp.compiler.pe.route")
local graph = require("nupp.compiler.vm.graph")
local contracts = require("nupp.compiler.vm.coregraphcontracts")
local semantic = require("nupp.compiler.vm.coregraphverify")
local recordfactory = require("helpers.recordfactory")
local M = {}

local function compile(text, sourcePath, profile)
    local path = sourcePath or "=guest_branch_fixture.nupp"
    local parsed = parser.parse(text, path)
    local name = cst.declaredModule(parsed.root) or "guest_branch_fixture"
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, path, env, {
        moduleName = name,
        strict = false,
        lints = {["unused-binding"] = "off"}
    })
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", diagnostic.msg)
    end
    local catalog = recordfactory.describe(
        {{name = name, path = path, parsed = parsed, diagnostics = diagnostics}},
        name
    )

    return program.compile(catalog, profile or route.profile())
end

local function accept(text, path, profile, version)
    local complete = compile(text, path, profile)
    for _, g in ipairs(complete.graphs) do
        graph.verify(g)
        graph.prune(g)
        graph.verify(g)
    end
    local normalized = contracts.normalize(complete, version or 8)
    semantic.semantic(normalized)

    return complete, normalized
end

local function ownerGraph(complete, name)
    for _, owner in ipairs(complete.catalog.owners) do
        if owner.name == name then
            return complete.graphs[owner.id + 1]
        end
    end
    error("missing checked fixture owner " .. name)
end

local function terms(g, kind)
    local found = {}
    for _, block in ipairs(g.blocks) do
        if block.term.kind == kind then
            found[#found + 1] = {block = block, term = block.term}
        end
    end

    return found
end

-- The constant or parameter that graph `g` returns once it takes `edge`,
-- through every jump after it.
local function answers(g, edge)
    while true do
        local block = g.blocks[edge.target]
        if block.term.kind == "return" then
            local value = block.term.value
            for index, param in ipairs(block.params) do
                if param == value then
                    value = edge.args[index]
                end
            end
            for _, made in ipairs(g.blocks) do
                for at, dst in ipairs(made.dst) do
                    if dst == value and made.op[at] == "K" then
                        local constant = g.constants[made.args[at][1] + 1]
                        return constant.kind, constant.value
                    elseif dst == value and made.op[at] == "Nil" then
                        return "nil"
                    end
                end
            end

            return "value", value
        end
        assert(block.term.kind == "jump", "the edge leads to another decision")
        local next = block.term.edges[1]
        local passed = {}
        for index, arg in ipairs(next.args) do
            passed[index] = arg
            for at, param in ipairs(block.params) do
                if param == arg then
                    passed[index] = edge.args[at]
                end
            end
        end
        edge = {target = next.target, args = passed}
    end
end

-- The operation that makes value `wanted` of graph `g`, past each pair of
-- `Not` a condition's truth is made with, and whether one more negates it.
local function tested(g, wanted)
    local made = {}
    for _, block in ipairs(g.blocks) do
        for at, dst in ipairs(block.dst) do
            made[dst] = {op = block.op[at], args = block.args[at]}
        end
    end
    local negated = false
    while made[wanted] and made[wanted].op == "Not" do
        wanted = made[wanted].args[1]
        negated = not negated
    end

    return made[wanted], negated, wanted
end

local function refuses(action, expected)
    local ok, problem = pcall(action)
    test.eq(ok, false)
    assert(tostring(problem):has(expected), tostring(problem))
end

function M.literalBooleanConditionsKeepOnlyTheArmTheyTake()
    for _, condition in ipairs({"true", "false"}) do
        local complete = accept("if " .. condition .. " then return true else return false end")
        local g = complete.graphs[complete.header.entry + 1]
        test.eq(#g.blocks, 1)
        test.eq(answers(g, {target = 1, args = {}}), condition)
    end
end

function M.originalBooleanParameterKeepsItsGlobalIdentity()
    local complete = accept(
        [[
local function choose(flag: boolean): boolean
    if flag then return true else return false end
end
return choose(true)
]]
    )
    local g = ownerGraph(complete, "choose")
    test.eq(g.nparams, 1)
    test.eq(terms(g, "branch")[1].term.value, 1)
    test.eq(g.slots[1], 1)
end

function M.callConditionBranchesFromItsActualContinuation()
    local complete = accept(
        [[
local function identity(value: boolean): boolean return value end
if identity(true) then return true else return false end
]]
    )
    local g = complete.graphs[complete.header.entry + 1]
    local call = terms(g, "invoke")[1].term
    local branch = terms(g, "branch")[1]
    test.eq(call.edges[1].target, branch.block.id)
    test.eq(branch.term.value, call.result)
    test.eq(branch.block.params[1], call.result)
end

function M.elseifCallIsOnlyReachedThroughTheFalseEdge()
    local complete = accept(
        [[
local function identity(value: boolean): boolean return value end
if identity(false) then
    return false
elseif identity(true) then
    return true
else
    return false
end
]]
    )
    local g = complete.graphs[complete.header.entry + 1]
    local calls, branches = terms(g, "invoke"), terms(g, "branch")
    test.eq(#calls, 2)
    test.eq(#branches, 2)
    test.eq(#terms(g, "return"), 3)
    test.eq(branches[1].term.edges[2].target, calls[2].block.id)
    test.eq(calls[2].term.edges[1].target, branches[2].block.id)
end

function M.armCallsJoinTheUpdatedLocalAfterResuming()
    local complete = accept(
        [[
local function choose(flag: boolean): boolean
    local function identity(value: boolean): boolean return value end
    local result: boolean = false
    if flag then result = identity(true) else result = identity(false) end
    return result
end
return choose(true)
]]
    )
    local g = ownerGraph(complete, "choose")
    local calls, returned = terms(g, "invoke"), terms(g, "return")[1]
    test.eq(#calls, 2)
    assert(returned.term.value > g.nparams)
    local joins = 0
    for _, call in ipairs(calls) do
        local resumed = g.blocks[call.term.edges[1].target]
        test.eq(resumed.term.kind, "jump")
        test.eq(resumed.term.edges[1].target, returned.block.id)
        local edge, target = resumed.term.edges[1], returned.block.params
        local carried = false
        for index, value in ipairs(target) do
            if value == returned.term.value then
                test.eq(edge.args[index], call.term.result)
                carried = true
            end
        end
        assert(carried, "arm result did not reach the join")
        joins = joins + 1
    end
    test.eq(joins, 2)
end

function M.elseLessAssignmentJoinsTheUnchangedFalsePath()
    local complete = accept(
        [[
local function choose(flag: boolean): boolean
    local result: boolean = false
    if flag then result = true end
    return result
end
return choose(false)
]]
    )
    local g = ownerGraph(complete, "choose")
    local branches = terms(g, "branch")
    test.eq(#branches, 1)
    test.eq(answers(g, branches[1].term.edges[1]), "true")
    test.eq(answers(g, branches[1].term.edges[2]), "false")
end

function M.shadowingInsideAnArmDoesNotReplaceTheOuterBinding()
    local complete = accept(
        [[
local function choose(flag: boolean): boolean
    local function identity(value: boolean): boolean return value end
    local held: boolean = true
    if flag then
        local held: boolean = false
        identity(held)
    else
        identity(held)
    end
    return held
end
return choose(false)
]]
    )
    local g = ownerGraph(complete, "choose")
    local calls = terms(g, "invoke")
    test.eq(#calls, 2)
    assert(calls[1].term.result == nil and calls[2].term.result == nil)
    local definitions = {}
    for _, binding in ipairs(complete.catalog.bindings) do
        if binding.definition.name == "held" then
            definitions[#definitions + 1] = binding.definition
        end
    end
    test.eq(#definitions, 2)
    assert(definitions[1] ~= definitions[2])
    test.eq(#terms(g, "return"), 1)
end

function M.oneArmReturnLeavesTheOtherPathAndItsCallLive()
    local complete = accept(
        [[
local function choose(flag: boolean): boolean
    local function identity(value: boolean): boolean return value end
    if flag then return identity(true) end
    return identity(false)
end
return choose(false)
]]
    )
    local g = ownerGraph(complete, "choose")
    test.eq(#terms(g, "branch"), 1)
    test.eq(#terms(g, "invoke"), 2)
    test.eq(#terms(g, "return"), 2)
end

function M.nestedBranchesRetainOnlyOuterJoinBindings()
    local complete = accept(
        [[
local function choose(first: boolean, second: boolean): boolean
    local result: boolean = false
    if first then
        if second then result = true else result = false end
    else
        result = second
    end
    return result
end
return choose(true, false)
]]
    )
    local g = ownerGraph(complete, "choose")
    test.eq(#terms(g, "branch"), 2)
    test.eq(#terms(g, "return"), 1)
    test.eq(g.nparams, 2)
end

-- base-passes: it held the shape of a deleted graph profile
function M.fallingOffANilFunctionReturnsNilAsAWrittenOneDoes()
    local complete = accept(
        [[
local function choose(flag: boolean): nil
    if flag then return nil end
end
return choose(false)
]],
        nil,
        route.profile({replaceable = true})
    )
    local g = ownerGraph(complete, "choose")
    local branches = terms(g, "branch")
    test.eq(#branches, 1)
    test.eq(answers(g, branches[1].term.edges[1]), "nil")
    test.eq(answers(g, branches[1].term.edges[2]), "nil")
end

function M.conditionsOfKnownValuesTakeTheirArm()
    for condition, expected in pairs({["nil"] = "false", ["1"] = "true", ['"text"'] = "true"}) do
        local complete = accept("if " .. condition .. " then return true else return false end")
        local g = complete.graphs[complete.header.entry + 1]
        test.eq(#g.blocks, 1)
        test.eq(answers(g, {target = 1, args = {}}), expected, condition)
    end
end

function M.bindingConditionsTestNilAndTransportTheSameValueIntoTheirArm()
    local complete = accept(
        [[
local function choose(value: any): any
    if seen = value then return seen else return "absent" end
end
return choose(false)
]],
        nil,
        route.profile(),
        8
    )
    local g = ownerGraph(complete, "choose")
    local branch = terms(g, "branch")[1]
    test.eq(#terms(g, "branch"), 1)
    -- The condition is that the value is not nil, so false passes it.
    local comparison, negated = tested(g, branch.term.value)
    test.eq(comparison.op, "Eq")
    test.eq(comparison.args[1], 1)
    test.eq(tested(g, comparison.args[2]).op, "Nil")
    test.eq(negated, true)
    local answer, value = answers(g, branch.term.edges[1])
    test.eq(answer, "value")
    test.eq(value, 1)
    test.eq(select(2, answers(g, branch.term.edges[2])), "absent")
end

function M.bindingConditionsEvaluateEachClauseFromItsCallContinuation()
    local complete = accept(
        [[
local function fetch(value: any): any return value end
local function choose(value: any): any
    if seen = fetch(value) then return seen
    elseif other = fetch(nil) then return other
    else return "absent" end
end
return choose
]],
        nil,
        route.profile({replaceable = true}),
        8
    )
    local g = ownerGraph(complete, "choose")
    test.eq(#terms(g, "invoke"), 2)
    test.eq(#terms(g, "branch"), 2)
    for _, entry in ipairs(terms(g, "invoke")) do
        local continuation = g.blocks[entry.term.edges[1].target]
        test.eq(continuation.term.kind, "branch")
    end
end

function M.bindingConditionGuestRetainsScopeCapturesAndCleanup()
    local path = ROOT .. "/tests/core/catalog-binding-conditions.nupp"
    local file = assert(io.open(path, "rb"))
    local source = file:read("*a")
    file:close()
    local complete = accept(source, path, route.profile(), 8)
    assert(complete.catalog.cleanupOwners)
    local owned = program.select(complete.catalog, "nupp.core.catalogbindingconditions", "guarded")
    test.eq(complete.catalog.cleanupOwners[owned.id], true)
end

function M.bindingConditionsLowerTheUnmodifiedBoundedCache()
    local path = ROOT .. "/src/io/internal/boundedcache.nupp"
    local file = assert(io.open(path, "rb"))
    local source = file:read("*a")
    file:close()
    accept(source, path, route.profile(), 8)
end

function M.bindingConditionCellsKeepTheirOwnDeclarationAndCapture()
    local complete = accept(
        [[
local function choose(value: number?): any
    local seen = "outer"
    local saved: any = nil
    if seen = value then
        local function read(): number return seen end
        seen = seen + 1
        saved = read
    else
        saved = function(): string return seen end
    end
    return saved
end
return choose
]],
        nil,
        route.profile(),
        8
    )
    local owner = program.select(complete.catalog, "guest_branch_fixture", "choose")
    local clause = owner.body.body.stats[3].clauses[1]
    local definition = clause.binding.definition
    local bound = complete.catalog.byDefinition[definition]
    test.eq(bound.storage, "cell")
    local reader = program.select(complete.catalog, "guest_branch_fixture", "read")
    test.eq(reader.captures[1].definition, definition)
    local g = ownerGraph(complete, "choose")
    local branch = terms(g, "branch")[1]
    -- The bound value's cell is the one the condition reads, and the arm's
    -- closure and the other's hold one cell each, not the same one.
    local comparison = tested(g, branch.term.value)
    test.eq(comparison.op, "Eq")
    local read = tested(g, comparison.args[1])
    test.eq(read.op, "GetCell")
    local held = {}
    for index, edge in ipairs(branch.term.edges) do
        local arm = g.blocks[edge.target]
        for at, op in ipairs(arm.op) do
            if op == "Closure" then
                local cell = arm.args[at][2]
                for position, param in ipairs(arm.params) do
                    if param == cell then
                        cell = edge.args[position]
                    end
                end
                held[index] = cell
                test.eq(tested(g, cell).op, "NewCell")
            end
        end
    end
    test.eq(held[1], read.args[1])
    assert(held[2] and held[2] ~= held[1], "both arms capture one cell")
end

function M.bindingConditionsRefuseOwnedAndBorrowedValues()
    for _, parameter in ipairs({"takes value: affine(Resource, close)", "borrows value: Resource"}) do
        refuses(
            function()
                compile(
                    [[
local record Resource
    value: integer
end
local function close(takes value: Resource): nil end
local function choose(]]
                    .. parameter
                    .. [[): nil
    if seen = value then print(seen) end
]]
                    .. (
                        parameter:startswith("takes") and "    own.drop(value)\n" or ""
                    ) .. [[
end
return choose
]],
                    nil,
                    route.profile()
                )
            end,
            "an if binding cannot take an owned or borrowed value"
        )
    end
end

function M.conditionsOfAnyValueBranchOnTheValue()
    for _, kind in ipairs({"boolean | nil", "any"}) do
        local complete = accept(
            "local function choose(flag: "
            .. kind
            .. "): boolean\n    if flag then return true else return false end\nend\nreturn choose"
        )
        local g = ownerGraph(complete, "choose")
        local branches = terms(g, "branch")
        test.eq(#branches, 1)
        local _, negated, value = tested(g, branches[1].term.value)
        test.eq(value, 1)
        test.eq(negated, false)
        test.eq(answers(g, branches[1].term.edges[1]), "true")
        test.eq(answers(g, branches[1].term.edges[2]), "false")
    end
end

function M.decidedLoopsLogicalExpressionsAndComparisonsAreComputed()
    for source, expected in pairs({
        ["while true do return true end; return false"] = "true",
        ["if true and false then return true else return false end"] = "false",
        ["if 1 > 2 then return true else return false end"] = "false"
    }) do
        local complete = accept(source)
        local g = complete.graphs[complete.header.entry + 1]
        test.eq(#g.blocks, 1)
        test.eq(answers(g, {target = 1, args = {}}), expected)
    end
end

function M.branchingDoesNotWidenPersistentCaptureOrScalarContracts()
    refuses(
        function()
            contracts.normalize(
                compile(
                    [[
local held: boolean = true
local function flip(): nil held = not held end
local function choose(flag: boolean): boolean
    if flag then return held else return false end
end
flip()
return choose(true)
]]
                ),
                2
            )
        end,
        "captures are unsupported"
    )
    refuses(
        function()
            contracts.normalize(
                compile(
                    [[
local function choose(flag: boolean): boolean?
    if flag then return true else return nil end
end
return choose(true)
]],
                    nil,
                    route.profile({replaceable = true})
                ),
                2
            )
        end,
        "unsupported scalar signature: union"
    )
end

function M.declaredModuleFixturesRetainTheirCheckedBranchBodies()
    local fixtures = {
        {"true", "catalogbranchtrue", 1},
        {"false", "catalogbranchfalse", 1},
        {"elseif", "catalogbranchelseif", 2},
        {"live", "catalogbranchlive", 2},
    }
    for _, fixture in ipairs(fixtures) do
        local path = ROOT .. "/tests/core/catalog-branch-" .. fixture[1] .. ".nupp"
        local file = assert(io.open(path, "rb"))
        local text = file:read("*a")
        file:close()
        local parsed = parser.parse(text, path)
        test.eq(#parsed.errors, 0)
        test.eq(cst.declaredModule(parsed.root), "nupp.core." .. fixture[2])
        local complete = accept(text, path)
        local result = executable.fromChecked(complete)
        executable.validate(result)
        local count = 0
        for _, body in ipairs(result.functions) do
            for _, instruction in ipairs(body.instructions) do
                if instruction[1] == "JmpIf" or instruction[1] == "JmpIfNot" then
                    count = count + 1
                end
            end
            test.eq(#body.code, body.instructionCount * 16)
        end
        test.eq(count, fixture[3])
        assert(result.instanceCapacity >= 1 and result.frameDepth >= 2)
    end
end

function M.checkedNumericLessThanFeedsBothBranchEdges()
    local complete = compile(
        [[
local function choose(a: number, b: number): boolean
    if a < b then
        if b < 0.0 then return false else return true end
    else
        return false
    end
end
return choose(1.5, 2.0)
]],
        nil,
        route.profile({replaceable = true})
    )
    local g = ownerGraph(complete, "choose")
    test.eq(#terms(g, "branch"), 2)
    local comparisons = 0
    for _, block in ipairs(g.blocks) do
        for _, operation in ipairs(block.op) do
            if operation == "Lt" then
                comparisons = comparisons + 1
            end
        end
    end
    test.eq(comparisons, 2)
    local normalized = contracts.normalize(complete, 4)
    semantic.semantic(normalized)
    local result = executable.fromChecked(complete, 4)
    executable.validate(result)
    test.eq(result.version, 4)
    local lessThan, branches = 0, 0
    for _, body in ipairs(result.functions) do
        for _, instruction in ipairs(body.instructions) do
            if instruction[1] == "Lt" then
                lessThan = lessThan + 1
            elseif instruction[1] == "JmpIf" then
                branches = branches + 1
            end
            -- A v4 program's dispatch has no JmpIfNot (guestbuild).
            test.eq(instruction[1] == "JmpIfNot", false)
        end
    end
    test.eq(lessThan, 2)
    test.eq(branches, 2)
    refuses(
        function()
            contracts.normalize(complete, 3)
        end,
        "unsupported operation Lt"
    )
    refuses(
        function()
            contracts.normalize(complete)
        end,
        "unsupported scalar constant"
    )
end

-- A loop of two scalars whose limit only the call knows.
local function checkedLoop()
    local complete = compile(
        [[
local function sum(limit: number): number
    local i = 0.0
    local total = 0.0
    while i < limit do
        total = total + i
        i = i + 1.0
    end
    return total
end
return sum(3.0)
]],
        nil,
        route.profile({replaceable = true})
    )
    for _, g in ipairs(complete.graphs) do
        graph.verify(g)
        graph.prune(g)
        graph.verify(g)
    end

    return complete
end

function M.checkedNumericWhileCarriesBothScalarsThroughBackedge()
    local complete = checkedLoop()
    local g = ownerGraph(complete, "sum")
    local header, backedge
    for _, block in ipairs(g.blocks) do
        for _, edge in ipairs(block.term.edges) do
            if edge.target < block.id then
                header, backedge = g.blocks[edge.target], edge
            end
        end
    end
    assert(header and backedge)
    test.eq(#header.params, 2)
    test.eq(#backedge.args, 2)
    local normalized = contracts.normalize(complete, 8)
    semantic.semantic(normalized)
    test.eq(normalized.schema.version, 8)
    local result = executable.fromChecked(complete, 8)
    executable.validate(result)
    test.eq(result.version, 8)
    local backwards = false
    for _, body in ipairs(result.functions) do
        assert(body.instructionCount > 0)
        for _, instruction in ipairs(body.instructions) do
            if instruction[1] == "Jmp" and instruction[2] < 0 then
                backwards = true
            end
        end
    end
    assert(backwards, "loop has no executable backward jump")
    refuses(
        function()
            contracts.normalize(complete, 4)
        end,
        "cyclic or unreachable graph is unsupported"
    )
end

function M.checkedNumericLoopRejectsMalformedScalarPhi()
    -- More iterations than the evaluator runs, so the loop stays.
    local complete = compile("local i = 0.0\nwhile i < 1000000.0 do i = i + 1.0 end\nreturn i")
    local normalized = contracts.normalize(complete, 5)
    local g = normalized.graphs[normalized.entry + 1]
    local source, backedge
    for _, block in ipairs(g.blocks) do
        for _, edge in ipairs(block.term.edges) do
            if edge.target < block.id then
                source, backedge = block, edge
            end
        end
    end
    assert(source and backedge)
    local header = g.blocks[backedge.target]
    test.eq(#header.params, 1)
    g.constants[#g.constants + 1] = {kind = "true", value = ""}
    local wrong = graph.emit(g, source, "K", {#g.constants - 1}, source.term.pos)
    backedge.args[1] = wrong
    local arities = {}
    for index in ipairs(g.blocks) do
        arities[index] = 4294967295
    end
    graph.verifyGuestStructure(g, arities)
    refuses(
        function()
            semantic.semantic(normalized)
        end,
        "incompatible scalar join"
    )
end

function M.checkedNumericLoopRefusesRepeatedClosureAllocation()
    local complete = compile(
        [[
local function count(limit: number): number
    local i = 0.0
    while i < limit do
        local function value(): number return 1.0 end
        i = i + value()
    end
    return i
end
return count(2.0)
]],
        nil,
        route.profile({replaceable = true})
    )
    refuses(
        function()
            contracts.normalize(complete, 5)
        end,
        "unsupported operation Closure"
    )
end

-- A reference interpreter for the derived instructions, with Lua 5.5 numeric
-- semantics from the host. It checks the frontend's control flow and the
-- executable derivation, not the native handlers, which the native proof runs.
-- It starts at the program's entry and follows its calls. It answers the
-- program's value and how many jumps went backwards.
local function interpret(result)
    local steps, turns = 0, 0
    local fn, constants, regs, pc = nil, nil, nil, 1
    local callers = {}

    local function enter(index, arguments)
        fn = result.functions[index + 1]
        constants, regs, pc = fn.constants, arguments, 1
    end

    local function jump(offset)
        if offset < 0 then
            turns = turns + 1
        end
        pc = pc + offset
    end

    local function constant(index)
        local c = constants[index + 1]
        local b = {c.value:byte(1, 8)}
        if c.kind == "int64" then
            local value = 0
            for at = 6, 1, -1 do
                value = value * 256 + b[at]
            end
            return b[8] == 255 and value - 281474976710656 or value
        elseif c.kind == "num" then
            local exponent = (b[8] % 128) * 16 + b[7] // 16
            local mantissa = b[7] % 16
            for at = 6, 1, -1 do
                mantissa = mantissa * 256 + b[at]
            end
            local value
            if exponent == 2047 then
                value = mantissa == 0 and 1 / 0 or 0 / 0
            elseif exponent == 0 then
                value = mantissa * 2.0 ^ -1074
            else
                value = (mantissa + 4503599627370496) * 2.0 ^ (exponent - 1075)
            end
            return b[8] >= 128 and -value or value
        elseif c.kind == "str" then
            return c.value
        elseif c.kind == "nil" then
            return nil
        end

        return c.kind == "true"
    end

    enter(result.entry, {})
    while true do
        steps = steps + 1
        assert(steps < 100000, "interpreted program does not finish")
        local ins = fn.instructions[pc]
        local op = ins[1]
        pc = pc + 1
        if op == "K" then
            regs[ins[2]] = constant(ins[3])
        elseif op == "Nil" then
            regs[ins[2]] = nil
        elseif op == "Move" then
            regs[ins[2]] = regs[ins[3]]
        elseif op == "Add" then
            regs[ins[2]] = regs[ins[3]] + regs[ins[4]]
        elseif op == "Sub" then
            regs[ins[2]] = regs[ins[3]] - regs[ins[4]]
        elseif op == "Mul" then
            regs[ins[2]] = regs[ins[3]] * regs[ins[4]]
        elseif op == "Mod" then
            local x, y = regs[ins[3]], regs[ins[4]]
            if math.type(x) == "integer" and math.type(y) == "integer" then
                regs[ins[2]] = x % y
            else
                -- Lua 5.5's float modulo: an exact fmod moved to the sign of
                -- the divisor. The frozen host's `%` rounds through a quotient.
                local m = math.fmod(x, y)
                if m > 0 and y < 0 or m < 0 and y > 0 then
                    m = m + y
                end
                regs[ins[2]] = m
            end
        elseif op == "Lt" then
            regs[ins[2]] = regs[ins[3]] < regs[ins[4]]
        elseif op == "Le" then
            regs[ins[2]] = regs[ins[3]] <= regs[ins[4]]
        elseif op == "Eq" then
            regs[ins[2]] = regs[ins[3]] == regs[ins[4]]
        elseif op == "Not" then
            regs[ins[2]] = not regs[ins[3]]
        elseif op == "LibCall" then
            test.eq(ins[3], require("nupp.compiler.vm.corelibrary").id("ERROR"))
            error(regs[ins[4] + 1], 0)
        elseif op == "Jmp" then
            jump(ins[2])
        elseif op == "JmpIf" then
            if regs[ins[2]] then
                jump(ins[3])
            end
        elseif op == "JmpIfNot" then
            if not regs[ins[2]] then
                jump(ins[3])
            end
        elseif op == "NewClosure" then
            test.eq(ins[5], 0, "the reference interpreter has no captures")
            regs[ins[2]] = {owner = ins[3]}
        elseif op == "CallK" then
            -- The window holds the callee, then its arguments. Its one answer
            -- goes where the first argument was.
            local base, arguments = ins[4], {}
            test.eq(regs[base].owner, ins[2])
            for index = 1, ins[5] do
                arguments[index] = regs[base + index]
            end
            callers[#callers + 1] = {fn = fn, regs = regs, pc = pc, answer = base + 1}
            enter(ins[2], arguments)
        elseif op == "Ret" then
            local value, caller = regs[ins[2]], table.remove(callers)
            if caller == nil then
                return value, turns
            end
            fn, regs, pc = caller.fn, caller.regs, caller.pc
            constants = fn.constants
            regs[caller.answer] = value
        else
            error("reference interpreter: unexpected " .. op)
        end
    end
end

local function numericProgram(source, path, version)
    version = version or 8
    local complete = compile(path and source or "module guestnumericfixture\n" .. source, path, route.profile())
    for _, g in ipairs(complete.graphs) do
        graph.verify(g)
        graph.prune(g)
        graph.verify(g)
    end
    local normalized = contracts.normalize(complete, version)
    semantic.semantic(normalized)
    test.eq(normalized.schema.version, version)
    local result = executable.fromChecked(complete, version)
    executable.validate(result)

    return result, complete
end

local function same(actual, expected)
    test.eq(math.type(actual), math.type(expected))
    test.eq(actual, expected)
end

function M.checkedNumericForRunsLuaIntegerAndFloatLoops()
    local cases = {
        {"local t = 0\nfor i = 1, 10 do t = t + i * i end\nexport = t", 385},
        {"local t = 0\nfor i = 10, 1, -3 do t = t + i end\nexport = t", 22},
        {"local t = 0\nfor i = 5, 1 do t = t + 1 end\nexport = t", 0},
        {"local t = 0\nfor i = 3, 3 do t = t + i end\nexport = t", 3},
        {"local t = 0.0\nfor x = 0.5, 2.0, 0.5 do t = t + x end\nexport = t", 5.0},
        {"local t = 0\nfor x = 0.25, 1 do t = t + x end\nexport = t", 0.25},
        {"local t = 0\nfor i = 1, 2.5 do t = t + i end\nexport = t", 3},
        {"local n: number = 1\nlocal t = 0\nfor i = n, 3 do t = t + i end\nexport = t", 6},
        {"local t = 0\nfor i = 1, 3, 0.5 do t = t + i end\nexport = t", 10.0},
        {"local t = 0\nfor i = 1, 20 do t = (t + i * i * 7) % 1003 end\nexport = t", 30},
        {"local t = 0\nfor i = 1, 4 do for j = i, 4 do t = t + j - i end end\nexport = t", 10},
        {"local nan = 0.0 * (1e308 * 10.0)\nlocal t = 0\nfor x = 1.0, nan do t = t + 1 end\nexport = t", 1},
        {"local nan = 0.0 * (1e308 * 10.0)\nlocal t = 0\nfor x = nan, 1.0 do t = t + 1 end\nexport = t", 1},
        {"local nan = 0.0 * (1e308 * 10.0)\nlocal t = 0\nfor i = 1, nan do t = t + 1 end\nexport = t", 0},
        {"local t = 0\nfor i = 3, 1.5, -1 do t = t + i end\nexport = t", 5},
    }
    for index, case in ipairs(cases) do
        if case[2] ~= nil then
            same(interpret(numericProgram(case[1])), case[2])
        end
    end
end

function M.checkedDynamicNumericStepsKeepDirectionAndInitialControls()
    local cases = {
        {"local s: integer = 2\nlocal t = 0\nfor i = 1, 5, s do t = t + i s = -1 end\nexport = t", 9},
        {"local s: integer = -2\nlocal t = 0\nfor i = 5, 1, s do t = t + i s = 1 end\nexport = t", 9},
        {"local s: integer = 2\nlocal t = 0\nfor i = 5, 1, s do t = t + i end\nexport = t", 0},
        {"local s: integer = -2\nlocal t = 0\nfor i = 1, 5, s do t = t + i end\nexport = t", 0},
        {"local s: float64 = 0.5\nlocal t = 0.0\nfor i = 0.5, 2.0, s do t = t + i end\nexport = t", 5.0},
        {"local s: float64 = -0.5\nlocal t = 0.0\nfor i = 2.0, 0.5, s do t = t + i end\nexport = t", 5.0},
        {"local s: integer = 2\nlocal t = 0.0\nfor i = 1.0, 5.0, s do t = t + i end\nexport = t", 9.0},
        {"local s = 0.0 * (1e308 * 10.0)\nlocal t = 0\nfor i = 1.0, 1.0, s do t = t + 1 end\nexport = t", 1},
        {
            "local s: float64 = -0.5\nlocal nan = 0.0 * (1e308 * 10.0)\nlocal t = 0\nfor i = 1.0, nan, s do t = t + 1 end\nexport = t",
            1
        },
    }
    for _, case in ipairs(cases) do
        same(interpret(numericProgram(case[1], nil, 8)), case[2])
    end
    for _, zero in ipairs({"0", "0.0", "-0.0"}) do
        refuses(
            function()
                interpret(numericProgram("local s = " .. zero .. "\nfor i = 5.0, 1.0, s do end\nexport = 0", nil, 8))
            end,
            "'for' step is zero"
        )
    end
end

function M.checkedNumericForEvaluatesControlsBeforeBindingTheVariable()
    -- The inner `i` shadows the outer one only inside the body, and every
    -- control reads the outer binding.
    local result = numericProgram(
        "local i: integer = 3\nlocal t = 0\nfor i = i, i + 2 do t = t + i end\nexport = t * 10 + i"
    )
    same(interpret(result), 123)
end

function M.checkedNumericForBuildsHeaderBodyLatchAndWrapExit()
    local loop = [[
local function sum(limit: %s): number
    local t = %s
    for i = %s, limit do t = t + i end
    return t
end
return sum(%s)
]]
    local complete = compile(loop:format("integer", "0", "1", "3"), nil, route.profile({replaceable = true}))
    local result = executable.fromChecked(complete, 8)
    executable.validate(result)
    local g = ownerGraph(complete, "sum")
    local branches, ops = 0, {}
    for _, block in ipairs(g.blocks) do
        if block.term.kind == "branch" then
            branches = branches + 1
        end
        for _, op in ipairs(block.op) do
            ops[op] = (ops[op] or 0) + 1
        end
    end
    -- The entry guard, the integer wrap exit and the continue test.
    test.eq(branches, 3)
    test.eq(ops.Le, 2)
    test.eq(ops.Lt, 1)
    local backwards = false
    for _, body in ipairs(result.functions) do
        for _, instruction in ipairs(body.instructions) do
            if instruction[1] == "Jmp" and instruction[2] < 0 then
                backwards = true
            end
        end
    end
    assert(backwards, "loop has no executable backward jump")
    -- A float loop has no wrap test; its guard is "not past the limit".
    local floating = compile(loop:format("float64", "0.0", "1.0", "3.0"), nil, route.profile({replaceable = true}))
    local floatOps = {}
    for _, block in ipairs(ownerGraph(floating, "sum").blocks) do
        for _, op in ipairs(block.op) do
            floatOps[op] = (floatOps[op] or 0) + 1
        end
    end
    test.eq(floatOps.Lt, 1)
    test.eq(floatOps.Le, 1)
end

function M.checkedNumericOperatorsFollowLuaFloorModulo()
    local cases = {
        {"local a = -7\nlocal b = 3\nexport = a % b", 2},
        {"local a = 7\nlocal b = -3\nexport = a % b", -2},
        {"local a = 5.5\nlocal b = -2.0\nexport = a % b", -0.5},
        {"local a = -5.5\nlocal b = 2.0\nexport = a % b", 0.5},
        {"local a = 7\nlocal b = 2.5\nexport = a % b", 2.0},
        {"local a = 1e308\nlocal b = 3.0\nexport = a % b", 2.0},
        {"local a = 6\nlocal b = 7\nexport = a * b - 2", 40},
        {"local a = 2\nlocal b = 2.5\nexport = a * b", 5.0},
        {
            "local a = 3\nlocal b = 3.0\nlocal t = 0\nif a <= b then t = t + 1 end\nif b >= a then t = t + 2 end\nif a > 1 then t = t + 4 end\nexport = t",
            7
        },
    }
    for _, case in ipairs(cases) do
        same(interpret(numericProgram(case[1])), case[2])
    end
end

function M.checkedNumericForRaisesOnAZeroStepAndKeepsWideIntegers()
    refuses(
        function()
            interpret(numericProgram("local t = 0\nfor i = 1, 3, 0 do t = t + i end\nexport = t"))
        end,
        "'for' step is zero"
    )
    same(interpret(numericProgram("local s = 2\nlocal t = 0\nfor i = 1, 3, s do t = t + i end\nexport = t")), 4)
    same(
        interpret(numericProgram("local t = 0\nfor i = 1, 3 do t = t + i end\nexport = 140737488355328")),
        140737488355328
    )
end

function M.nativeNumericFixturesInterpretToTheirLuaResults()
    -- The native proof's expected words come from reference Lua 5.5.1.
    for name, expected in pairs({["for"] = 385223012282, float = 697397.75, control = 35372520123}) do
        local path = ROOT .. "/tests/core/catalog-numeric-" .. name .. ".nupp"
        local file = assert(io.open(path, "rb"))
        local source = file:read("*a")
        file:close()
        local value, turns = interpret(numericProgram(source, path))
        same(value, expected)
        assert(turns > 0, "the loops of catalog-numeric-" .. name .. " did not run")
    end
end

function M.checkedLoopsBreakContinueAndRepeat()
    local cases = {
        -- break leaves only the innermost loop
        {"local t = 0\nfor i = 1, 5 do for j = 1, 5 do if j > i then break end t = t + j end end\nexport = t", 35},
        -- continue advances a numeric for's counter
        {"local t = 0\nfor i = 1, 10 do if i % 3 == 0 then continue end t = t + i end\nexport = t", 37},
        -- continue in while returns to the condition
        {
            "local i = 0\nlocal t = 0\nwhile i < 10 do i = i + 1 if i % 2 == 0 then continue end t = t + i end\nexport = t",
            25
        },
        -- the until condition sees body locals and runs the body at least once
        {"local i = 0\nlocal t = 0\nrepeat local n = i * 2 t = t + n i = i + 1 until n >= 8\nexport = t", 20},
        {"local t = 0\nrepeat t = t + 1 until true\nexport = t", 1},
        -- break out of repeat
        {"local t = 0\nrepeat t = t + 1 if t == 4 then break end until false\nexport = t", 4},
        -- break out of while true
        {"local t = 0\nwhile true do t = t + 2 if t > 7 then break end end\nexport = t", 8},
        -- continue in repeat still evaluates the until condition
        {"local t = 0\nrepeat t = t + 1 if t < 3 then continue end until t > 5\nexport = t", 6},
    }
    for _, case in ipairs(cases) do
        same(interpret(numericProgram(case[1])), case[2])
    end
end

local function capabilityChunk(source, replaceable)
    local chunk = require("nupp.compiler.vm.corechunk")
    local catalog, problem = chunk.describeModule(source, "scalar-capability.nupp")
    assert(catalog, problem)
    local complete = program.compile(catalog, route.profile({replaceable = replaceable}))
    executable.fromChecked(complete, 8)

    return catalog, complete
end

local CAPABILITY_OPENING = [[module scalarcapability
local array = table.Array
local simd = require("simd")
]]

function M.scalarVectorCapabilityKeepsAliasesArgumentsAndBindingScopes()
    for _, call in ipairs({"simd.vectors", "vectors"}) do
        local catalog, complete = capabilityChunk(
            CAPABILITY_OPENING
            .. [[
local vectors = simd.vectors
local calls: integer = 0
local function lanes(): 4
    calls = calls + 1
    return 4
end
local function guarded(first: boolean): integer
    if first then
        return 11
    elseif species = ]]
            .. call
            .. [[(array.uint8, lanes()) then
        local function absent(): integer return 7 end
        local block = species:splat(123)
        if (block == 123):any() then return absent() end
    else
        local species = 3
        assert(species == 3)
        return calls
    end
    return 0
end
export const result = guarded(false)
]],
            true
        )
        local clause, fact = next(catalog.absentBindings)
        assert(clause and next(catalog.absentBindings, clause) == nil)
        assert(catalog.callByNode[fact.call])
        assert(catalog.byDefinition[clause.binding.definition], "the condition keeps its checked declaration")
        local absent, block = clause.body.stats[1], clause.body.stats[2]
        assert(catalog.byBody[absent.body] == nil, "an absent arm must not issue a function owner")
        assert(catalog.byDefinition[block.names[1].definition] == nil, "an absent arm must not issue a local binding")
        local unaware = route.profile()
        unaware.scalarVectorFallback = false
        refuses(
            function()
                program.compile(catalog, unaware)
            end,
            "profile does not support scalar capability bindings"
        )
        local unsupported = program.inventory(catalog, unaware)
        assert(#unsupported.owners > 0)
        assert(unsupported.owners[1].problem:has("profile does not support scalar capability bindings"))
        local g = ownerGraph(complete, "guarded")
        local evaluated = false
        for _, item in ipairs(terms(g, "invoke")) do
            local site = item.term.contract.call
            evaluated = evaluated or site.obj.kind == "name" and site.obj.token.text == "lanes"
        end
        assert(evaluated, "the capability call must evaluate its argument")
        local oldBody = fact.body
        fact.body = {}
        refuses(
            function()
                program.verify(catalog)
            end,
            "scalar capability binding differs"
        )
        fact.body = oldBody
        assert(program.verify(catalog))
        local callee = fact.call.obj
        local definition = callee.token and callee.token.definition
        local identity = callee.exactCallExport or definition and definition.exactCallExport
        local oldModule = identity.module
        identity.module = "shadow"
        refuses(
            function()
                program.verify(catalog)
            end,
            "scalar capability binding differs"
        )
        identity.module = oldModule
        assert(program.verify(catalog))
    end
end

function M.scalarVectorSpecializationPreservesNestedSourceContinuations()
    local _, complete = capabilityChunk(
        CAPABILITY_OPENING
        .. [[
local calls: integer = 0
local function note(value: integer): integer
    calls = calls + 1
    return value
end
local function nested(first: boolean): integer
    local saved: integer = 9
    if first then
        do
            if species = simd.vectors(array.uint8) then
                local block = species:splat(123)
                if (block == 123):any() then return 7 end
            else
                return 11
            end
            saved = note(saved)
        end
    else
        return 12
    end
    return saved
end
export const result = nested(true)
]],
        true
    )
    local g = ownerGraph(complete, "nested")
    test.eq(#terms(g, "return"), 2)
    for _, item in ipairs(terms(g, "invoke")) do
        local call = item.term.contract.call
        assert(
            not (call.obj.kind == "name" and call.obj.token.text == "note"),
            "the scalar path must not execute the detached suffix"
        )
    end
end

function M.scalarVectorSpecializationRunsTheScalarArmPastSourceTerminals()
    for _, variant in ipairs({
        {before = "", terminal = "return 8", suffix = "return 0"},
        {before = "", terminal = "", suffix = "do return 0 end\nlocal after: integer = 1\nreturn after"},
        {
            before = "if earlier = simd.vectors(array.uint8) then local unused = earlier end\n",
            terminal = "return 8",
            suffix = "return 0"
        }
    }) do
        local _, complete = capabilityChunk(
            CAPABILITY_OPENING
            .. [[
local function guarded(first: boolean): integer
]]
            .. variant.before
            .. [[
    if first then
        return 11
    elseif species = simd.vectors(array.uint8) then
        local block = species:splat(123)
        if (block == 123):any() then return 7 end
        ]]
            .. variant.terminal
            .. [[
    else
        return 3
    end
    ]]
            .. variant.suffix
            .. "\n"
            .. [[
end
export const result = guarded(false)
]]
        )
        local image = require("nupp.compiler.vm.coreartifact").chunk(executable.fromChecked(complete, 8, true))
        test.eq(assert(load(image, "@scalar-capability.nupp", "b")).result, 3)
    end
end

function M.scalarVectorCapabilityDoesNotPruneShadowedCallsOrRequiredVectors()
    local catalog, complete = capabilityChunk(
        [[module scalarcapability
local calls: integer = 0
local simd = {vectors = function(): {answer: integer}
    calls = calls + 1
    return {answer = 6}
end}
local function guarded(): integer
    if species = simd.vectors() then
        assert(species.answer == 6 and calls == 1)
        return 7
    end
    return 3
end
export const result = guarded()
]]
    )
    assert(next(catalog.absentBindings) == nil)
    assert(#terms(ownerGraph(complete, "guarded"), "branch") > 0)
    local chunk = require("nupp.compiler.vm.corechunk")
    local bytes, problem = chunk.compileModule(
        CAPABILITY_OPENING
        .. [[
local species = assert(simd.vectors(array.uint8))
local block = species:splat(123)
export const result = (block == 123):any()
]],
        "required-vector.nupp"
    )
    -- A required vector is kept and, with no vector unit, runs on the scalar
    -- core through simd.lane rather than being refused.
    assert(bytes, problem)
end

return M
