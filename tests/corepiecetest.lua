local test = require("assert")
local program = require("nupp.compiler.vm.programgraph")
local route = require("nupp.compiler.pe.route")
local executable = require("nupp.compiler.vm.coregraphexecutable")
local corepiece = require("nupp.compiler.vm.corepiece")
local corelink = require("nupp.compiler.vm.corelink")
local writer = require("nupp.compiler.vm.coreartifact")
local localrecord = require("nupp.compiler.vm.localrecord")
local recordfactory = require("tests.helpers.recordfactory")
local checkedProgram = require("tests.helpers.checkedprogram")
local untyped = require("tests.helpers.untyped").untyped
local M = {}

local ALPHA = [[
export function double(value: integer): integer return value * 2 end
export function triple(value: integer): integer return value * 3 end
export record Counter
    value: integer
    constructor(self, value: integer)
        self.value = value
    end
    function bump(self, by: integer): integer
        self.value = self.value + by
        return self.value
    end
end
]]

local BETA = [[
local alpha = require("pieces.alpha")

local function adder(n: integer): function(integer): integer
    return function(x: integer): integer return x + n end
end
export function sixfold(value: integer): integer
    local counter = alpha.Counter(value)
    counter:bump(1)
    return adder(0)(alpha.double(alpha.triple(counter.value - 1)))
end
]]

local MAIN = [[
local alpha = require("pieces.alpha")
local beta = require("pieces.beta")
local function apply(f: function(integer): integer, value: integer): integer
    return f(value)
end
export const result = beta.sixfold(apply(alpha.double, 1))
]]

local function sources(alpha)
    return {
        {name = "pieces.alpha", text = alpha or ALPHA},
        {name = "pieces.beta", text = BETA},
        {name = "pieces.main", text = MAIN}
    }
end

function M.reusesOnlyTheDeadRecordAfterReadingItsFields()
    local moduleName = "pieces.recordreuse"
    local catalog = checkedProgram({
        {
            name = moduleName,
            text = [[
export function swapped(value: integer): integer
    local record Pair
        x: integer
        y: integer
    end
    local previous = Pair(x = value, y = value + 1)
    local nextPair = Pair(x = previous.y, y = previous.x)
    return nextPair.x * 10 + nextPair.y
end

export function withLiveAlias(value: integer): integer
    local record Pair
        x: integer
        y: integer
    end
    local previous = Pair(x = value, y = value + 1)
    local alias = previous
    local nextPair = Pair(x = previous.y, y = previous.x)
    return alias.x * 100 + nextPair.x * 10 + nextPair.y
end

local record TakenPair
    left: integer
    right: integer
end

local function rebuild(takes old: TakenPair): TakenPair
    local raw = @unsafe own.release(old)
    return TakenPair(left = raw.left + 10, right = raw.right)
end

local first = TakenPair(left = 1, right = 2)
local alias = first
local second = rebuild(first)
assert(alias.left == 1)
assert(second.left == 11 and second ~= alias)

export const result = swapped(2) + withLiveAlias(2)
]],
        },
    })

    local function tables(name)
        local owner = program.select(catalog, moduleName, name)
        local graph = program.ownerGraph(catalog, owner, route.profile({keepRecords = true}))
        local allocations = 0
        local rawWrites = 0
        local rawSet = require("nupp.compiler.vm.corelibrary").id("RAWSET")
        for _, block in ipairs(graph.blocks) do
            for at, op in ipairs(block.op) do
                if op == "LibCall" and block.args[at][1] == rawSet then
                    rawWrites = rawWrites + 1
                end
            end
        end
        for _, decision in ipairs(localrecord.decisions(graph)) do
            local site = assert(decision.site, decision.reason)
            if site.block.op[site.at] == "NewTable" then
                allocations = allocations + 1
            end
        end

        return allocations, rawWrites
    end

    local reuse, rawWrites = tables("swapped")
    test.eq(reuse, 1)
    test.eq(rawWrites, 2)
    test.eq(tables("withLiveAlias"), 2)
    test.eq(tables("rebuild"), 1)
end

-- The program `compiled`, derived as its pieces link: each module typed alone.
local function derived(compiled)
    return executable.fromChecked(compiled, 8, nil, nil, true)
end

local function whole(alpha)
    return derived(program.compile(checkedProgram(sources(alpha)), route.profile()))
end

local function pieces(alpha)
    return corepiece.compile(checkedProgram(sources(alpha)))
end

local function copyPieces(original, first)
    local copy = {}
    for index, piece in ipairs(original) do
        copy[index] = piece
    end
    copy[1] = first or copy[1]

    return copy
end

-- Module alpha alone, as `text` spells it, as a piece.
local function alone(text)
    local built = corepiece.compile(checkedProgram({{name = "pieces.alpha", text = text}}))
    return built[#built]
end

-- Where `actual` first differs from `expected`, leaving out the semantic graphs
-- and contracts a linked executable keeps in its pieces.
local function difference(actual, expected, path)
    if type(actual) ~= type(expected) then
        return path .. ": " .. type(actual) .. " for " .. type(expected)
    elseif type(actual) ~= "table" then
        if actual == expected and (type(actual) ~= "number" or math.type(actual) == math.type(expected)) then
            return nil
        end
        return path .. ": " .. tostring(actual) .. " for " .. tostring(expected)
    end
    for key, item in pairs(expected) do
        if not (path == "semantic" and (key == "graphs" or key == "contracts")) then
            local found = difference(actual[key], item, path .. "." .. tostring(key))
            if found then
                return found
            end
        end
    end
    for key in pairs(actual) do
        if expected[key] == nil then
            return path .. "." .. tostring(key) .. ": unexpected"
        end
    end

    return nil
end

local function same(linked, expected)
    for _, key in ipairs({
        "version",
        "profile",
        "entry",
        "initializers",
        "functions",
        "instructionCount",
        "instanceCapacity",
        "instanceCreations",
        "frameDepth",
        "diagnostics",
        "callOrigins"
    }) do
        local found = difference(linked[key], expected[key], key)
        assert(found == nil, found)
    end
    for _, key in ipairs({"schema", "entry", "modules", "catalog", "signatures"}) do
        local found = difference(linked.semantic[key], expected.semantic[key], "semantic." .. key)
        assert(found == nil, found)
    end
    test.eq(writer.encode(linked, {0}, 16, nil).bytes, writer.encode(expected, {0}, 16, nil).bytes)
end

local function refuses(action, message)
    local ok, problem = pcall(action)
    test.eq(ok, false)
    assert(tostring(problem):find(message, 1, true), tostring(problem))
end

local function deepCopy(value, seen)
    if type(value) ~= "table" then
        return value
    end
    seen = seen or {}
    if seen[value] then
        return seen[value]
    end
    local copy = {}
    seen[value] = copy
    for key, item in pairs(value) do
        copy[deepCopy(key, seen)] = deepCopy(item, seen)
    end

    return copy
end

-- The first instruction of `fn` with opcode `name`: its byte offset, from zero.
local function findOp(fn, name)
    local id = require("nupp.compiler.vm.corebytecode").describe(name).id
    for pc = 1, fn.instructionCount do
        if fn.code:byte((pc - 1) * 16 + 1) == id then
            return (pc - 1) * 16
        end
    end
end

local function patch(code, at, bytes)
    return code:sub(1, at) .. bytes .. code:sub(at + #bytes + 1)
end

function M.keptPiecesRevalidateTheirContractsOnLoad()
    local piececontracts = require("nupp.compiler.vm.piececontracts")
    -- One case edits an instruction of today's interpreter.
    local built = untyped(pieces)
    for _, piece in ipairs(built) do
        test.eq(piececontracts.check(piece), nil, piece.module.name)
    end
    -- Beta's adder makes a closure of a function capturing `n`, and calls
    -- alpha's functions.
    local beta = built[2]
    local maker, closed
    for at, fn in ipairs(beta.functions) do
        if findOp(fn, "NewClosure") then
            maker = at
        end
    end
    assert(maker, "beta makes a closure")
    for at, owner in ipairs(beta.owners) do
        if owner.parent == maker - 1 then
            closed = at
        end
    end
    assert(closed and beta.owners[closed].captures == 1, "the closed function records its capture")
    local caller = beta.contracts[1].owner + 1

    local function refused(message, change)
        local piece = deepCopy(beta)
        change(piece)
        local problem = piececontracts.check(piece)
        assert(problem and problem:find(message, 1, true), tostring(problem) .. " for " .. message)
    end

    refused("unknown piece format", function(piece)
        piece.format = "core-piece/3"
    end)
    -- Captures.
    refused("a closure differs from its function's captures", function(piece)
        piece.owners[closed].captures = 2
    end)
    refused("an upvalue read is past its owner's captures", function(piece)
        local fn = piece.functions[closed]
        fn.code = patch(fn.code, assert(findOp(fn, "GetUpval")) + 4, "\200\0\0\0")
    end)
    refused("a closure is of a function not nested in its owner", function(piece)
        piece.owners[closed].parent = 0
    end)
    -- Physical ownership.
    refused("a function is not nested in an owner before it", function(piece)
        piece.owners[closed].parent = closed - 1
    end)
    refused("the first owner is not the initializer", function(piece)
        piece.owners[1].kind = "function"
    end)
    refused("relocations differ from code", function(piece)
        table.remove(piece.relocations[maker])
    end)
    -- Refined types.
    refused("unknown parameter kind", function(piece)
        piece.signatures[piece.owners[closed].signature + 1].params[1] = "integer"
    end)
    refused("unknown result kind", function(piece)
        piece.signatures[piece.owners[closed].signature + 1].result = "string"
    end)
    refused("a call is not by its callee's signature", function(piece)
        local contract = piece.contracts[1]
        contract.signature = piece.owners[1].signature
        piece.functions[caller].calls[1].signature = contract.signature
    end)
    refused("a call differs from its contract", function(piece)
        piece.functions[caller].calls[1].signature = piece.owners[1].signature
    end)
    -- Checked effects.
    refused("a call is pure", function(piece)
        piece.contracts[1].effect = 0
    end)
    refused("a pure owner makes a call", function(piece)
        piece.owners[caller].effect = 0
    end)
    refused("a contract names no target", function(piece)
        piece.contracts[1].target = #piece.owners + #piece.symbols
    end)
    refused("a function has no code", function(piece)
        piece.functions[maker].code = 7
    end)
end

-- A frame parked at a call is resumed by its record: the runtime refuses a
-- program whose records differ from its code, so a kept piece is held to them.
function M.keptPiecesRevalidateWhereTheirCallsResume()
    local piececontracts = require("nupp.compiler.vm.piececontracts")
    local beta = pieces()[2]
    local caller
    for at, fn in ipairs(beta.functions) do
        if #fn.calls > 1 then
            caller = at
        end
    end
    assert(caller, "beta calls more than once")
    for _, case in ipairs({
        {
            "a call resumes outside its function",
            function(call, fn)
                call.pc = fn.instructionCount
            end
        },
        {
            "a call record names no call",
            function(call)
                call.pc, call.resumePC = call.pc - 1, call.resumePC - 1
            end
        },
        {
            "a call does not resume at the next instruction",
            function(call)
                call.resumePC = call.resumePC + 1
            end
        },
        {
            "a call's window is past its frame",
            function(_, fn)
                fn.valueCount = 2
            end
        },
        {
            "a call's window is past its frame",
            function(call)
                call.resultSlot = call.resultSlot + 1
            end
        },
        {
            "a call's window is past its frame",
            function(call)
                call.wanted = 0
            end
        },
        {
            "a call's window is past its frame",
            function(call, fn)
                call.spread = true
                fn.valueCount = call.argumentBase + math.max(call.argumentCount, call.wanted) + 1
            end
        },
        {
            "lines differ from code",
            function(_, fn)
                fn.lines[#fn.lines] = nil
            end
        }
    }) do
        local piece = deepCopy(beta)
        local fn = piece.functions[caller]
        case[2](fn.calls[1], fn)
        local problem = piececontracts.check(piece)
        assert(problem and problem:find(case[1], 1, true), tostring(problem) .. " for " .. case[1])
    end
end

function M.projectPiecesTravelAcrossRootsAndFollowTheCurrentProgram()
    local projects = require("nupp.core.projectpieces")
    local codec = require("nupp.core.piecestore")
    local entries = {}
    local store = {
        emissionKey = function(input)
            return input
        end,
        lookup = function(key)
            return entries[key] and codec.decodePiece(entries[key])
        end,
        keep = function(key, piece)
            entries[key] = codec.encodePiece(piece)
        end,
        -- It keeps nothing of a module's last build, so each piece is whole or new.
        reuse = function()
        end,
        close = function()
        end,
    }
    local profile = route.profile()

    local function build(directory, modules)
        local catalog = checkedProgram(modules, nil, directory)
        local pieces, reused = projects.compile(catalog, store)
        local linked = corelink.link(pieces, modules[#modules].name)
        local expected = derived(program.compile(checkedProgram(modules, nil, directory), profile))
        same(linked, expected)

        return reused, #pieces
    end

    local cold, count = build("/first", sources())
    test.eq(cold, 0)
    test.eq(build("/different/location", sources()), count)
    local changed = sources(ALPHA:gsub("value %* 2", "value * 5"))
    local reused = build("/third", changed)
    assert(reused > 0 and reused < count, "the edited producer is rebuilt and unchanged pieces are reused")
    table.insert(changed, 1, {name = "pieces.other", text = "export const n = 7"})
    assert(build("/fourth", changed) > 0, "relocating pieces into a different program lost all reuse")
end

function M.projectPiecesTrackFactsReplacedAtTheSamePath()
    if not require("nupp.compiler.vm.framearrays").enabled then
        test.suite.skip("needs frame arrays")
    end
    local projects = require("nupp.core.projectpieces")
    local storeFor = require("nupp.core.piecestore").project
    local target = require("nupp.compiler.vm.coretarget")
    local codec = require("nupp.compiler.project.nativeplaincodec")
    local fs = require("nupp.compiler.fs")
    local withVariables = require("tests.helpers.variables").with
    local root = require("tests.helpers.paths").root
    local home = os.tmpname()
    os.remove(home)
    local file = home .. "/catalog-facts"
    local input = sources()
    input[
        #input
    ].text = input[
        #input
    ].text
        .. [[
export function choose(key: any, left: any, right: any): any
    local values: {any} = {left, right}
    return values[key]
end
]]
    local slot = require("nupp.compiler.vm.corebytecode").coreOnly().FrameGet + 1

    local function build(warm, frameGet)
        local catalog = checkedProgram(input)
        catalog.runtimeTarget = target.capture()
        local store = storeFor(root, catalog.runtimeTarget)
        if store == nil then
            test.suite.skip("needs a compiler that can name its pieces")
        end
        local pieces, reused = projects.compile(catalog, store)
        test.eq(reused, warm and #pieces or 0)
        local emitted = false
        for _, piece in ipairs(pieces) do
            if piece.module.name == "pieces.main" then
                for _, fn in ipairs(piece.functions) do
                    emitted = emitted or findOp(fn, "FrameGet") ~= nil
                end
            end
        end
        test.eq(emitted, frameGet)
        same(corelink.link(pieces, "pieces.main"), derived(program.compile(catalog, route.profile())))
    end

    withVariables(
        {NUPP_CACHE_HOME = home, NUPP_CORE_RUNTIME_FACTS = file, NUPP_CORE_SELF_BUILD_TARGET = false},
        function()
            assert(fs.writeFile(file, codec.encode({dispatch = {[slot] = "FrameGet"}})))
            build(false, true)
            build(true, true)
            assert(fs.writeFile(file, codec.encode({dispatch = {}})))
            build(false, false)
            build(true, false)
        end
    )
    os.remove(home, true)
end

function M.unannotatedImportedMethodsRetainTheirOpenResultSummary()
    local alpha = ALPHA:gsub(
        "    function bump",
        [[
    function touch(self, by: integer, optional: integer?)
        self.value = self.value + by
    end
    function bump]],
        1
    )
    local fixtures = sources(alpha)
    fixtures[2].text = BETA:gsub("counter:bump%(1%)", "counter:touch(1)\n    counter:bump(0)")
    local profile = route.profile()
    local expected = derived(program.compile(checkedProgram(fixtures), profile))
    local linked = corelink.link(corepiece.compile(checkedProgram(fixtures)), "pieces.main")
    same(linked, expected)
end

function M.importedConstructorAcceptsAnAliasAndAnOmittedArgument()
    local alpha = ALPHA:gsub("constructor%(self, value: integer%)", "constructor(self, value: integer?)")
        :gsub("self.value = value", "self.value = value or 2")
    local main = [[
local {Counter} = require("pieces.alpha")
local counter = Counter()
export const result = counter.value
]]
    local catalog = checkedProgram({{name = "pieces.alpha", text = alpha}, {name = "pieces.main", text = main}})
    local profile = route.profile()
    local linked = corelink.link(corepiece.compile(catalog), "pieces.main")
    local expected = derived(program.compile(catalog, profile))
    same(linked, expected)
end

function M.describingCheckedSyntaxAgainKeepsForwardLocals()
    local source = [[
local walk: function(integer): integer
function walk(value: integer): integer
    if value > 0 then return walk(value - 1) end
    return value
end
export const result = walk(3)
]]
    local catalog = checkedProgram({{name = "pieces.main", text = source}})
    local input = catalog.modules[#catalog.modules]
    local symbols = {}
    for index, definition in ipairs(input.parsed.symbols) do
        symbols[index] = definition
    end
    input.parsed.symbols = symbols
    local rebuilt = program.describe(
        {{name = input.name, path = input.path, parsed = input.parsed, diagnostics = {}}},
        "pieces.main"
    )
    test.eq(#rebuilt.owners, #catalog.owners)
end

function M.linkedProgramMatchesItsWholeProgramBuild()
    local built = pieces()
    test.eq(built[#built - 1].module.name, "nupp.runtime.provider.corerecord")
    test.eq(built[#built].module.name, "pieces.main")
    local linked = corelink.link(built, "pieces.main")
    same(linked, whole())
    executable.validate(linked)
    -- It reaches across modules by symbols, and its closures by local ids.
    local named = {}
    for _, piece in ipairs(built) do
        for _, symbol in ipairs(piece.symbols) do
            named[symbol.kind] = (named[symbol.kind] or 0) + 1
        end
    end
    assert(named.module and named.module >= 2, "requires are module symbols")
    assert(named["function"] and named["function"] >= 1, "calls across modules are function symbols")
    assert(linked.diagnostics ~= nil, "a tail call keeps its program's call diagnostics")
end

function M.catalogPiecesRelocateTheirEncodedInstructions()
    local profile = route.profile()
    local catalog = checkedProgram(sources())
    local state = corepiece.program(catalog)
    for index in ipairs(catalog.modules) do
        corepiece.start(state, index)
    end
    local compact = {}
    local emission = corepiece.emissionState(state)
    for index in ipairs(catalog.modules) do
        compact[index] = corepiece.finish(emission, index, false)
    end
    local linked = corelink.link(compact, "pieces.main")
    local expected = corelink.link(pieces(), "pieces.main")
    assert(#linked.functions > 0)
    for _, fn in ipairs(linked.functions) do
        test.eq(fn.instructions, nil)
        test.eq(fn.positions, nil)
        test.eq(fn.blockPCs, nil)
    end
    test.eq(writer.encode(linked, {0}, 16, nil).bytes, writer.encode(expected, {0}, 16, nil).bytes)

    -- A rebuild's workers keep the same pieces a cold build does.
    local rebuilt = corelink.link(corepiece.compile(catalog, nil, nil, false), "pieces.main")
    test.eq(rebuilt.functions[1].instructions, nil)
    same(rebuilt, linked)
end

function M.legacySeedCatalogKeepsTheCheckedProgram()
    local transport = require("nupp.core.transportbundle")
    local code = corelink.link(pieces(), "pieces.main")
    local native, catalog = {}, {}
    for index = 1, 256 do
        native[index], catalog[index] = 4, 0
    end
    local program = writer.encode(code, native, 8, nil).bytes
    local legacy = transport.encode("aarch64", 0, ("\0"):rep(8), program, 1048576, 1)
    local expected = transport.catalog(writer.encode(code, catalog, 8, nil).bytes, 1048576, 1, 0)
    test.eq(transport.promoteBootstrap(legacy), expected)
    refuses(
        function()
            transport.promoteBootstrap(legacy:sub(1, -2))
        end,
        "invalid bootstrap bundle extent"
    )
end

function M.unchangedPiecesRelinkAfterAnEarlyModuleGainsAFunction()
    local before = pieces()
    local edited = "export function zero(): integer return 0 end\n" .. ALPHA
    local after = pieces(edited)
    -- The new function precedes every function of the later modules, so each
    -- of their owners moves; their pieces do not change.
    local relinked = corelink.link(copyPieces(before, after[1]), "pieces.main")
    local expected = whole(edited)
    same(relinked, expected)
    same(corelink.link(after, "pieces.main"), expected)
end

function M.aotProfilesFindTheSameDefinitionAfterOwnerNumbersMove()
    local guestaot = require("nupp.core.guestaot")
    local text = "nupp-aot-profile/1\npieces.beta\tsixfold\npieces.main\tremoved\n"
    local names = guestaot.readProfile(text)
    local before = corelink.link(pieces(), "pieces.main", nil, true)
    local edited = "export function zero(): integer return 0 end\n" .. ALPHA
    local after = corelink.link(pieces(edited), "pieces.main", nil, true)
    local first, absent = guestaot.resolveProfile(names, corelink.profileOwners(before))
    local shifted, stillAbsent = guestaot.resolveProfile(names, corelink.profileOwners(after))
    test.eq(#first, 1)
    test.eq(shifted[1], first[1] + 1)
    test.eq(absent[1], "pieces.main\tremoved")
    test.eq(stillAbsent[1], absent[1])
    local moved, kept = after.functions[shifted[1] + 1], before.functions[first[1] + 1]
    test.eq(moved.source, kept.source)
    test.eq(moved.defined[1], kept.defined[1])
    test.eq(writer.encode(after, {0}, 16, nil).bytes, writer.encode(whole(edited), {0}, 16, nil).bytes)
end

function M.linkingHoldsSymbolsToTheirTargets()
    local before = pieces()
    local renamed = alone(ALPHA:gsub("bump", "raise"))
    local retyped = alone(
        ALPHA:gsub(
            "function bump%(self, by: integer%): integer",
            "function bump(self, by: integer, more: integer): integer"
        )
    )

    local function linked(first)
        return function()
            return corelink.link(copyPieces(before, first), "pieces.main")
        end
    end

    refuses(linked(renamed), "is missing")
    refuses(linked(retyped), "not the")
    refuses(
        function()
            local missing = copyPieces(before)
            table.remove(missing, 1)
            return corelink.link(missing, "pieces.main")
        end,
        "is not linked"
    )
    refuses(
        function()
            local wrongOrder = copyPieces(before)
            local beta = table.remove(wrongOrder, 2)
            wrongOrder[#wrongOrder + 1] = beta
            return corelink.link(wrongOrder, "pieces.main")
        end,
        "entry module must initialize last"
    )
    refuses(
        function()
            local duplicate = copyPieces(before)
            duplicate[2] = duplicate[1]
            return corelink.link(duplicate, "pieces.main")
        end,
        "duplicate module"
    )
end

function M.linkingHoldsWhatAPieceReadOfAnotherInitializer()
    local function compiled(flag)
        return corepiece.compile(
            checkedProgram({
                {name = "pieces.flag", text = flag},
                {name = "pieces.reader", text = "local flag = require(\"pieces.flag\")\nreturn flag"}
            })
        )
    end

    local built = compiled("return true")
    test.eq(built[2].observed["pieces.flag"], "boolean")
    local changed = compiled("return 1")
    refuses(
        function()
            return corelink.link({changed[1], built[2]}, "pieces.reader")
        end,
        "was built reading pieces.flag as boolean"
    )
    same(
        corelink.link(built, "pieces.reader"),
        derived(
            program.compile(
                checkedProgram({
                    {name = "pieces.flag", text = "return true"},
                    {name = "pieces.reader", text = "local flag = require(\"pieces.flag\")\nreturn flag"}
                }),
                route.profile()
            )
        )
    )
end

-- Runs `action` with programs compiled for the typed interpreter, when this process's
-- runtime runs what they compile to.
local function withTyped(action)
    executable.useTyped(true)
    local ok, problem = pcall(function()
        if executable.typedFor(require("nupp.compiler.vm.coretarget").capture()) then
            action()
        end
    end)
    executable.useTyped(nil)
    assert(ok, problem)
end

-- A record's methods are what one module calls of another by name: an exported function
-- is called through the value the module holds. `double` has the entry its declaration
-- gives it. `first` answers what an unknown read did, so its entry gives a value where
-- its declaration says an integer. `count` takes any number of arguments, which only an
-- ordinary call gathers for it, so it has no typed entry. `make` builds a record for
-- `total`, which only calls within the module can take in their own storage, and
-- `scaled` cleans an owned value up by a typed call.
local TYPED_ALPHA = [[
export record Counter
    value: integer
end
function Counter:double(value: integer): integer return value * 2 end
function Counter:first(values: {integer}): integer return values[1] end
function Counter:count(value: integer, ...: integer): integer return value + select("#", ...) end
export record Pair
    left: integer
    right: integer
end
export function make(left: integer, right: integer): Pair
    return Pair(left = left, right = right)
end
export function total(n: integer): integer
    local sum: integer = 0
    for i = 1, n do
        local pair = make(i, 1)
        sum = sum + pair.left + pair.right
    end
    return sum
end
local record File
    id: integer
    constructor(self, id: integer): affine(File, File.destroy)
        self.id = id
    end
    function destroy(takes self): nil
    end
end
export function scaled(n: integer): integer
    local file = File(n)
    return file.id * 3
end
]]

local TYPED_BETA = [[
local alpha = require("pieces.alpha")
export function through(n: integer): integer
    local counter = alpha.Counter(value = n)
    return counter:double(n) + counter:first({n}) + counter:count(n, 1, 2) + alpha.total(n) + alpha.scaled(n)
end
export function made(n: integer): integer
    local pair = alpha.make(n, 2)
    return pair.left + pair.right
end
]]

local TYPED_MAIN = [[
local beta = require("pieces.beta")
export const result = beta.through(3) + beta.made(4)
]]

local function typedSources(alpha)
    return {
        {name = "pieces.alpha", text = alpha or TYPED_ALPHA},
        {name = "pieces.beta", text = TYPED_BETA},
        {name = "pieces.main", text = TYPED_MAIN}
    }
end

-- The piece of module `name` in `built`, whose record provider goes before what uses
-- it, and its place.
local function pieceOf(built, name)
    for index, piece in ipairs(built) do
        if piece.module.name == name then
            return piece, index
        end
    end
    error("no piece of " .. name)
end

-- `built` with the piece of alpha from `other`.
local function withAlphaOf(built, other)
    local copy = copyPieces(built)
    local _, place = pieceOf(built, "pieces.alpha")
    copy[place] = pieceOf(other, "pieces.alpha")

    return copy
end

-- The entry `piece` calls function `key` of another module by.
local function entryCalled(piece, key)
    for _, symbol in ipairs(piece.symbols) do
        if symbol.key == key then
            return symbol.entry
        end
    end
end

-- The last of `modules` finished as a piece that starts from `last`'s code, with what
-- the run lowered, by name in order.
local function finishedFrom(modules, last)
    local plain = require("nupp.compiler.project.plaincodec")
    local digest = require("nupp.compiler.project.fingerprint").contentDigest(true)
    local state = corepiece.program(checkedProgram(modules))
    -- A program carries support modules of its own beside `modules`.
    local place
    for index, module in ipairs(state.catalog.modules) do
        corepiece.start(state, index)
        if module.name == modules[#modules].name then
            place = index
        end
    end
    local reuse = {
        encode = function(value)
            return plain.encode(value, true, {
                strict = false,
                checksum = function()
                    return 0
                end
            })
        end,
        digest = digest,
        piece = last and last.piece,
        before = last and last.inputs
    }
    local piece = corepiece.finish(state, assert(place), nil, reuse)
    assert(reuse.inputs, "the module's inputs can be encoded")
    local lowered = {}
    for name in pairs(reuse.run.lowered) do
        lowered[#lowered + 1] = name
    end
    table.sort(lowered)

    return {piece = piece, inputs = reuse.inputs}, table.concat(lowered, " "), reuse.run.counts
end

function M.anEditLowersOnlyTheFunctionItChanged()
    local function check(before, after, expected)
        local first = finishedFrom({{name = "pieces.alpha", text = before}})
        local again, lowered, counts = finishedFrom({{name = "pieces.alpha", text = after}}, deepCopy(first))
        test.eq(lowered, expected, "functions lowered")
        local fresh = finishedFrom({{name = "pieces.alpha", text = after}})
        local found = difference(again.piece, fresh.piece, "piece")
        assert(found == nil, found)

        return counts
    end

    check(ALPHA, ALPHA, "")
    local counts = check(ALPHA, (ALPHA:gsub("value %* 3", "value * 4")), "/triple")
    for _, count in ipairs(counts) do
        if count.kind == "lowering" then
            test.eq(count.reran, 1, "lowering queries that ran")
        end
    end
    -- What the module's functions share has moved, so all of them are lowered.
    local before = finishedFrom({{name = "pieces.alpha", text = ALPHA}})
    local added = ALPHA .. "export function half(value: number): number return value / 2 end\n"
    local grown, lowered = finishedFrom({{name = "pieces.alpha", text = added}}, before)
    test.eq(select(2, lowered:gsub("/", "/")), #grown.piece.functions, "every function is lowered")
end

function M.typedPiecesLinkToTheWholeProgram()
    withTyped(function()
        local piececontracts = require("nupp.compiler.vm.piececontracts")
        local built = corepiece.compile(checkedProgram(typedSources()))
        for _, piece in ipairs(built) do
            test.eq(piececontracts.check(piece), nil, piece.module.name)
        end
        same(
            corelink.link(built, "pieces.main"),
            derived(program.compile(checkedProgram(typedSources()), route.profile()))
        )
    end)
end

function M.typedPiecesCallEachOtherByDeclaredEntries()
    withTyped(function()
        local built = corepiece.compile(checkedProgram(typedSources()))
        local alpha, beta = pieceOf(built, "pieces.alpha"), pieceOf(built, "pieces.beta")
        test.eq(entryCalled(beta, "Counter:double"), "vi>i")
        test.eq(entryCalled(beta, "Counter:first"), "")
        test.eq(entryCalled(beta, "Counter:count"), "")
        local calls = {}
        for _, fn in ipairs(beta.functions) do
            for _, call in ipairs(fn.calls) do
                if call.target >= #beta.owners then
                    local name = fn.instructions[call.pc + 1][1]
                    calls[name] = (calls[name] or 0) + 1
                end
            end
        end
        test.eq(calls.CALLT, 1, "beta's calls of alpha's typed entries")
        test.eq(calls.CALLIMPORT, 2, "beta's calls of alpha's functions with no entry it knows")
        -- What a module publishes beside its initializer's kind is only the entries its
        -- declarations don't give.
        local published = corepiece.initializerResult(alpha)
        assert(not published:find("double", 1, true) and not published:find("count", 1, true), published)
        assert(corepiece.initializerKind(published) == corepiece.initializerKind(corepiece.initializerResult(beta)))
    end)
end

function M.linkingHoldsTypedCallsToTheirCalleesEntries()
    withTyped(function()
        local built = corepiece.compile(checkedProgram(typedSources()))
        -- The same declaration, whose body now answers a value it read, which is only
        -- known to be a number when a caller uses it.
        local changed = corepiece.compile(
            checkedProgram(
                typedSources((TYPED_ALPHA:gsub("return value %* 2", "local held = {value} return held[value]")))
            )
        )
        local kept = corepiece.compile(checkedProgram(typedSources((TYPED_ALPHA:gsub("value %* 2", "value * 3")))))
        same(corelink.link(withAlphaOf(built, kept), "pieces.main"), corelink.link(kept, "pieces.main"))
        refuses(
            function()
                corelink.link(withAlphaOf(built, changed), "pieces.main")
            end,
            "has typed entry 'vi>v', not the 'vi>i'"
        )
    end)
end

-- A generic each other module calls: `total` directly and through `again`, which
-- exports it once more, and `Box.sum`, a method of a generic record.
local GENERIC_SUMS = [[
export function total<T is number>(items: {T}, start: T): T
    local sum = start
    for _, item in ipairs(items) do
        sum = sum + item
    end
    return sum
end
export record Box<T is number>
    items: {T}
    function sum(self, start: T): T
        local held = start
        for _, item in ipairs(self.items) do
            held = held + item
        end
        return held
    end
end
]]

local function genericSources(sums)
    return {
        {name = "pieces.sums", text = sums or GENERIC_SUMS},
        {name = "pieces.again", text = "local sums = require(\"pieces.sums\")\nexport const total = sums.total\n"},
        {
            name = "pieces.left",
            text = "local sums = require(\"pieces.sums\")\n"
            .. "export function run(): integer\n    local box = sums.Box(items = {4, 5})\n"
            .. "    return sums.total({1, 2}, 0) + box:sum(1)\nend\n"
        },
        {
            name = "pieces.main",
            text = "local again = require(\"pieces.again\")\nlocal left = require(\"pieces.left\")\n"
            .. "export const result = left.run() + again.total({3}, 1)\n"
            .. "export const half = again.total({0.5}, 1.5)\n"
        }
    }
end

-- Two modules that ask for the same version of a generic get one, whichever way they
-- name it, and the linked program is the one compiled whole.
function M.piecesShareTheVersionsOfAGeneric()
    withTyped(function()
        local piececontracts = require("nupp.compiler.vm.piececontracts")
        local built = corepiece.compile(checkedProgram(genericSources()))
        for _, piece in ipairs(built) do
            test.eq(piececontracts.check(piece), nil, piece.module.name)
        end
        local linked = corelink.link(built, "pieces.main")
        same(
            linked,
            executable.fromChecked(
                program.compile(checkedProgram(genericSources()), route.profile()),
                8,
                nil,
                nil,
                true
            )
        )
        local made = {}
        for _, fn in ipairs(linked.functions) do
            if fn.version ~= nil then
                made[fn.version] = (made[fn.version] or 0) + 1
            end
        end
        test.eq(made["pieces.sums:total[T=int64]"], 1)
        test.eq(made["pieces.sums:total[T=float64]"], 1)
    end)
end

function M.aBuildStartsFromTheLastOnesCode()
    local kept

    local function build(text, instructionDetails)
        local catalog = checkedProgram({{name = "pieces.alpha", text = text}})
        local lowered
        local built = corepiece.compile(
            catalog,
            nil,
            nil,
            instructionDetails,
            function(name)
                if name ~= "pieces.alpha" then
                    return nil
                end

                return {
                    encode = function(value)
                        return require("nupp.compiler.project.plaincodec").encode(value, true, {
                            strict = false,
                            checksum = function()
                                return 0
                            end
                        })
                    end,
                    digest = require("nupp.compiler.project.fingerprint").contentDigest(true),
                    piece = kept and kept.piece,
                    before = kept and kept.inputs
                }
            end,
            function(_, piece, from)
                kept, lowered = {piece = deepCopy(piece), inputs = from.inputs}, from.run.lowered
            end
        )

        return built[#built], lowered
    end

    build(ALPHA)
    local piece, lowered = build((ALPHA:gsub("value %* 2", "value * 5")))
    test.deepeq(lowered, {["/double"] = true})
    local found = difference(piece, alone((ALPHA:gsub("value %* 2", "value * 5"))), "piece")
    assert(found == nil, found)

    -- The compiler's own build keeps code without its instruction details. A build that
    -- needs them lowers it again, and one that doesn't takes either.
    build(ALPHA, false)
    piece, lowered = build(ALPHA)
    test.eq(lowered["/double"], true)
    found = difference(piece, alone(ALPHA), "piece")
    assert(found == nil, found)
    piece, lowered = build(ALPHA, false)
    test.deepeq(lowered, {})
    test.eq(piece.functions[1].instructions, nil)
end

function M.anEditInstantiatesOnlyTheGenericsItReaches()
    withTyped(function()
        local modules = genericSources()
        local sums = {modules[1]}
        local first = finishedFrom(sums)
        assert(#first.piece.versions > 0, "the module makes versions of its generic")
        local again, lowered = finishedFrom(sums, deepCopy(first))
        test.eq(lowered, "", "nothing is lowered again")
        local found = difference(again.piece, first.piece, "piece")
        assert(found == nil, found)
        for name in pairs(first.inputs.own) do
            if name:sub(1, 1) == "=" then
                local last = deepCopy(first)
                last.inputs.own[name] = "another graph"
                local _, one = finishedFrom(sums, last)
                test.eq(one, name, "the version whose generic changed")
            end
        end
    end)
end

-- A piece names the version it was compiled against. When the generic's module changes
-- so that it offers another, the link refuses the old piece.
function M.linkingRefusesAVersionItsModuleNoLongerOffers()
    withTyped(function()
        local built = corepiece.compile(checkedProgram(genericSources()))
        -- Making a closure leaves the generic with no versions.
        local changed = corepiece.compile(
            checkedProgram(
                genericSources(
                    (
                        GENERIC_SUMS:gsub(
                            "local sum = start",
                            "local function first(): T\n        return start\n    end\n    local sum = first()",
                            1
                        )
                    )
                )
            )
        )
        local mixed = copyPieces(built)
        local _, place = pieceOf(built, "pieces.sums")
        mixed[place] = pieceOf(changed, "pieces.sums")
        refuses(
            function()
                corelink.link(mixed, "pieces.main")
            end,
            "offered another version of"
        )
    end)
end

-- A module that reads one later in the program reads its initializer result
-- as the whole program does: a function branching on a required number,
-- which the evaluator lowers through the profile's truth, builds either way.
function M.piecesReadLaterInitializersAsTheWholeProgramDoes()
    local sources = {
        {name = "pieces.flag", text = "return 1"},
        {
            name = "pieces.reader",
            text = "local function truth(): boolean\n    local value = require(\"pieces.flag\")\n    if value then\n        return true\n    end\n    return false\nend\nreturn truth"
        },
        {name = "pieces.main", text = "local truth = require(\"pieces.reader\")\nreturn truth()"}
    }
    local order = {2, 1, 3}
    same(
        corelink.link(corepiece.compile(checkedProgram(sources, order)), "pieces.main"),
        derived(program.compile(checkedProgram(sources, order), route.profile()))
    )
end

-- Pieces kept as the shared store keeps them, the host's durable data
-- encoding, link as they were built: unchanged ones relinked beside a module
-- that gained an early function give that program's whole build.
function M.keptPiecesLinkAsTheyWereBuilt()
    local persisted, persist = pcall(require, "nupp.vm.persist")
    local saveData, loadData
    if persisted then
        saveData, loadData = persist.saveData, persist.loadData
    else
        local plain = require("nupp.compiler.project.plaincodec")
        saveData, loadData = plain.encode, plain.decode
    end

    local function kept(piece)
        return loadData(saveData(piece))
    end

    local before = pieces()
    for index, piece in ipairs(before) do
        before[index] = kept(piece)
    end
    same(corelink.link(before, "pieces.main"), whole())
    local edited = "export function zero(): integer return 0 end\n" .. ALPHA
    local after = pieces(edited)
    same(corelink.link(copyPieces(before, after[1]), "pieces.main"), whole(edited))
end

function M.onlyExportersInRequireCyclesNeedForwarders()
    local forwardedexports = require("nupp.compiler.vm.forwardedexports")
    local cyclic = forwardedexports.cyclic({
        {stub = true, name = "pieces.inbound", loads = {"pieces.left"}, exported = 1},
        {stub = true, name = "pieces.left", loads = {"pieces.right", "pieces.leaf"}, exported = 1},
        {stub = true, name = "pieces.right", loads = {"pieces.left"}, exported = 0},
        {stub = true, name = "pieces.leaf", loads = {"pieces.absent"}, exported = 1},
        {stub = true, name = "pieces.self", loads = {"pieces.self"}, exported = 1},
    })
    test.eq(cyclic["pieces.left"], true)
    test.eq(cyclic["pieces.self"], true)
    test.eq(cyclic["pieces.inbound"], nil)
    test.eq(cyclic["pieces.right"], nil)
    test.eq(cyclic["pieces.leaf"], nil)
end

-- A catalog holding a module as a stub (nupp.compiler.vm.stubmodules)
-- describes the others as the whole program does: their pieces, beside the
-- stub's kept one, link to the whole program's executable. A checked module
-- that reaches into a stub's tree is refused.
function M.stubbedModulesKeepTheirPieces()
    local stubmodules = require("nupp.compiler.vm.stubmodules")
    local forwardedexports = require("nupp.compiler.vm.forwardedexports")

    local function stubbed(catalog, index)
        local input = catalog.modules[index]
        local loads, exported = forwardedexports.summary(input)
        return stubmodules.forModule({name = input.name, path = input.path, loads = loads, exported = exported,})
    end

    local function inputs(catalog, stubs)
        local result = {}
        for index, module in ipairs(catalog.modules) do
            result[index] = stubs[index] and stubbed(catalog, index)
                or {name = module.name, path = module.path, parsed = module.parsed, diagnostics = {}}
        end

        return result
    end

    local full = checkedProgram(sources())
    local kept = corepiece.compile(full)
    local catalog = program.describe(inputs(full, {[#kept] = true}), "pieces.main")
    test.eq(catalog.stubs["pieces.main"], true)
    local state = corepiece.program(catalog)
    corepiece.start(state, 1)
    corepiece.start(state, 2)
    for index = 3, #kept do
        corepiece.adopt(state, index, kept[index])
    end
    local built = copyPieces(kept, corepiece.finish(state, 1))
    built[2] = corepiece.finish(state, 2)
    same(corelink.link(built, "pieces.main"), whole())
    local factory = #kept - 1
    local requested
    local keptcatalog = require("nupp.core.keptcatalog")
    local resolved = assert(
        keptcatalog.describeRetained(
            function()
                return inputs(full, {[factory] = requested == nil})
            end,
            "pieces.main",
            function(name)
                test.eq(name, kept[factory].module.name)
                requested = name

                return true
            end
        )
    )
    test.eq(requested, "nupp.runtime.provider.corerecord")
    local results = {}
    for _, piece in ipairs(kept) do
        results[piece.module.name] = corepiece.initializerResult(piece)
    end
    local partial = corepiece.compile(resolved, results, {["pieces.alpha"] = true})
    test.eq(partial[factory], nil)
    same(corelink.link(copyPieces(kept, assert(partial[1])), "pieces.main"), whole())
    refuses(
        function()
            local refused = program.describe(inputs(full, {[1] = true}), "pieces.main")
            corepiece.compile(refused)
        end,
        ""
    )
end

function M.stubbedComputedImportsKeepTheEntrysRegistry()
    local stubmodules = require("nupp.compiler.vm.stubmodules")
    local forwardedexports = require("nupp.compiler.vm.forwardedexports")
    local entry = "pieces.main"
    local provider = "pieces.loader"
    local full = checkedProgram({
        {name = provider, text = [[
export function load(name: string): any
    return require(name)
end
]]},
        {name = entry, text = "export const result = 42\n"},
    })
    local profile = route.profile()
    local built = corepiece.compile(full)
    local module = full.modules[1]
    local main = full.modules[2]
    local loads, exported = forwardedexports.summary(module)
    test.eq(full.dynamicModules[provider], true)
    local catalog = program.describe(
        {
            stubmodules.forModule({
                name = module.name,
                path = module.path,
                loads = loads,
                exported = exported,
                dynamicRequires = full.dynamicModules[provider],
            }),
            {name = main.name, path = main.path, parsed = main.parsed, diagnostics = {}},
        },
        entry
    )
    local partial = corepiece.compile(catalog, {[provider] = corepiece.initializerResult(built[1])})
    same(corelink.link({built[1], partial[2]}, entry), corelink.link(built, entry))
end

function M.retainedInterfacesWaitForTheRebuildsTheyRead()
    local keptcatalog = require("nupp.core.keptcatalog")

    local function entry(name, reads, deps)
        return {path = name .. ".nupp", source = name, interfaceKey = name, reads = reads, deps = deps or {}}
    end

    local kept = {
        byName = {
            left = entry("left", {
                "right"
            }),
            right = entry("right", {"left"}, {
                {name = "moduleCallableFact", key = "edited\0f\0result"}
            }),
            edited = entry("edited", {}),
            reused = entry("reused", {
                "outside"
            }),
        },
        record = {outside = {outside = entry("outside", {})}},
    }
    local available = keptcatalog.interfaceReader(kept, {edited = true})
    test.eq(available("left", {}), nil)
    test.eq(available("right", {}), nil)
    test.eq(available("left", {edited = true}).key, "left")
    test.eq(available("right", {edited = true}).key, "right")
    test.eq(available("edited", {edited = true}), nil)
    test.eq(available("reused", {}).key, "reused")
    test.eq(available("outside", {}).key, "outside")
end

function M.retainedConsumerKeepsItsReflectionRequest()
    local forwardedexports = require("nupp.compiler.vm.forwardedexports")
    local stubmodules = require("nupp.compiler.vm.stubmodules")
    local sourcesWithWitness = sources()
    sourcesWithWitness[
        3
    ].text = [[
local alpha = require("pieces.alpha")
local function witness(subject: Type<alpha.Counter>): integer
    return 1
end
export const result = witness(alpha.Counter)
]]
    local full = checkedProgram(sourcesWithWitness)
    local witnessRequests = full.moduleWitnesses["pieces.main"]
    assert(#witnessRequests > 0, "the consumer requests the producer's descriptor")
    local inputs = {}
    for index, module in ipairs(full.modules) do
        if module.name == "pieces.main" then
            local loads, exported = forwardedexports.summary(module)
            inputs[index] = stubmodules.forModule({
                name = module.name,
                path = module.path,
                loads = loads,
                exported = exported,
                witnesses = witnessRequests,
            })
        else
            inputs[index] = {name = module.name, path = module.path, parsed = module.parsed, diagnostics = {}}
        end
    end
    local profile = route.profile()
    local original = corepiece.compile(full)
    local kinds = {}
    for _, piece in ipairs(original) do
        kinds[piece.module.name] = corepiece.initializerResult(piece)
    end
    local retained = program.describe(inputs, "pieces.main")
    local rebuilt = corepiece.compile(retained, kinds, {["pieces.alpha"] = true})
    local after = copyPieces(original, assert(rebuilt[1]))
    same(corelink.link(after, "pieces.main"), corelink.link(original, "pieces.main"))
end

function M.retainedInterfaceComparisonKeepsDeclarationPositions()
    local interfacetext = require("nupp.compiler.project.interfacetext")
    local path = "example.nupp"
    local before = {fingerprint = "worker1", token = {text = "f", line = 9, col = 2, offset = 42}}
    local after = {fingerprint = "worker2", token = {text = "f", line = 10, col = 2, offset = 43}}
    test.eq(interfacetext.text(before, path), interfacetext.text(after, path))
    assert(interfacetext.text(before, path, true) ~= interfacetext.text(after, path, true))
    after.token = before.token
    test.eq(interfacetext.text(before, path, true), interfacetext.text(after, path, true))
end

function M.manualCatalogsDoNotRecordUnverifiableProjects()
    local keptcatalog = require("nupp.core.keptcatalog")
    local piecestore = require("nupp.core.piecestore")
    local remember = piecestore.remember
    piecestore.remember = function()
        error("a manually checked catalog has no verified project to record")
    end
    local okay, problem = pcall(function()
        for _, inputs in ipairs({{{name = "pieces.main", text = "export const result = 42\n"}}, sources()}) do
            local catalog = checkedProgram(inputs)
            assert(catalog.checkedProject == nil)
            local pieces = corepiece.compile(catalog)
            local keys = {}
            for index in ipairs(pieces) do
                keys[index] = tostring(index)
            end
            keptcatalog.remember(".", "manual", 8, catalog, {}, keys, pieces)
            same(corelink.link(pieces, inputs[#inputs].name), derived(program.compile(catalog, route.profile())))
        end
    end)
    piecestore.remember = remember
    assert(okay, problem)
end

-- Kept catalogs must preserve the cold result after a body edit, while
-- changed semantic inputs and missing records force a fresh check.
function M.keptCatalogChecksEditsAndRefusesChangedInputs()
    local keptcatalog = require("nupp.core.keptcatalog")
    local piecestore = require("nupp.core.piecestore")
    local recall, remember = piecestore.recall, piecestore.remember
    local record
    piecestore.recall = function()
        return record
    end
    piecestore.remember = function(_, _, value)
        record = value
    end
    local okay, problem = pcall(function()
        local original = checkedProgram(sources())
        local pieces = corepiece.compile(original)
        local digest = require("nupp.compiler.project.fingerprint").contentDigest(true)
        local texts, paths, reads, requests = {}, {}, {}, {}
        local sourceTexts = {}
        local bundledName = "pieces.bundled"
        local absentName = "pieces.localAlias"
        local alphaFactKey = "pieces.alpha\0compute\0result"
        local alphaFact = "number"
        local types = require("nupp.compiler.types")
        local bundledType = types.number
        for _, source in ipairs(sources()) do
            sourceTexts[source.name] = source.text
        end
        for _, module in ipairs(original.modules) do
            local text = sourceTexts[module.name]
            if text == nil then
                local file = assert(io.open(module.path, "rb"))
                text = file:read("*a")
                file:close()
            end
            paths[module.name], texts[module.path] = module.path, text
            reads[module.path] = (module.name == "pieces.beta" or module.name == "pieces.main")
                and {"pieces.alpha", bundledName}
                or {}
            requests[module.name] = {request = module.name, reached = {}}
        end
        local project = {
            env = {bundled = {[bundledName] = {}}},
            projectIndex = function()
                return {modules = {}}
            end,
            moduleSemantic = function(name)
                assert(name == bundledName)
                return {interface = {type = bundledType}}
            end,
            fileText = function(path)
                return texts[path]
            end,
            modulePath = function(name)
                return paths[name]
            end,
            moduleReads = function(path)
                return reads[path] or {}
            end,
            projectDependencies = function(path)
                if path == paths["pieces.beta"] then
                    return {
                        {name = "moduleCallableFact", key = alphaFactKey, fingerprint = "number"},
                        {name = "moduleCallableFact", key = absentName .. "\0compute\0result", fingerprint = "absent"}
                    }
                end

                return {}
            end,
            projectDependencyFingerprint = function(_, key)
                return key == alphaFactKey and alphaFact or "absent"
            end,
            externalInputs = function()
                return {}
            end,
        }
        local interface = "unchanged"
        local checkinputs = require("nupp.compiler.project.checkinputs")
        local _, bundled = checkinputs.readers(project)
        local store = {
            interface = function(name)
                return name == bundledName and bundled(name) or interface
            end,
            observed = function(index)
                local path = original.modules[index].path
                return {
                    source = digest(texts[path]),
                    reads = project.moduleReads(path),
                    deps = project.projectDependencies(path),
                    externals = project.externalInputs(path),
                    inputs = "",
                }
            end,
            interfaceKey = function()
                return nil
            end
        }
        original.checkedProject, original.requests = project, requests
        original.openingRequests = {"pieces.main"}
        local keys = {}
        for index, module in ipairs(original.modules) do
            keys[index] = module.name
        end
        local prepared = keptcatalog.prepareRecord(original, store, keys, pieces)
        test.eq(record, nil, "preparing a catalog does not publish it")
        keptcatalog.publishRecord(".", "fixture", 8, prepared)
        assert(record and #record.modules == #original.modules, "kept record contains every module")
        test.eq(record.outside[bundledName].path, nil)
        test.eq(record.outside[bundledName].interface, bundled(bundledName))
        test.eq(record.outside[absentName].path, nil, "callable lookup resolved to no module")
        test.eq(record.outside[absentName].interface, nil)
        for index, entry in ipairs(record.modules) do
            test.eq(entry.initializerResult, corepiece.initializerResult(pieces[index]))
            local names = {}
            for name in pairs(pieces[index].observed) do
                names[#names + 1] = name
            end
            table.sort(names)
            local found = difference(entry.initializers, names, "initializer prerequisites")
            assert(found == nil, found)
        end
        local changed = ALPHA:gsub("value %* 2", "value + value")
        texts[paths["pieces.alpha"]] = changed
        local cold = checkedProgram(sources(changed))
        local expected = derived(program.compile(cold, route.profile()))
        local checked = {}

        local function step(name)
            checked[#checked + 1] = name
            for _, module in ipairs(checkedProgram(sources(changed)).modules) do
                if module.name == name then
                    return {name = module.name, path = module.path, parsed = module.parsed, diagnostics = {}}, {}
                end
            end
            error(name)
        end

        local function reuse()
            local kept = keptcatalog.plan(".", "fixture", 8, project, {"pieces.main"})
            return kept and keptcatalog.reuse(kept, project, step) or nil
        end

        local reused = assert(reuse(), "reuse a body edit")
        reused.checkedProject = project
        test.eq(#checked, 2, "check only the edited module and its canonical factory")
        test.eq(checked[1], "pieces.alpha")
        test.eq(checked[2], "nupp.runtime.provider.corerecord")
        test.eq(keptcatalog.keyOf(reused, 1), nil)
        test.eq(keptcatalog.keyOf(reused, 2), "pieces.beta")
        local factory = #original.modules - 1
        test.eq(keptcatalog.keyOf(reused, factory), "nupp.runtime.provider.corerecord")
        test.eq(keptcatalog.unchanged(reused, store), true)
        local state = corepiece.program(reused)
        corepiece.start(state, 1)
        for index = 2, #pieces do
            corepiece.adopt(state, index, pieces[index])
        end
        pieces[1] = corepiece.finish(state, 1)
        same(corelink.link(pieces, "pieces.main"), expected)
        interface = "changed"
        test.eq(keptcatalog.unchanged(reused, store), false)
        interface = "unchanged"
        alphaFact = "boolean"
        test.eq(keptcatalog.unchanged(assert(reuse()), store), false, "a changed callable fact invalidates its readers")
        alphaFact = "number"
        bundledType = types.boolean
        test.eq(reuse(), nil, "a different bundled type invalidates its readers")
        bundledType = types.number
        paths[absentName] = "=pieces.localAlias.nupp"
        test.eq(reuse(), nil, "a new source can change a previously absent callable answer")
        paths[absentName] = nil
        project.env.bundled[absentName] = {}
        test.eq(reuse(), nil, "a new bundled module can change a previously absent callable answer")
        project.env.bundled[absentName] = nil
        record.modules[1].deps = {{name = "modulePath", key = "other", fingerprint = "old"}}
        project.projectDependencyFingerprint = function()
            return "new"
        end
        local resolved = assert(reuse(), "recheck changed project answers")
        test.eq(resolved.kept.dirty["pieces.alpha"], true)
        record.modules[1].deps = {}
        record.modules[1].reached = {"new.require"}
        test.eq(reuse(), nil)
        record.format = "obsolete"
        test.eq(reuse(), nil)
        record = nil
        test.eq(reuse(), nil)
    end)
    piecestore.recall, piecestore.remember = recall, remember
    assert(okay, problem)
end

-- A checkout reached through a symbolic link, as macOS's `/tmp` is, has its
-- project modules spelled from the working directory through no link and its
-- libraries joined to the root as given. Both name one source, carried once.
function M.aModuleReachedThroughALinkedRootIsCarriedOnce()
    local fs = require("nupp.compiler.fs")
    local files = require("io.internal.files")
    local guestbuild = require("nupp.core.guestbuild")
    local scratch = require("tests.helpers.scratchdir")
    local dir = scratch.make()
    local okay, problem = pcall(function()
        assert(fs.mkdir(dir .. "/real/src/lib"))
        assert(fs.writeFile(dir .. "/real/src/lib/shared.nupp", ""))
        assert(files.symlink(dir .. "/real", dir .. "/linked"))
        local root = dir .. "/linked"
        local real = fs.canonical(dir .. "/real")
        test.ne(real, root, "the link is another spelling of the checkout")
        local entry = root .. "/entry.nupp"
        local steps = {}
        local modules = guestbuild.discoverModules(root, {entry}, entry, function(name)
            steps[#steps + 1] = name
            local module = {name = name == entry and "entry" or "lib.shared", stub = true, loads = {}, exported = 0}
            if name == entry then
                return module, {"src/lib/shared", real .. "/src/lib/shared.nupp"}
            end

            return module, {}
        end)
        test.eq(#steps, 2, "the shared module is checked once: " .. table.concat(steps, ", "))
        test.eq(#modules, 2)
        test.eq(modules[1].name, "lib.shared")
        test.eq(modules[2].name, "entry")
    end)
    -- The link first, so the removal does not follow it.
    os.remove(dir .. "/linked")
    scratch.remove(dir)
    assert(okay, problem)
end

return M
