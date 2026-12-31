local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local program = require("nupp.compiler.vm.programgraph")
local route = require("nupp.compiler.pe.route")
local graph = require("nupp.compiler.vm.graph")
local contracts = require("nupp.compiler.vm.coregraphcontracts")
local semantic = require("nupp.compiler.vm.coregraphverify")
local schema = require("nupp.compiler.vm.coregraphschema")
local budget = require("nupp.compiler.vm.coregraphbudget")
local M = {}

local function source(text)
    local path, name = "=core_budget_fixture.nupp", "core_budget_fixture"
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
    local catalog = program.describe({{name = name, path = path, parsed = parsed, diagnostics = diagnostics}}, name)

    return contracts.normalize(program.compile(catalog, route.profile()))
end

local function fixture()
    return source("local function identity(value: boolean): boolean return value end\nreturn identity(true)")
end

local function equal(a, b)
    test.eq(type(a), type(b))
    if type(a) ~= "table" then
        test.eq(a, b)
        return
    end
    for key, value in pairs(a) do
        equal(value, b[key])
    end
    for key in pairs(b) do
        assert(a[key] ~= nil, "extra field " .. tostring(key))
    end
end

local function refuses(action, expected)
    local ok, message = pcall(action)
    test.eq(ok, false)
    assert(tostring(message):find(expected, 1, true), tostring(message))
end

function M.validationPolicyPreservesSerializedSchemaAndDetachedOperands()
    local before, policy = schema.describe(), schema.validationPolicy()
    test.eq(#policy, #before.operations)
    for index, operation in ipairs(policy) do
        local serialized = before.operations[index]
        test.eq(operation.id, serialized.id)
        test.eq(operation.name, serialized.name)
        test.eq(operation.result, serialized.result)
        equal(operation.args, serialized.args)
        test.eq(serialized.provenance, nil)
        assert(type(operation.provenance) == "string")
    end
    policy[1].args[1], policy[1].provenance = "changed", "changed"
    equal(schema.describe(), before)
    assert(schema.validationPolicy()[1].provenance ~= "changed")
end

function M.treeMeasurementRetainsPlainUniqueBoundedContract()
    for _, value in ipairs({-1, 0.5, 4294967296, math.huge, 0 / 0}) do
        refuses(
            function()
                budget.measure(value)
            end,
            "invalid bounded integer"
        )
    end
    test.eq(budget.measure(4294967295).items, 1)
    test.eq(budget.measure(false).items, 1)
    test.eq(budget.measure("").bytes, 0)
    refuses(
        function()
            budget.measure(nil)
        end,
        "nonpersistent semantic value"
    )
    refuses(
        function()
            budget.measure(function()
            end)
        end,
        "nonpersistent semantic value"
    )
    refuses(
        function()
            budget.measure({[true] = 1})
        end,
        "invalid semantic key"
    )
    local shared = {}
    refuses(
        function()
            budget.measure({shared, shared})
        end,
        "shared or cyclic semantic table"
    )
    shared[1] = shared
    refuses(
        function()
            budget.measure(shared)
        end,
        "shared or cyclic semantic table"
    )
    local hooks = 0
    local guarded = setmetatable({}, {
        __pairs = function()
            hooks = hooks + 1;
            error("pairs hook")
        end,
        __len = function()
            hooks = hooks + 1;
            error("length hook")
        end
    })
    refuses(
        function()
            budget.measure(guarded)
        end,
        "plain semantic table required"
    )
    test.eq(hooks, 0)
    local deep = 0
    for _ = 1, 32 do
        deep = {deep}
    end
    test.eq(budget.measure(deep).maxDepth, 32)
    refuses(
        function()
            budget.measure({deep})
        end,
        "semantic nesting limit exceeded"
    )
end

function M.treeLimitsCountEveryOccurrenceAndEveryKey()
    -- The schema's tree bounds are far larger than a test should build, so
    -- the counting is checked at the old 1,048,576-item, 16 MiB cap given
    -- explicitly; the defaults are checked to be the schema's below.
    local cap = {items = 1048576, text = 16777216}
    local values = {}
    -- Trees have an odd item total (root plus two items per table edge), so
    -- 1,048,575 is the largest reachable total below the 1,048,576 cap.
    for index = 1, 524287 do
        values[index] = 0
    end
    test.eq(budget.measure(values, cap).items, 1048575)
    values[524288] = 0
    refuses(
        function()
            budget.measure(values, cap)
        end,
        "semantic expansion limit exceeded"
    )
    local text = string.rep("x", 1048576)
    local strings = {}
    for index = 1, 16 do
        strings[index] = text
    end
    test.eq(budget.measure(strings, cap).bytes, 16777216)
    strings[17] = "x"
    refuses(
        function()
            budget.measure(strings, cap)
        end,
        "semantic string expansion limit exceeded"
    )
    -- Without a cap the same trees fit: the defaults are the schema's.
    test.eq(budget.measure(values).items, 1048577)
    test.eq(budget.measure(strings).bytes, 16777217)
    refuses(
        function()
            budget.measure(text .. "x")
        end,
        "bounded source text required"
    )
    -- String-valued field keys are charged too, unlike raw string-table bytes.
    test.eq(budget.measure({abc = "de"}).bytes, 5)
end

function M.treeGateDoesNotClaimGraphOrExecutionAuthority()
    local p = fixture()
    local before = budget.measure(p)
    p.graphs[1].counts.v = 0
    equal(budget.measure(p), before)
    refuses(
        function()
            semantic.semantic(p)
        end,
        "assertion failed"
    )
end

return M
