local testAssert = require("assert")
-- Projection member lookup, and the regressions the feature exists for.
--
-- A projection that answers concretely is that type. One that stays opaque reads its
-- effective bound's members, and reads them as itself: a `self`-returning member of
-- the bound answers the projection, not the contract.
local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local envMod = require("nupp.compiler.project.env")

local HERE = require("helpers.paths").tests
local env = envMod.new(HERE .. "/..")

local function diagnostics(source)
    env.loaded = {}
    local parsed = parser.parse(source, "test.nupp")
    testAssert.eq(#parsed.errors, 0, "syntax: " .. (parsed.errors[1] and parsed.errors[1].msg or ""))

    return check.check(parsed, "test.nupp", env)
end

local function codes(source)
    local out = {}
    for j, d in ipairs(diagnostics(source)) do
        out[j] = d.code
    end

    return table.concat(out, " ")
end

local function src(...)
    return table.concat({...}, "\n") .. "\n"
end

local function clean(source)
    testAssert.eq(codes(source), "", "expected clean check for:\n" .. source)
end

local function reports(source, want)
    testAssert.eq(codes(source), want, "for:\n" .. source)
end

local CONTRACTS = src(
    "local interface Named",
    "   name: string",
    "end",
    "local interface Counted",
    "   name: string",
    "   count: integer",
    "end",
    "local interface Cloneable",
    "   clone: function(self): self",
    "end"
)

local M = {}

function M.aProjectionThatClosesAMultiMemberCycleReportsOnce()
    reports(
        src(
            "local interface Pair",
            "   associated type First",
            "   associated type Second",
            "end",
            "local record Loop is Pair",
            "   associated type First = Loop.Second",
            "   associated type Second = Loop.First",
            "end",
            "return Loop"
        ),
        "NUPP2135"
    )
end

function M.aBoundFieldIsReadableAndWritable()
    clean(
        CONTRACTS .. src(
            "local interface Reader",
            "   associated type Item is Named",
            "end",
            "local function label<T is Reader>(item: T.Item): string",
            "   return item.name",
            "end",
            "local function rename<T is Reader>(item: T.Item): nil",
            "   item.name = \"x\"",
            "end",
            "return label, rename"
        )
    )
    reports(
        CONTRACTS .. src(
            "local interface Reader",
            "   associated type Item is Named",
            "end",
            "local function wrong<T is Reader>(item: T.Item): integer",
            "   return item.name",
            "end",
            "return wrong"
        ),
        "NUPP2002"
    )
end

-- The receiver override: `clone` answers the projection, not the contract.
function M.aSelfReturningBoundMemberAnswersTheProjection()
    clean(
        CONTRACTS .. src(
            "local interface Copies",
            "   associated type Item is Cloneable",
            "end",
            "local function twice<T is Copies>(item: T.Item): T.Item",
            "   return item:clone():clone()",
            "end",
            "return twice"
        )
    )
    -- A projection fits its bound, so answering `Cloneable` with one is fine. What
    -- must fail is the reverse: an upper bound cannot manufacture the answer.
    clean(
        CONTRACTS .. src(
            "local interface Copies",
            "   associated type Item is Cloneable",
            "end",
            "local function widens<T is Copies>(item: T.Item): Cloneable",
            "   return item:clone()",
            "end",
            "return widens"
        )
    )
    reports(
        CONTRACTS .. src(
            "local interface Copies",
            "   associated type Item is Cloneable",
            "end",
            "local function narrows<T is Copies>(c: Cloneable): T.Item",
            "   return c",
            "end",
            "return narrows"
        ),
        "NUPP2002"
    )
end

function M.anIntersectionBoundExposesBothMemberSets()
    clean(
        CONTRACTS .. src(
            "local interface Both",
            "   associated type Item is Named & Counted",
            "end",
            "local function describe<T is Both>(item: T.Item): string",
            "   return item.name .. tostring(item.count)",
            "end",
            "return describe"
        )
    )
end

function M.aUnionBoundExposesOnlyCommonMembers()
    local either = src("local interface Either", "   associated type Item is Named | Counted", "end")
    clean(
        CONTRACTS .. either .. src(
            "local function common<T is Either>(item: T.Item): string",
            "   return item.name",
            "end",
            "return common"
        )
    )
    reports(
        CONTRACTS .. either .. src(
            "local function uncommon<T is Either>(item: T.Item): integer",
            "   return item.count",
            "end",
            "return uncommon"
        ),
        "NUPP2004"
    )
end

function M.anUnboundedAssociatedTypeHasNoMembers()
    reports(
        src(
            "local interface Reader",
            "   associated type Item",
            "end",
            "local function nothing<T is Reader>(item: T.Item): string",
            "   return item.name",
            "end",
            "return nothing"
        ),
        "NUPP2004"
    )
end

-- A concrete answer bypasses the bound and uses what it actually carries.
function M.aConcreteAnswerUsesItsOwnMembers()
    clean(
        CONTRACTS .. src(
            "local record Tag is Named",
            "   name: string",
            "   extra: integer",
            "end",
            "local interface Reader",
            "   associated type Item is Named",
            "end",
            "local record Lines is Reader",
            "   associated type Item = Tag",
            "end",
            "local function extra(item: Lines.Item): integer",
            "   return item.extra",
            "end",
            "return extra"
        )
    )
end

function M.aChainedProjectionReachesItsMembers()
    clean(
        CONTRACTS .. src(
            "local interface Inner",
            "   associated type Leaf is Named",
            "end",
            "local interface Outer",
            "   associated type Step is Inner",
            "end",
            "local function reach<T is Outer>(leaf: T.Step.Leaf): string",
            "   return leaf.name",
            "end",
            "return reach"
        )
    )
end

-- The motivating case, both directions. `= self` explicitly.
function M.selfAnsweredExplicitlyResolvesToTheImplementor()
    local contract = src("local interface Holds", "   associated type Value", "end")
    clean(
        contract .. src(
            "local record Node is Holds",
            "   associated type Value = self",
            "   tag: string",
            "end",
            "local function tagOf(n: Node): Node.Value",
            "   return n",
            "end",
            "return tagOf"
        )
    )
    reports(
        contract .. src(
            "local record Node is Holds",
            "   associated type Value = self",
            "   tag: string",
            "end",
            "local function wrong(n: Node): Node.Value",
            "   return \"not a node\"",
            "end",
            "return wrong"
        ),
        "NUPP2002"
    )
end

-- The same through an inherited default, which is the copy-down.
function M.selfInheritedAsADefaultResolvesToTheImplementor()
    local contract = src("local interface Holds", "   associated type Value = self", "end")
    clean(
        contract .. src(
            "local record Node is Holds",
            "   tag: string",
            "end",
            "local function itself(n: Node): Node.Value",
            "   return n",
            "end",
            "return itself"
        )
    )
    reports(
        contract .. src(
            "local record Node is Holds",
            "   tag: string",
            "end",
            "local function wrong(n: Node): Node.Value",
            "   return \"not a node\"",
            "end",
            "return wrong"
        ),
        "NUPP2002"
    )
end

-- An interface's default stays opaque through the interface itself, so an
-- implementor that answers otherwise is not shadowed by it.
function M.anInterfaceDefaultStaysOpaqueThroughTheInterface()
    reports(
        src(
            "local interface Holds",
            "   associated type Value = string",
            "end",
            "local function assumed(v: Holds.Value): string",
            "   return v",
            "end",
            "return assumed"
        ),
        "NUPP2002"
    )
end

-- The Tecs shape, in both directions. The components answering are records, because
-- an interface's `=` is a default its implementors may override, so a value known
-- only as the interface cannot be said to answer it.
function M.theMotivatingShapeResolvesThroughConcreteComponents()
    local world = src(
        "local interface Component",
        "   componentId: integer",
        "   associated type Value = self",
        "end",
        "local record Health is Component",
        "   componentId: integer",
        "   associated type Value = number",
        "end",
        "local record Position is Component",
        "   componentId: integer",
        "   x: number",
        "end",
        "local record Archetype",
        "   function get<C is Component>(self, component: C): {C.Value}",
        "      return nil as any",
        "   end",
        "end",
        "local arch = Archetype()",
        "local health = Health(componentId = 2)",
        "local position = Position(componentId = 1, x = 0)"
    )
    clean(
        world .. src(
            "local held: {Position} = arch:get(position)",
            "local raw: {number} = arch:get(health)",
            "return held, raw"
        )
    )
    -- The lie the feature exists to stop: the column holds numbers, not components.
    reports(world .. src("local wrong: {Health} = arch:get(health)", "return wrong"), "NUPP2001")
    reports(world .. src("local wrong: {string} = arch:get(position)", "return wrong"), "NUPP2001")
end

-- And the consequence of interface opacity, stated outright: a component known only
-- as the interface that defaults it does not expose the default.
function M.anInterfaceTypedComponentStaysOpaque()
    reports(
        src(
            "local interface Component",
            "   componentId: integer",
            "   associated type Value = self",
            "end",
            "local interface ScalarComponent<E> is Component",
            "   componentId: integer",
            "   associated type Value = E",
            "end",
            "local record Archetype",
            "   function get<C is Component>(self, component: C): {C.Value}",
            "      return nil as any",
            "   end",
            "end",
            "local arch = Archetype()",
            "local health: ScalarComponent<number> = nil as any",
            "local raw: {number} = arch:get(health)",
            "return raw"
        ),
        "NUPP2001"
    )
end

-- `T is ConcreteRecord` has one inhabitant, so its projections reduce.
function M.aBinderBoundedByARecordReduces()
    local contract = src(
        "local interface Holds",
        "   associated type Value",
        "end",
        "local record Node is Holds",
        "   associated type Value = string",
        "end"
    )
    clean(contract .. src("local function held<T is Node>(n: T): T.Value", "   return \"x\"", "end", "return held"))
    reports(
        contract .. src("local function wrong<T is Node>(n: T): T.Value", "   return 42", "end", "return wrong"),
        "NUPP2002"
    )
end

-- A fixed equality is a promise the contract makes, so it resolves through the
-- contract. This is what a default cannot do: an implementor may answer otherwise,
-- so a value known only as the interface cannot rely on one.
local SCALAR = src(
    "local interface Component",
    "   componentId: integer",
    "   associated type Value = self",
    "end",
    "local interface ScalarComponent<E> is Component",
    "   componentId: integer",
    "   associated type Value == E",
    "end",
    "local record Position is Component",
    "   componentId: integer",
    "   x: number",
    "end",
    "local record Archetype",
    "   function get<C is Component>(self, component: C): {C.Value}",
    "      return nil as any",
    "   end",
    "end",
    "local arch = Archetype()",
    "local health: ScalarComponent<number> = nil as any",
    "local position = Position(componentId = 1, x = 0)"
)

function M.theInterfaceTypedMotivatingCaseResolves()
    clean(
        SCALAR .. src(
            "local raw: {number} = arch:get(health)",
            "local held: {Position} = arch:get(position)",
            "return raw, held"
        )
    )
    reports(SCALAR .. src("local wrong: {string} = arch:get(health)", "return wrong"), "NUPP2001")
    reports(SCALAR .. src("local wrong: {ScalarComponent<number>} = arch:get(health)", "return wrong"), "NUPP2001")
end

function M.aFixedEqualityFollowsGenericInstantiation()
    clean(
        SCALAR .. src(
            "local text: ScalarComponent<string> = nil as any",
            "local raw: {string} = arch:get(text)",
            "return raw"
        )
    )
    reports(
        SCALAR .. src(
            "local text: ScalarComponent<string> = nil as any",
            "local raw: {number} = arch:get(text)",
            "return raw"
        ),
        "NUPP2001"
    )
end

function M.aDefaultStaysOpaqueAndOverridable()
    -- opaque through the interface that defaults it
    reports(
        src(
            "local interface Holds",
            "   associated type Value = string",
            "end",
            "local function assumed(v: Holds.Value): string",
            "   return v",
            "end",
            "return assumed"
        ),
        "NUPP2002"
    )
    -- and an implementor may still answer otherwise
    clean(
        src(
            "local interface Holds",
            "   associated type Value = string",
            "end",
            "local record Otherwise is Holds",
            "   associated type Value = integer",
            "end",
            "local function held(n: Otherwise.Value): integer",
            "   return n",
            "end",
            "return held"
        )
    )
end

function M.aConcreteAnswerMustEqualAFixedConstraint()
    local contract = src("local interface Fixes", "   associated type Value == string", "end")
    clean(contract .. src("local record Agrees is Fixes", "   associated type Value = string", "end", "return Agrees"))
    reports(
        contract .. src("local record Differs is Fixes", "   associated type Value = integer", "end", "return Differs"),
        "NUPP2127"
    )
end

function M.aDerivedFixedConstraintRefinesABaseDefault()
    clean(
        src(
            "local interface Base",
            "   associated type Value = string",
            "end",
            "local interface Derived is Base",
            "   associated type Value == integer",
            "end",
            "local function held(v: Derived.Value): integer",
            "   return v",
            "end",
            "return held"
        )
    )
end

function M.conflictingFixedConstraintsReport()
    reports(
        src(
            "local interface A",
            "   associated type Value == string",
            "end",
            "local interface B",
            "   associated type Value == integer",
            "end",
            "local record Taker is A, B",
            "   associated type Value = string",
            "end",
            "return Taker"
        ),
        "NUPP2127"
    )
end

function M.aFixedValueMustSatisfyItsOwnBound()
    reports(
        CONTRACTS .. src(
            "local interface Fixes",
            "   associated type Value is Named == integer",
            "end",
            "return Fixes"
        ),
        "NUPP2116"
    )
end

function M.unionsDistributeAcrossFixedAlternatives()
    clean(
        SCALAR .. src(
            "local either: ScalarComponent<number> | ScalarComponent<number> = nil as any",
            "local raw: {number} = arch:get(either)",
            "return raw"
        )
    )
end

function M.fixedEqualityIsInterfaceOnly()
    reports(
        src(
            "local interface Holds",
            "   associated type Value",
            "end",
            "local record Node is Holds",
            "   associated type Value == string",
            "end",
            "return Node"
        ),
        "NUPP2128"
    )
end

local SOURCES = [[
local interface Source
    associated type Item
end
local record Lines is Source
    associated type Item = string
end
local record Words is Source
    associated type Item = string
end
local record Numbers is Source
    associated type Item = integer
end
]]

function M.projectionEqualitiesApplyInsideTheBodyAndAtCalls()
    clean(
        SOURCES
        .. [[
local function transfer<A is Source, B is Source>(a: A, b: B, value: A.Item): B.Item
    where A.Item == B.Item
    return value
end
local function read<S is Source>(source: S, value: S.Item): string where S.Item == string
    return value
end
local function use(a: Lines, b: Words): string
    return read(a, transfer(a, b, "hello"))
end
return use
]]
    )
end

function M.aProjectionEqualityIsExactAndReportsBothAnswers()
    local issues = diagnostics(
        SOURCES
        .. [[
local function transfer<A is Source, B is Source>(a: A, b: B, value: A.Item): B.Item
    where A.Item == B.Item
    return value
end
local function use(a: Lines, b: Numbers): integer
    return transfer(a, b, "hello")
end
return use
]]
    )
    testAssert.eq(#issues, 1)
    testAssert.eq(issues[1].code, "NUPP2151")
    assert(issues[1].msg:find("A.Item == B.Item", 1, true), issues[1].msg)
    assert(issues[1].msg:find("got string and integer", 1, true), issues[1].msg)
    reports(
        SOURCES
        .. [[
local function read<S is Source>(source: S, value: S.Item): number where S.Item == number
    return value
end
local function use(s: Numbers): number
    return read(s, 42)
end
return use
]],
        "NUPP2151"
    )
end

function M.equalitiesAreTransitiveAndDoNotEscapeTheBody()
    clean(
        SOURCES
        .. [[
local function convert<A is Source, B is Source, C is Source>(a: A, b: B, c: C, value: A.Item): string
    where A.Item == B.Item, B.Item == C.Item, C.Item == string
    return value
end
return convert
]]
    )
    reports(
        SOURCES
        .. [[
local function outer<A is Source, B is Source>(a: A, b: B, value: A.Item): B.Item
    local function inner(item: A.Item): B.Item where A.Item == B.Item
        return item
    end
    return value
end
return outer
]],
        "NUPP2002"
    )
end

function M.equalProjectionsShareTheBoundsOfBothContracts()
    clean(
        CONTRACTS
        .. [[
local interface NamedSource
    associated type Item is Named
end
local interface CountedSource
    associated type Item is Counted
end
local function read<A is NamedSource, B is CountedSource>(a: A, b: B, item: A.Item): integer
    where A.Item == B.Item
    return item.count
end
return read
]]
    )
end

function M.callableAssignmentAlignsTheParametersOfMatchingEqualities()
    clean(
        SOURCES
        .. [[
local function read<S is Source>(source: S, value: S.Item): S.Item where S.Item == string
    return "hello"
end
local required: function<X is Source>(source: X, value: X.Item): X.Item where X.Item == string = read
local function use(source: Lines): string
    return required(source, "hello")
end
return use
]]
    )
end

function M.aCallableCannotLoseItsEqualityRequirementOnAssignment()
    reports(
        SOURCES
        .. [[
local function read<S is Source>(source: S, value: S.Item): S.Item where S.Item == string
    return "hello"
end
local unrestricted: function<S is Source>(source: S, value: S.Item): S.Item = read
return unrestricted
]],
        "NUPP2001"
    )
end

function M.coroutineWrappersCheckTheOriginalProjectionEquality()
    local body = [[
local function read<S is Source>(source: S): S.Item where S.Item == string
    return "hello"
end
]]
    clean(
        SOURCES
        .. body
        .. [[
local function use(source: Lines): thread
    local wrapped = coroutine.wrap(read)
    wrapped(source)
    return coroutine.create(read, source)
end
return use
]]
    )
    reports(
        SOURCES
        .. body
        .. [[
local function use(source: Numbers, first: Lines, start: boolean): nil
    local wrapped = coroutine.wrap(read)
    if start then
        wrapped(first)
    end
    wrapped(source)
end
return use
]],
        "NUPP2151"
    )
    reports(
        SOURCES .. body .. [[
local function use(): thread
    return coroutine.create(read)
end
return use
]],
        "NUPP2151"
    )
end

function M.yieldingConstrainedBodiesBindTheirStartArguments()
    local body = [[
local function yielding<S is Source>(source: S) yields (S.Item) resumes () where S.Item == string
    coroutine.yield("hello")
end
]]
    clean(
        SOURCES
        .. body
        .. [[
local function use(source: Lines): thread
    return coroutine.create(yielding, source)
end
return use
]]
    )
    reports(
        SOURCES .. body .. [[
local function use(): nil
    local wrapped = coroutine.wrap(yielding)
end
return use
]],
        "NUPP2151"
    )
end

return M
