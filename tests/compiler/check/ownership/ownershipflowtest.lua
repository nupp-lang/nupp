-- Table-driven capability laundering matrix. Each row is a language transport, not a
-- diagnostic spelling: accepted rows must keep the obligation usable exactly once;
-- rejected rows must stop weakening at the first unsafe boundary.
local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local envMod = require("nupp.compiler.project.env")
local T = require("nupp.compiler.types")

local HERE = require("helpers.paths").tests
local env = envMod.new(HERE .. "/..")

-- A terminal named in a type is resolved where the type is, so it has to be
-- declared above the result that names it.
local RESOURCE = table.concat(
    {
        "cdef struct flow_resource value: int32 end",
        "cdef function flow_close(takes value: flow_resource*)",
        "cdef function flow_open(): affine(flow_resource*, flow_close)",
    },
    "\n"
)

local function diagnostics(source)
    local result = parser.parse(RESOURCE .. "\n" .. source, "ownership-flow.nupp")
    assert(#result.errors == 0, result.errors[1] and result.errors[1].msg)
    return check.check(result, "ownership-flow.nupp", env)
end

local ROWS = {
    {"local move", true, [[
local value = flow_open()
local forwarded = value
own.drop(forwarded)
]]},
    {"local duplication", false, [[
local value = flow_open()
local forwarded = value
print(value)
own.drop(forwarded)
]]},
    {"optional narrowing", true, [[
local value = assert(flow_open() as flow_resource*?)
own.drop(value)
]]},
    {
        "scalar generic",
        true,
        [[
local function id<T>(takes value: T): T preserves value return value end
local value = id(flow_open())
own.drop(value)
]]
    },
    {
        "inferred scalar generic",
        true,
        [[
local function id<T>(value: T): T return value end
local value = id(flow_open())
own.drop(value)
]]
    },
    {"parenthesized projection", true, [[
local value = (flow_open())
own.drop(value)
]]},
    {"anonymous table storage", false, [[
local value = flow_open()
local stored = {value}
]]},
    {"map write", false, [[
local value = flow_open()
local stored: {string: flow_resource*} = {}
stored.value = value
]]},
    {
        "borrowed closure capture",
        true,
        [[
local value = flow_open()
local function scoped() print(value.value) end
scoped()
own.drop(value)
]]
    },
    {
        "borrowed closure escape",
        false,
        [[
local function leak()
   local value = flow_open()
   return function() print(value.value) end
end
]]
    },
    {"unknown call", false, [[
local value = flow_open()
local sink: any = print
sink(value)
]]},
    {"raw coroutine", false, [[
local value = flow_open()
coroutine.yield()
own.drop(value)
]]},
    {"unsafe does not erase", false, [[
local value = flow_open()
@unsafe do local raw: any = value end
]]},
    {
        "nominal affine field",
        true,
        [[
local record Box item: affine(flow_resource*, flow_close) end
local box = Box(item = flow_open())
own.drop(box)
]]
    },
    {
        "partial move and residual cleanup",
        true,
        [[
local record Box item: affine(flow_resource*, flow_close) end
local box = Box(item = flow_open())
local item = box.item
own.drop(item)
own.drop(box)
]]
    },
}

local M = {}

function M.everyTransportEitherPreservesOrRejectsCapability()
    for _, row in ipairs(ROWS) do
        local found = diagnostics(row[3])
        if row[2] then
            assert(#found == 0, row[1] .. " unexpectedly rejected: " .. tostring(found[1] and found[1].code))
        else
            assert(#found > 0, row[1] .. " laundered an obligation")
        end
    end
end

-- Stable test-only fixture shape for the semantic ValueSlot carrier. This deliberately
-- is not a reflection API available to programs.
function M.capabilityFixtureKeepsPayloadAndOrderedDischargeSeparate()
    local first = T.functionCleanup("flow:first", "first")
    local second = T.functionCleanup("flow:second", "second")
    local owner = T.affine(T.string, {first, second})
    local narrowed = T.withOwnershipPayload(owner, T.literal("ready"))
    local fixture = {
        payload = T.unwrapOwnership(narrowed),
        obligation = narrowed.tag,
        cleanup = {narrowed.cleanups[1].id, narrowed.cleanups[2].id},
        roots = {},
        retention = "unretained",
    }
    -- Interned identity rather than the payload's id spelled out: the same literal is
    -- the same object, which is the stronger claim and does not depend on how an id
    -- happens to read.
    assert(fixture.payload == T.literal("ready"))
    assert(fixture.obligation == "affine")
    assert(fixture.cleanup[1] == first.id and fixture.cleanup[2] == second.id)
end

function M.ordinaryCapabilityKeepsCanonicalIdentityAndIgnoresNonflowFacts()
    local empty = T.capability(T.string)
    local facts = {}
    assert(T.capability(T.integer, facts) == empty)
    assert(T.capability(T.boolean, {exclusive = false, capturedBorrowRoots = false}) == empty)
    assert(T.capability(T.any, {loans = {}, roots = {}, anchors = {}, retentions = {}, regionRoot = false,}) == empty)
    assert(T.interned("capabilities", empty.id) == empty)
    assert(not empty.obligation and #empty.loans == 0 and #empty.anchors == 0 and #empty.retentions == 0)
    assert(next(facts) == nil, "reading capability must not add facts")
end

function M.capabilityRechecksAliasedAndInheritedFlowFacts()
    local facts, root = {}, {}
    local alias = facts
    local empty = T.capability(T.string, facts)
    alias.roots = {root}
    local borrowed = T.capability(T.string, facts)
    assert(borrowed ~= empty and #borrowed.loans == 1)
    assert(borrowed.loans[1].roots[1] == root)
    assert(T.capability(T.string, setmetatable({}, {__index = facts})) == borrowed)
    alias.roots = nil
    assert(T.capability(T.string, facts) == empty)
    alias.retention = root
    local retained = T.capability(T.string, facts)
    assert(retained ~= empty and retained.retentions[1].identity == root)
    alias.retention = nil
    alias.anchors = {{root = root}}
    assert(T.capability(T.string, facts).anchors[1].root == root)
    assert(#empty.loans == 0 and #empty.anchors == 0 and #empty.retentions == 0)
end

function M.emptyFactsPreserveOwnershipQualifiers()
    local empty = T.capability(T.string)
    local borrowed = T.capability(T.borrowed(T.string), {})
    local pinned = T.capability(T.pinned(T.string), {})
    local owner = T.capability(T.affine(T.string, {T.functionCleanup("flow:close", "close")}), {})
    assert(borrowed ~= empty and #borrowed.loans == 1)
    assert(pinned ~= empty and #pinned.anchors == 1)
    assert(owner ~= empty and owner.obligation)
end

local BATCH_LOANS = [[
local spans = require("bytes.span")

local interface Ticket
    join: function(takes self: Ticket): integer
end

local function close(takes _ticket: Ticket): nil
end

local interface Batch
    submit: function<T, I, const Out: string, const In: string>(
        borrows self: Batch,
        exclusive output: spans.WriteSpan<T, Out>,
        borrows input: spans.Span<I, In>
    ): affine(Ticket, close) borrows (self, output, input)
    cancel: function(borrows self: Batch): nil
end

local batch: Batch = nil as any
]]

local PARTITION_LOANS = BATCH_LOANS
    .. [[
local source = ffi.new<int32[1]>()
local input = spans.fromcarray(source, 1)
local storage = ffi.new<int32[8]>()
local output = spans.writecarray(storage, 8)
local split = output:splitat(4)
]]

local function checkPartitionLoans(body, rejected, setup)
    local found = diagnostics((setup or PARTITION_LOANS) .. body)
    if rejected then
        assert(#found > 0, "expected a partition loan conflict")
        for _, issue in ipairs(found) do
            assert(issue.code == rejected, issue.msg)
        end
    else
        assert(#found == 0, found[1] and found[1].msg)
    end
end

function M.partitionTicketsKeepSeparateWritersAndShareReaders()
    checkPartitionLoans(
        [[
local first = batch:submit(split.left, input)
local second = batch:submit(split.right, input)
batch:cancel()
local _first = first:join()
split.left[1] = 1 as int32
local _second = second:join()
split.right[1] = 2 as int32
]]
    )
    checkPartitionLoans(
        [[
local first = batch:submit(split.left, input)
local second = batch:submit(split.left, input)
local _first = first:join()
local _second = second:join()
]],
        "NUPP2607"
    )
end

function M.columnarPartitionsLendDisjointRowsAndKeepTheirLoansUntilJoin()
    local setup = BATCH_LOANS .. [[
local struct Position
    x: float32
    velocity: float32
end

]]
    local body = [[
local function update(
    borrows batch: Batch,
    exclusive whole: spans.WriteSpan<Position, "columnar">,
    borrows input: spans.Span<float32>
): nil
    local offset = whole:splitat(2)
    local split = offset.right:splitat(4)
    local first = batch:submit(split.left, input)
    local second = batch:submit(split.right, input)
    batch:cancel()
    offset.left[1].x = 7.0
    local _first = first:join()
    split.left[1].x = 1.0
    local _second = second:join()
    split.right[1].velocity = 2.0
end
]]
    checkPartitionLoans(body, nil, setup)
    checkPartitionLoans((body:gsub("offset%.left", "split.left")), "NUPP2607", setup)
end

function M.partitionTicketLoansEndAtJoinAndSurviveAConditionalJoin()
    checkPartitionLoans(
        [[
local first = batch:submit(split.left, input)
batch:cancel()
split.left[1] = 1 as int32
local _result = first:join()
]],
        "NUPP2607"
    )
    checkPartitionLoans(
        [[
local first = batch:submit(split.left, input)
if math.random() > 0.5 then
    local _result = first:join()
end
split.left[1] = 1 as int32
]],
        "NUPP2607"
    )
    checkPartitionLoans(
        [[
local first = batch:submit(split.left, input)
if math.random() > 0.5 then
    local _result = first:join()
else
    local _result = first:join()
end
split.left[1] = 1 as int32
]]
    )
end

function M.partitionTicketLoansCheckNativeIndexingAndSameStatementSubmission()
    checkPartitionLoans(
        [[
local first = batch:submit(split.left, input)
batch:cancel()
source[0] = 9 as int32
local _result = first:join()
]],
        "NUPP2607"
    )
    checkPartitionLoans(
        [[
local first = batch:submit(split.left, input)
local _value = storage[0]
local _result = first:join()
]],
        "NUPP2607"
    )
    checkPartitionLoans(
        [[
local first = batch:submit(split.left, input)
local _input = source[0]
local _result = first:join()
source[0] = 1 as int32
]]
    )
    checkPartitionLoans(
        [[
local first, second = batch:submit(split.left, input), batch:submit(split.left, input)
local _first = first:join()
local _second = second:join()
]],
        "NUPP2607"
    )
end

return M
