-- Owners released by `affine` cleanups, as a program runs: each case notes
-- the calls it makes, so the order owners are released in is what is held.
-- And what `functioncleanup` refuses of a checked owner.
local test = require("assert")
local program = require("program")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local trivia = require("nupp.compiler.syntax.triviaarena")
local provider = require("nupp.compiler.syntax.triviaarena.table")
local cleanup = require("nupp.compiler.vm.functioncleanup")
local fs = require("nupp.compiler.fs")

local regex = require("regex")
local ROOTPATTERN = regex.compile([=[(?s)^@(.*)[/\\]]=])
local M = {}

local function checked(source)
    trivia.installDefault(provider)
    local path = "=functioncleanup.nupp"
    local parsed = parser.parse(source, path)
    assert(#parsed.errors == 0, parsed.errors[1] and parsed.errors[1].msg)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    for _, diagnostic in ipairs(checker.check(parsed, path, env, {lints = {["unused-binding"] = "off"}})) do
        assert(diagnostic.severity ~= "error", diagnostic.msg)
    end

    return parsed
end

local function refuses(action, text)
    local ok, message = pcall(action)
    assert(not ok, "accepted unsupported cleanup")
    assert(tostring(message):has(text), tostring(message))
end

-- `release`, `acquire` and the rest note what they do, and raise where the
-- case says they fail.
local PRELUDE = [[
local noted: {string} = {}
local failing: {[string]: boolean} = {}

local function note(name: string, borrows value: integer?): nil
    noted[#noted + 1] = value == nil and name or name .. ":" .. tostring(value)
    if failing[name] then
        error(name, 0)
    end
end

local function release(takes value: integer): nil note("release", value) end
local function acquire(value: integer): affine(integer, release) note("acquire", value) return value end
local function consume(takes value: integer, other: integer): integer
    note("consume", value)
    release(value)
    return other
end
local function read(value: integer): integer note("read", value) return value end
local function later(): integer note("later") return 9 end
local function outer(takes value: integer, left: integer, right: integer): integer
    note("outer", value)
    release(value)
    return left
end
local function choose(): boolean note("choose") return #noted < 4 end
]]

-- What running `body` as a function's does, with the functions `failures`
-- names raising: each call in order, then its answer or that it raised.
local function trace(body, failures, result)
    local source = PRELUDE .. "\nlocal function probe(): " .. (
        result or "integer"
    )
        .. "\n"
        .. body
        .. "\nend\n"
        .. "return function(name: string): string\n"
        .. "    for word in name:gmatch(\"%a+\") do failing[word] = true end\n"
        .. "    local ok, value = pcall(function(): any\n"
        .. (
            result and "        local held = probe()\n        note(\"held\")\n        return nil\n"
            or "        return probe()\n"
        )
        .. "    end)\n"
        .. "    noted[#noted + 1] = ok and \"returned \" .. tostring(value) or \"raised \" .. tostring(value)\n"
        .. "    return table.concat(noted, \" \")\nend\n"

    return program.run(checked(source), "functioncleanup")(failures or "")
end

-- Each case: the body, the functions that raise, what it answers, and what it
-- is to do.
local CASES = {
    nestedAcquisitionsAndEarlyReturnUnwindReverseOrder = {
        "do local first = acquire(1) do local inner = acquire(2) return read(7) end end",
        nil,
        "acquire:1 acquire:2 read:7 release:2 release:1 returned 7"
    },
    laterAcquisitionFailureCleansOnlyCompletedAcquisitions = {
        "do local first = acquire(1) local second = acquire(later()) return 7 end",
        "later",
        "acquire:1 later release:1 raised later"
    },
    aRaiseReleasesTheOwner = {
        'local storage = acquire(1) if choose() then error("failure", 0) end return 7',
        nil,
        "acquire:1 choose release:1 raised failure"
    },
    laterArgumentFailureKeepsCallerOwner = {
        "local owner = acquire(1) consume(owner, later()) return 7",
        "later",
        "acquire:1 later release:1 raised later"
    },
    completedNestedTransferIsNotReclaimedOnOuterArgumentFailure = {
        "local first = acquire(1) local second = acquire(2) outer(second, consume(first, 3), later()) return 7",
        "later",
        "acquire:1 acquire:2 consume:1 release:1 later release:2 raised later"
    },
    freshEarlierRHSIsOwnedBeforeLocalPublication = {
        "local first, second = acquire(1), later() return second",
        "later",
        "acquire:1 later release:1 raised later"
    },
    successfulTakesDisarmsOnlyTransferredOwner = {
        "local first = acquire(1) local second = acquire(2) consume(first, 3) return 7",
        nil,
        "acquire:1 acquire:2 consume:1 release:1 release:2 returned 7"
    },
    returnedOwnerIsTheCallersOnceTheRestAreReleased = {
        "local first = acquire(1) local second = acquire(2) return second",
        nil,
        "acquire:1 acquire:2 release:1 held release:2 returned nil",
        "affine(integer, release)"
    },
    cleanupFailureDoesNotPublishOrLoseOwningReturn = {
        "do local first = acquire(1) return acquire(2) end",
        "release",
        "acquire:1 acquire:2 release:1 release:2 raised release",
        "affine(integer, release)"
    },
    conditionCallRunsOneArm = {
        "local storage = acquire(1) if choose() then read(2) else read(3) end return 7",
        nil,
        "acquire:1 choose read:2 release:1 returned 7"
    },
    branchScopesHaveCleanupEdges = {
        "local first = acquire(1) if choose() then local inner = acquire(2) else local other = acquire(3) end return 7",
        nil,
        "acquire:1 choose acquire:2 release:2 release:1 returned 7"
    },
    aBreakReleasesTheIterationsOwner = {
        "local first = acquire(1) while choose() do local inner = acquire(2) break end return 7",
        nil,
        "acquire:1 choose acquire:2 release:2 release:1 returned 7"
    },
    continueUnwindsIterationOwnersBeforeBackEdge = {
        "while choose() do local inner = acquire(2) if inner > 0 then continue end read(5) end return 7",
        nil,
        "choose acquire:2 release:2 choose returned 7"
    },
    terminalErrorArgumentHasNoNormalResultOrLaterArgument = {
        'local owned = acquire(1) outer(owned, error("stop", 0), later()) return 7',
        nil,
        "acquire:1 release:1 raised stop"
    },
    terminalErrorRHSStopsBeforePublicationAndLaterRHS = {
        'local first, second, third = acquire(1), error("stop", 0), later() return 7',
        nil,
        "acquire:1 release:1 raised stop"
    },
    explicitCheckedRaiseUnwindsEnclosingAcquisitions = {
        'do local value = acquire(1) error("stop", 0) end',
        nil,
        "acquire:1 release:1 raised stop"
    },
    scopeCleanupFailureStopsBeforeFollowingSuccessUse = {
        "do local inner = acquire(2) end read(7) return 7",
        "release",
        "acquire:2 release:2 raised release"
    }
}
for name, case in pairs(CASES) do
    M[name] = function()
        test.eq(trace(case[1], case[2], case[4]), case[3])
    end
end

function M.partialMoveAndChangedOwnerMetadataRefuse()
    refuses(
        function()
            cleanup.move({field = "part"})
        end,
        "partial-field"
    )
    local parsed = checked(PRELUDE .. "\nlocal function probe(): integer local value = acquire(1) return 7 end\n")
    local stat
    for _, block in ipairs(parsed.root.blocks) do
        for _, item in ipairs(block.stats) do
            if item.kind == "localFuncStmt" and item.name.text == "probe" then
                stat = item.body.body.stats[1]
            end
        end
    end
    assert(cleanup.localOwner(stat, 1) == stat.automaticOwners[1])
    stat.automaticOwners[1].index = 2
    refuses(
        function()
            cleanup.localOwner(stat, 1)
        end,
        "checked binding"
    )
end

-- A real checked optional owner whose cleanup is a method.
local function optionalMethodOwner()
    local root = fs.absolute(assert(ROOTPATTERN:find(debug.getinfo(1, "S").source)?.:get(1)) .. "/..")
    local path = root .. "/tests/core/catalog-optional-method-cleanups.nupp"
    local file = assert(io.open(path, "rb"))
    local source = file:read("*a")
    file:close()
    local parsed = parser.parse(source, path)
    assert(#parsed.errors == 0)
    local env = environment.new(root, {memoryOnly = true, cache = false, nativeCompilerServices = false})
    for _, diagnostic in ipairs(
        checker.check(parsed, path, env, {
            moduleName = "nupp.core.catalogoptionalmethodcleanups",
            lints = {["unused-binding"] = "off"}
        })
    ) do
        assert(diagnostic.severity ~= "error", diagnostic.msg)
    end
    local result

    local function walk(node)
        if type(node) ~= "table" then
            return
        end
        for _, value in pairs(node.automaticOwners or {}) do
            local t = value.type
            if t.tag == "affine" and t.inner.tag == "union" and t.inner.hasNil then
                result = result or value
            end
        end
        for _, child in ipairs(node) do
            walk(child)
        end
    end

    walk(parsed.root)

    return assert(result, "missing real checked optional method owner")
end

function M.checkedOptionalMethodsKeepCanonicalCleanupAndOwnerIdentity()
    local value = optionalMethodOwner()
    local t = value.type
    assert(cleanup.affine(t) == t)
    assert(cleanup.localOwner(value.stat, value.index) == value)
    assert(#t.cleanups == 1 and t.cleanups[1].kind == "method" and t.cleanups[1].id == "method:close")
    local original = value.type
    value.type = {tag = "affine", inner = original.inner, cleanups = original.cleanups}
    refuses(
        function()
            cleanup.localOwner(value.stat, value.index)
        end,
        "local owner does not match its checked binding"
    )
    value.type = original
    assert(cleanup.localOwner(value.stat, value.index) == value)
end

function M.forgedMethodMetadataAndConditionalOwnersStayRefused()
    local value = optionalMethodOwner()
    local t = value.type
    local item = t.cleanups[1]
    local name = item.name
    item.name = "different"
    refuses(
        function()
            cleanup.affine(t)
        end,
        "canonical method cleanup"
    )
    item.name = name
    local inner = t.inner
    t.inner = {tag = "union", members = inner.members, hasNil = false}
    refuses(
        function()
            cleanup.affine(t)
        end,
        "conditional owner cleanup is unsupported"
    )
    t.inner = inner
    value.guards = {}
    refuses(
        function()
            cleanup.localOwner(value.stat, value.index)
        end,
        "conditional local owner cleanup is unsupported"
    )
    value.guards = nil
    assert(cleanup.localOwner(value.stat, value.index) == value)
end

return M
