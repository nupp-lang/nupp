local testAssert = require("assert")
-- Restore policies: `nupp.snapshot.policy<T, D>(...)` is resolved by the type it
-- covers, one per type, in the package that declares the type, and a descriptor
-- that reaches another covered type puts that type's policy first.
local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local envMod = require("nupp.compiler.project.env")
local tempproject = require("helpers.tempproject")
local scratchdir = require("helpers.scratchdir")

local WORLD = [[
module game.world

export record Handle
    id: integer
end

export record Atlas
    handle: Handle
    name: string
end
]]

local RESTORE = [[
module game.restore

local snapshot = require("nupp.snapshot")
local world = require("game.world")

local record HandleState
    id: integer
end

local record AtlasState
    handle: world.Handle
    name: string
end

export const atlas = snapshot.policy<world.Atlas, AtlasState>({
    capture = function(value: world.Atlas): AtlasState
        return AtlasState(handle = value.handle, name = value.name)
    end,
    prepare = function(state: AtlasState, _: snapshot.RestoreContext): world.Atlas
        return world.Atlas(handle = state.handle, name = state.name)
    end,
})

export const handle = snapshot.policy<world.Handle, HandleState>({
    capture = function(value: world.Handle): HandleState
        return HandleState(id = value.id)
    end,
    prepare = function(state: HandleState, _: snapshot.RestoreContext): world.Handle
        return world.Handle(id = state.id)
    end,
})
]]

local function project(files, callback)
    local dir = tempproject.create(files)
    local ok, failure = pcall(callback, dir)
    scratchdir.remove(dir)
    if not ok then
        error(failure, 0)
    end
end

--- Checks one file of a project, returning its parse and the diagnostics carrying
--- the given code.
local function checked(dir, path, code)
    local env = envMod.new(dir, {config = {include = {"."}}, cache = false})
    local handle = assert(io.open(dir .. "/" .. path, "rb"))
    local source = handle:read("*a")
    handle:close()
    local parsed = parser.parse(source, dir .. "/" .. path)
    testAssert.eq(#parsed.errors, 0, "syntax errors in " .. path)
    local diags = check.check(parsed, dir .. "/" .. path, env)
    local found, errors = {}, {}
    for _, diag in ipairs(diags) do
        if diag.code == code then
            found[#found + 1] = diag
        elseif diag.severity == "error" then
            errors[#errors + 1] = diag.code .. " " .. diag.message
        end
    end
    testAssert.eq(#errors, 0, "unexpected errors: " .. table.concat(errors, "; "))

    return parsed, found
end

local function labels(policies)
    local out = {}
    for index, policy in ipairs(policies or {}) do
        out[index] = policy.label
    end

    return table.concat(out, ",")
end

local M = {}

function M.resolvesAUserTypesPolicyAndPreparesWhatItsDescriptorReachesFirst()
    project({["game/world.nupp"] = WORLD, ["game/restore.nupp"] = RESTORE}, function(dir)
        local parsed, found = checked(dir, "game/restore.nupp", "NUPP2833")
        testAssert.eq(#found, 0, "one policy per type")
        testAssert.eq(labels(parsed.restorePolicies), "Handle,Atlas", "the handle's policy is prepared first")
        testAssert.eq(parsed.restorePolicies[1].moduleName, "game.restore", "the policy's module")
        testAssert.eq(parsed.restorePolicies[1].name, "handle", "the policy's constant")
    end)
end

-- What a file's functions do is worked out again when a function elsewhere changes
-- what it does, and its policies are resolved again with it.
function M.resolvingPoliciesAgainAnswersTheSame()
    project({["game/world.nupp"] = WORLD, ["game/restore.nupp"] = RESTORE}, function(dir)
        local env = envMod.new(dir, {config = {include = {"."}}, cache = false})
        local path = dir .. "/game/restore.nupp"
        local parsed = parser.parse(RESTORE, path)
        local finish
        require("nupp.compiler.check").check(parsed, path, env, {
            moduleName = "game.restore",
            walked = function(rest)
                finish = rest
            end,
        })
        for _ = 1, 2 do
            local diags = finish()
            for _, diag in ipairs(diags) do
                testAssert.ne(diag.severity, "error", diag.code .. " " .. diag.message)
            end
            testAssert.eq(labels(parsed.restorePolicies), "Handle,Atlas", "each policy once, in order")
        end
    end)
end

-- A program run from a checkout can compile a module by itself, under a path the
-- project's index does not hold, beside modules that import it through the index.
function M.aRecordHasOneKeyInItsModuleAndInThoseThatImportIt()
    project({["game/world.nupp"] = WORLD, ["game/restore.nupp"] = RESTORE}, function(dir)
        local checker = require("nupp.compiler.check")
        local T = require("nupp.compiler.types")
        local alone = parser.parse(WORLD, "elsewhere/world.nupp")
        checker.check(
            alone,
            "elsewhere/world.nupp",
            envMod.new(dir, {
                config = {include = {"."}},
                cache = false
            }),
            {
                moduleName = "game.world"
            }
        )
        local expected = {}

        local function records(node)
            if type(node) ~= "table" or node.text ~= nil then
                return
            end
            if node.kind == "recordDecl" then
                expected[node.name.text] = T.snapshotKey(node.resolvedType)
            end
            for _, child in ipairs(node) do
                records(child)
            end
        end

        records(alone.root)
        assert(expected.Handle and expected.Atlas and expected.Handle ~= expected.Atlas, "each record has a key")

        local parsed = checked(dir, "game/restore.nupp", "NUPP2833")
        local bound = {}

        local function policies(node)
            if type(node) ~= "table" or node.text ~= nil then
                return
            end
            if node.snapshotBound and not node.snapshotPolicyCall then
                local exprs = node.args.exprs
                bound[load("return " .. exprs[4].token.text)()] = load("return " .. exprs[2].token.text)()
            end
            for _, child in ipairs(node) do
                policies(child)
            end
        end

        policies(parsed.root)
        testAssert.eq(bound.Handle, expected.Handle, "the policy's key for Handle")
        testAssert.eq(bound.Atlas, expected.Atlas, "the policy's key for Atlas")
    end)
end

function M.findsThePolicyAnotherModuleOfThePackageDeclares()
    local scene = [[
module game.scene

local snapshot = require("nupp.snapshot")
local world = require("game.world")

export record Scene
    atlas: world.Atlas
end

local record SceneState
    atlas: world.Atlas
end

export const scene = snapshot.policy<Scene, SceneState>({
    capture = function(value: Scene): SceneState
        return SceneState(atlas = value.atlas)
    end,
    prepare = function(state: SceneState, _: snapshot.RestoreContext): Scene
        return Scene(atlas = state.atlas)
    end,
})
]]
    project({["game/world.nupp"] = WORLD, ["game/restore.nupp"] = RESTORE, ["game/scene.nupp"] = scene}, function(dir)
        local parsed = checked(dir, "game/scene.nupp", "NUPP2833")
        testAssert.eq(labels(parsed.restorePolicies), "Handle,Atlas,Scene", "reached policies come first")
        testAssert.eq(parsed.restorePolicies[2].moduleName, "game.restore", "found in its own module")
    end)
end

function M.refusesASecondPolicyForOneType()
    local again = [[
module game.again

local snapshot = require("nupp.snapshot")
local world = require("game.world")

export const handle = snapshot.policy<world.Handle, integer>({
    capture = function(value: world.Handle): integer
        return value.id
    end,
    prepare = function(id: integer, _: snapshot.RestoreContext): world.Handle
        return world.Handle(id = id)
    end,
})
]]
    project({["game/world.nupp"] = WORLD, ["game/restore.nupp"] = RESTORE, ["game/again.nupp"] = again}, function(dir)
        local _, found = checked(dir, "game/again.nupp", "NUPP2833")
        testAssert.eq(#found, 1, "the second policy is refused")
        assert(found[1].message:find('in module "game.restore"', 1, true), found[1].message)
    end)
    local twice = RESTORE:gsub(
        "export const atlas = snapshot.policy<world.Atlas,",
        "export const atlas = snapshot.policy<world.Handle,"
    )
    project({["game/world.nupp"] = WORLD, ["game/restore.nupp"] = twice}, function(dir)
        local env = envMod.new(dir, {config = {include = {"."}}, cache = false})
        local path = dir .. "/game/restore.nupp"
        local diags = check.check(parser.parse(twice, path), path, env)
        local codes = {}
        for _, diag in ipairs(diags) do
            codes[#codes + 1] = diag.code
        end
        assert(table.concat(codes, ","):find("NUPP2833", 1, true), "a second policy in one module is refused")
    end)
end

function M.refusesAPolicyOutsideTheTypesPackage()
    local foreign = [[
module mods.fix

local snapshot = require("nupp.snapshot")
local world = require("game.world")

export const handle = snapshot.policy<world.Handle, integer>({
    capture = function(value: world.Handle): integer
        return value.id
    end,
    prepare = function(id: integer, _: snapshot.RestoreContext): world.Handle
        return world.Handle(id = id)
    end,
})
]]
    project({["game/world.nupp"] = WORLD, ["mods/fix.nupp"] = foreign}, function(dir)
        local parsed, found = checked(dir, "mods/fix.nupp", "NUPP2832")
        testAssert.eq(#found, 1, "another package cannot supply the policy")
        assert(found[1].message:find('package "game"', 1, true), found[1].message)
        testAssert.eq(#parsed.restorePolicies, 0, "nothing is declared")
    end)
end

function M.refusesAPolicyThatIsNotAnExportedConstant()
    local inner = [[
module game.inner

local snapshot = require("nupp.snapshot")

export record Thing
    id: integer
end

local function make()
    return snapshot.policy<Thing, integer>({
        capture = function(value: Thing): integer
            return value.id
        end,
        prepare = function(id: integer, _: snapshot.RestoreContext): Thing
            return Thing(id = id)
        end,
    })
end

export const made = make
]]
    project({["game/inner.nupp"] = inner}, function(dir)
        local _, found = checked(dir, "game/inner.nupp", "NUPP2830")
        testAssert.eq(#found, 1, "a policy is an exported module constant")
    end)
end

function M.refusesDescriptorsThatReachEachOther()
    local cycle = [[
module game.cycle

local snapshot = require("nupp.snapshot")

export record Left
    id: integer
end

export record Right
    id: integer
end

local record LeftState
    right: Right
end

local record RightState
    left: Left
end

export const left = snapshot.policy<Left, LeftState>({
    capture = function(value: Left): LeftState
        return LeftState(right = Right(id = value.id))
    end,
    prepare = function(state: LeftState, _: snapshot.RestoreContext): Left
        return Left(id = state.right.id)
    end,
})

export const right = snapshot.policy<Right, RightState>({
    capture = function(value: Right): RightState
        return RightState(left = Left(id = value.id))
    end,
    prepare = function(state: RightState, _: snapshot.RestoreContext): Right
        return Right(id = state.left.id)
    end,
})
]]
    project({["game/cycle.nupp"] = cycle}, function(dir)
        local _, found = checked(dir, "game/cycle.nupp", "NUPP2834")
        testAssert.eq(#found, 1, "descriptors that reach each other have no order")
    end)
end

function M.resolvesAStandardTypesPolicyInsideTheStandardLibrary()
    local env = envMod.new(".", {config = {include = {"."}}})
    local source = [[
module math.randomrestore

local snapshot = require("nupp.snapshot")

export const random = snapshot.policy<math.Random, integer>({
    capture = function(value: math.Random): integer
        return value:integer(1, 1000)
    end,
    prepare = function(seed: integer, _: snapshot.RestoreContext): math.Random
        return math.Random(seed)
    end,
})
]]
    local parsed = parser.parse(source, "math/randomrestore.nupp")
    local diags = check.check(parsed, "math/randomrestore.nupp", env, {moduleName = "math.randomrestore"})
    local errors = {}
    for _, diag in ipairs(diags) do
        if diag.severity == "error" then
            errors[#errors + 1] = diag.code .. " " .. diag.message
        end
    end
    testAssert.eq(#errors, 0, table.concat(errors, "; "))
    testAssert.eq(labels(parsed.restorePolicies), "Random", "the standard type's policy")
end

local GAME = [[
module game.net

local snapshot = require("nupp.snapshot")

export record Socket
    handle: voidptr
end

export record Player
    name: string
    conn: Socket
end

export record World
    players: {Player}
    tick: integer
end

export function save(world: World): string
    return snapshot.save(world)
end
]]

local function captureDiags(source, extra)
    local files = {["game/net.nupp"] = source}
    for path, text in pairs(extra or {}) do
        files[path] = text
    end
    local found
    project(files, function(dir)
        local _, diags = checked(dir, "game/net.nupp", "NUPP2835")
        found = diags
    end)

    return found
end

function M.refusesACaptureThatReachesATypeNoPolicyCovers()
    local found = captureDiags(GAME)
    testAssert.eq(#found, 1, "the socket is refused once")
    testAssert.eq(
        found[1].message,
        "world.players[*].conn: Socket has no restore policy",
        "names the field path and type"
    )
    assert(found[1].help:find('in package "game"', 1, true), found[1].help)
end

function M.acceptsTheCaptureOnceAPolicyCoversTheType()
    local covered = GAME:gsub(
        "\nexport function save",
        [[

local record SocketState
    open: boolean
end

export const socket = snapshot.policy<Socket, SocketState>({
    capture = function(_: Socket): SocketState
        return SocketState(open = false)
    end,
    prepare = function(_: SocketState, _: snapshot.RestoreContext): Socket
        error("a socket is not restored")
    end,
})

export function save]],
        1
    )
    testAssert.eq(#captureDiags(covered), 0, "a covered type is captured")
end

-- base-passes: it holds the capture check to no false refusals of what needs no policy.
function M.capturesPlainRecordsClosuresCoroutinesAndKnownLayoutsWithNoCode()
    local plain = [[
module game.net

local snapshot = require("nupp.snapshot")

local struct Vec2
    x: float64
    y: float64
end

export record State
    position: Vec2
    names: {[string]: integer}
    step: function(n: integer): integer
    script: thread
    payload: any
end

export function save(state: State): string
    return snapshot.save(state)
end
]]
    testAssert.eq(#captureDiags(plain), 0, "nothing here reaches outside the heap")
end

function M.aStructPointerIsCapturedWhenItsTypeSaysWhatItPointsAt()
    local source = [[
module game.net

local snapshot = require("nupp.snapshot")

cdef struct Opaque
end

cdef struct Node
    value: int64
    next: Node*?
    samples: const float*
    %s
end

export record State
    first: Node
end

export function save(state: State): string
    return snapshot.save(state)
end
]]
    testAssert.eq(#captureDiags(source:format("")), 0, "typed pointers are remapped")
    for _, field in ipairs({"raw: voidptr", "name: cstring", "handle: Opaque*"}) do
        testAssert.eq(#captureDiags(source:format(field)), 1, field .. " reaches outside the heap")
    end
end

function M.reportsAFieldOverrideInASavePolicy()
    local override = [[
module game.net

local snapshot = require("nupp.snapshot")

export record Cache
    value: string
    scratch: string
end

export function save(cache: Cache): string
    return snapshot.save(cache, {policies = {{shape = "Cache", transient = {"scratch"}}}})
end
]]
    project({["game/net.nupp"] = override}, function(dir)
        local _, found = checked(dir, "game/net.nupp", "NUPP2522")
        testAssert.eq(#found, 1, "the transient list is reported")
        testAssert.eq(found[1].lint, "snapshot-field-override", "lint name")
        testAssert.eq(found[1].severity, "warning", "default level")
    end)
end

local function prepareWith(body, helpers)
    return (
        [[
module game.log

local snapshot = require("nupp.snapshot")

export record Log
    path: string
    offset: integer
end

local record LogState
    path: string
    offset: integer
    mode: string
end
%s
export const log = snapshot.policy<Log, LogState>({
    capture = function(value: Log): LogState
        return LogState(path = value.path, offset = value.offset, mode = "r+")
    end,
    prepare = function(state: LogState, _: snapshot.RestoreContext): Log
%s
        return Log(path = state.path, offset = state.offset)
    end,
})
]]
    ):format(helpers or "", body)
end

local function prepareDiags(body, helpers)
    local found
    project({["game/log.nupp"] = prepareWith(body, helpers)}, function(dir)
        local _, diags = checked(dir, "game/log.nupp", "NUPP2836")
        found = diags
    end)

    return found
end

function M.preparationMayReopenReadAndAllocate()
    local found = prepareDiags(
        [[
        local file = assert(io.open(state.path, "r+"))
        file:seek("set", state.offset)
        local text = file:read("a") or ""
        local lines = {}
        for line in text:gmatch("[^\n]+") do
            lines[#lines + 1] = line:upper()
        end
        file:close()
        local again = assert(io.open(state.path))
        again:close()
        assert(#lines >= 0, tostring(math.max(1, #lines)))]]
    )
    testAssert.eq(#found, 0, "a reopen without truncation, reads and allocation are reversible")
end

function M.preparationMayIterateSortAndShowValuesOfAnyType()
    local found = prepareDiags(
        [[
        local held: any = state.mode
        for item in held do
            assert(item)
        end
        assert(("%s"):format(held) ~= "")
        local list: {any} = {3, 1}
        table.sort(list)]]
    )
    testAssert.eq(#found, 0, "the calls the checker writes for a value's methods are not the program's")
end

function M.whatALoopOverAnUntypedValueCallsIsStillJudged()
    local found = prepareDiags([[
        for _ in os.execute("echo restored") as any do
        end]])
    testAssert.eq(#found, 1, "the call written in the loop, and nothing the loop itself does")
    assert(found[1].message:find("preparing Log spawns a process", 1, true), found[1].message)
end

function M.preparationMayNotWriteRequestOrSpawn()
    local found = prepareDiags(
        [[
        local file = assert(io.open(state.path, "w"))
        file:write("restored")
        file:close()
        local pipe = io.popen("echo restored")
        os.execute("curl https://example.invalid")]]
    )
    local messages = {}
    for index, diag in ipairs(found) do
        messages[index] = diag.message
    end
    local text = table.concat(messages, "\n")
    testAssert.eq(#found, 4, text)
    assert(text:find("preparing Log opens a file in a mode that can create or truncate it", 1, true), text)
    assert(text:find("preparing Log writes a file", 1, true), text)
    assert(text:find("preparing Log spawns a process", 1, true), text)
end

function M.preparationMayNotOpenInAModeNothingProvesOrMakeUnknownCalls()
    local found = prepareDiags(
        [[
        local file = assert(io.open(state.path, state.mode))
        file:close()
        notify(state.path)]],
        [[

local function notify(path: string): nil
    os.execute("notify " .. path)
end
]]
    )
    local messages = {}
    for index, diag in ipairs(found) do
        messages[index] = diag.message
    end
    local text = table.concat(messages, "\n")
    testAssert.eq(#found, 2, text)
    assert(text:find("opens a file in a mode nothing proves", 1, true), text)
    assert(text:find("preparing Log spawns a process", 1, true), text)
end

-- What `prepare` reaches is walked once its scopes have closed. A build worker that
-- loaded the `compiler` module for a parameter of that name would check a module
-- another worker owns.
function M.aParameterNamedAsALibraryRootLoadsNoModule()
    local source = prepareWith(
        "",
        [[

local function named(compiler: string): {string}
    return {compiler}
end
]]
    ):gsub(
        "prepare = function%(state: LogState, _: snapshot.RestoreContext%): Log\n",
        "%0        named(state.path)\n",
        1
    )
    project({["game/log.nupp"] = source}, function(dir)
        local path = dir .. "/game/log.nupp"
        local env = envMod.new(dir, {config = {include = {"."}}, cache = false})
        local loadBundledModule, loaded = env.loadBundledModule, {}
        env.loadBundledModule = function(name)
            loaded[#loaded + 1] = name
            return loadBundledModule(name)
        end
        local diags = check.check(parser.parse(source, path), path, env)
        for _, diag in ipairs(diags) do
            assert(diag.severity ~= "error", diag.message)
        end
        local names = " " .. table.concat(loaded, " ") .. " "
        assert(names:find(" nupp.snapshot ", 1, true), "the policy was not checked:" .. names)
        assert(not names:find(" compiler ", 1, true), "checking loaded:" .. names)
    end)
end

function M.aHelperThatPrepareCallsIsWalked()
    local source = prepareWith(
        "",
        [[

local function reopen(path: string): nil
    local file = assert(io.open(path, "w"))
    file:close()
end
]]
    )
        :gsub(
            "prepare = function%(state: LogState, _: snapshot.RestoreContext%): Log\n",
            "%0        reopen(state.path)\n",
            1
        )
    local found
    project({["game/log.nupp"] = source}, function(dir)
        local _, diags = checked(dir, "game/log.nupp", "NUPP2836")
        found = diags
    end)
    testAssert.eq(#found, 1, "a helper prepare calls is walked")
    assert(found[1].message:find("can create or truncate", 1, true), found[1].message)
end

function M.aReopenHelperInAnotherModuleIsAdmittedOnlyWhenItReopens()
    for mode, expected in pairs({["r+"] = 0, w = 1}) do
        local source = prepareWith(
            "        reopen.at(state.path, state.offset)",
            "\nlocal reopen = require(\"game.reopen\")\n"
        )
        local found
        project(
            {
                ["game/log.nupp"] = source,
                [
                    "game/reopen.nupp"
                ] = (
                    [[
module game.reopen

local function open(path: string): any
    return assert(io.open(path, "%s"))
end

export function at(path: string, offset: integer): any
    local file = open(path)
    file:seek("set", offset)

    return file
end
]]
                ):format(mode)
            },
            function(dir)
                local _, diags = checked(dir, "game/log.nupp", "NUPP2836")
                found = diags
            end
        )
        testAssert.eq(#found, expected, "a helper opening with " .. mode)
    end
end

function M.preparationMayNotPassALastingFunctionOrAppend()
    local found = prepareDiags(
        [[
        pcall(os.execute, "touch restored")
        local file = assert(io.open(state.path, "a"))
        file:close()]]
    )
    local messages = {}
    for index, diag in ipairs(found) do
        messages[index] = diag.message
    end
    local text = table.concat(messages, "\n")
    testAssert.eq(#found, 2, text)
    assert(text:find("passes os.execute, which spawns a process", 1, true), text)
    assert(text:find("a mode that can create or truncate it", 1, true), text)
end

local WIPE = [[

local function wipe(path: string): nil
    local file = assert(io.open(path, "w"))
    file:close()
end
]]

function M.aLocalFunctionPassedAsAValueIsWalked()
    local found
    project({["game/log.nupp"] = prepareWith("        pcall(wipe, state.path)", WIPE)}, function(dir)
        local _, diags = checked(dir, "game/log.nupp", "NUPP2836")
        found = diags
    end)
    testAssert.eq(#found, 1, "a function pcall runs is judged as called")
    assert(found[1].message:find("can create or truncate", 1, true), found[1].message)
end

function M.aFunctionPassedThroughAnotherNameIsRefused()
    local found
    local helpers = WIPE .. "\nlocal alias = wipe\nlocal box = {f = wipe}\n"
    project(
        {
            [
                "game/log.nupp"
            ] = prepareWith(
                "        pcall(alias, state.path)\n        pcall(box.f, state.path)\n        xpcall(function(): nil error(\"x\") end, alias)",
                helpers
            )
        },
        function(dir)
            local _, diags = checked(dir, "game/log.nupp", "NUPP2836")
            found = diags
        end
    )
    testAssert.eq(#found, 3, "values pcall and xpcall run that nothing proves")
    for _, diag in ipairs(found) do
        assert(diag.message:find("passes a function whose effects nothing proves", 1, true), diag.message)
    end
end

local function namedPrepare(helpers, name)
    return (
        prepareWith("", helpers)
            :gsub(
                "prepare = function%(state: LogState, _: snapshot.RestoreContext%): Log\n\n        return Log%(path = state.path, offset = state.offset%)\n    end,",
                "prepare = " .. name .. ",",
                1
            )
    )
end

function M.aPrepareNamedByReferenceIsWalked()
    local helpers = [[

local function rebuild(state: LogState, _: snapshot.RestoreContext): Log
    local file = assert(io.open(state.path, "w"))
    file:close()
    return Log(path = state.path, offset = state.offset)
end
]]
    local source = namedPrepare(helpers, "rebuild")
    assert(source:find("prepare = rebuild,", 1, true), source)
    local found
    project({["game/log.nupp"] = source}, function(dir)
        local _, diags = checked(dir, "game/log.nupp", "NUPP2836")
        found = diags
    end)
    testAssert.eq(#found, 1, "the named prepare is walked")
    assert(found[1].message:find("preparing Log opens a file", 1, true), found[1].message)
end

function M.aPrepareTheCheckerCannotSeeIsRefused()
    local helpers = [[

local helpers = require("game.helpers")
]]
    local source = namedPrepare(helpers, "helpers.rebuild")
    local found
    project(
        {
            ["game/log.nupp"] = source,
            [
                "game/helpers.nupp"
            ] = "module game.helpers\n\nexport function rebuild(state: any, _: any): any\n    return state\nend\n",
        },
        function(dir)
            local _, diags = checked(dir, "game/log.nupp", "NUPP2836")
            found = diags
        end
    )
    testAssert.eq(#found, 1, "a prepare named from another module")
    assert(found[1].message:find("names a function whose body the checker cannot see", 1, true), found[1].message)
end

function M.aPolicyNamesItsTypeAsDeclared()
    local aliased = RESTORE:gsub("local record HandleState", "local type Grip = world.Handle\n\n%0", 1)
        :gsub("policy<world%.Handle,", "policy<Grip,", 1)
    project({["game/world.nupp"] = WORLD, ["game/restore.nupp"] = aliased}, function(dir)
        local _, found = checked(dir, "game/restore.nupp", "NUPP2830")
        testAssert.eq(#found, 1, "the index finds a policy by its type's name")
        assert(found[1].message:find('as it was declared, "Handle"', 1, true), found[1].message)
    end)
end

-- Resolving a policy checks its module, so a module that looked at every policy of
-- its package would depend on every module declaring one.
function M.checksOnlyThePolicyModulesThatNameTheType()
    local door = [[
module game.door

local snapshot = require("nupp.snapshot")

export record Door
    open: boolean
end

export const door = snapshot.policy<Door, boolean>({
    capture = function(value: Door): boolean
        return value.open
    end,
    prepare = function(open: boolean, _: snapshot.RestoreContext): Door
        return Door(open = open)
    end,
})
]]
    local files = {["game/world.nupp"] = WORLD, ["game/restore.nupp"] = RESTORE, ["game/door.nupp"] = door}
    project(files, function(dir)
        local env = envMod.new(dir, {config = {include = {"."}}, cache = false})
        local resolveModuleExports = env.resolveModuleExports
        local resolved = {}
        env.resolveModuleExports = function(self, name)
            resolved[name] = true
            return resolveModuleExports(self, name)
        end
        local path = dir .. "/game/door.nupp"
        check.check(parser.parse(door, path), path, env)
        assert(not resolved["game.restore"], "a door's policy needs nothing of the world's")
    end)
end

function M.aPolicySpelledThroughAnotherNameIsRefused()
    local aliased = RESTORE:gsub(
        "export const handle = snapshot.policy<",
        "const declare = snapshot.policy\nexport const handle = declare<",
        1
    )
    project({["game/world.nupp"] = WORLD, ["game/restore.nupp"] = aliased}, function(dir)
        local env = envMod.new(dir, {config = {include = {"."}}, cache = false})
        local path = dir .. "/game/restore.nupp"
        local diags = check.check(parser.parse(aliased, path), path, env)
        local refused = 0
        for _, diag in ipairs(diags) do
            if diag.code == "NUPP2830" then
                refused = refused + 1
            end
        end
        testAssert.eq(refused, 1, "only the module's own spelling is indexed")
    end)
end

return M
