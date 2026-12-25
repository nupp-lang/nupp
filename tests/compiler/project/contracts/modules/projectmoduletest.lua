local fixture = require("helpers.projectfixture")
local testAssert = fixture.testAssert
local compilerEnv = fixture.compilerEnv
local tempProject = fixture.tempProject

local hostSystem = require("helpers.projectfixture").hostSystem
local compiledRuntimeSources = require("helpers.projectfixture").compiledRuntimeSources

local M = {}

function M.moduleChecksAgainstPartialCycleInterfacesAreCheckedAgain()
    local files = {
        ["nupp.lua"] = 'return {include = {"."}}\n',
        [
            "m.nupp"
        ] = [[
module m
const d = require("d")
export const K: integer = 7
export function f(): integer
    return K + d.one()
end
]],
        [
            "d.nupp"
        ] = [[
module d
export function one(): integer
    return 1
end
export function late(): integer
    const u: any = require("u")
    return u.g() as integer
end
]],
        ["u.nupp"] = [[
module u
const m = require("m")
export function g(): integer
    return m.K + m.f()
end
]],
    }
    local dir = tempProject(files)
    local env = compilerEnv.new(dir, {cache = false})
    local root, diagnostics, rootType, rootExports = compilerEnv.checkModuleSource(
        env,
        dir .. "/m.nupp",
        files["m.nupp"]
    )
    testAssert.eq(#diagnostics, 0)
    local partial = assert(env.loaded.u)
    assert(#partial.compatDiagnostics > 0, "the recursive check sees m before K is declared")
    local checked, current = compilerEnv.checkModuleSource(env, dir .. "/u.nupp", files["u.nupp"])
    testAssert.eq(#current, 0, "a runtime compile must check against m's completed interface")
    assert(checked ~= partial.result, "a check against a partial interface cannot be reused")
    local again, _, againType, againExports = compilerEnv.checkModuleSource(env, dir .. "/m.nupp", files["m.nupp"])
    assert(
        root == again and rootType == againType and rootExports == againExports,
        "the cycle's root keeps its completed interface"
    )
    local reused = compilerEnv.checkModuleSource(env, dir .. "/u.nupp", files["u.nupp"])
    assert(reused == checked, "the fresh completed check can be reused")
    local partialParent = env.loaded.d.result
    local parent, parentDiagnostics = compilerEnv.checkModuleSource(env, dir .. "/d.nupp", files["d.nupp"])
    testAssert.eq(#parentDiagnostics, 0)
    assert(parent ~= partialParent, "callers of a partial check must also be checked again")
    local parentAgain = compilerEnv.checkModuleSource(env, dir .. "/d.nupp", files["d.nupp"])
    assert(parentAgain == parent, "a caller checked against completed dependencies can be reused")
    fixture.remove(dir)
end

-- A completed check of a carried module releases its tree. Compiling that module
-- for the runtime checks its source again, and that check has to keep the types
-- the program was checked against: a module checked after it must meet the one
-- `MessageBus`, not a second one.
function M.recheckingACarriedModuleKeepsItsTypes()
    local files = {
        ["nupp.lua"] = 'return {include = {"."}}\n',
        [
            "latebus.nupp"
        ] = 'module latebus\n\nconst events = require("events")\n\n'
        .. "export function make(bus: events.MessageBus<integer>): string\n"
        .. '    return bus:count() == 0 and "empty" or "full"\nend\n',
        [
            "main.nupp"
        ] = 'const events = require("events")\nconst latebus = require("latebus")\n\n'
        .. "const bus: events.MessageBus<integer> = events.MessageBus()\nprint(latebus.make(bus))\n",
    }
    local dir = tempProject(files)
    local env = compilerEnv.new(dir, {cache = false})
    local carried = assert(env.bundled.events, "events is a carried module")
    assert(carried.result == nil, "a completed carried check keeps no tree")
    local source = assert(require("nupp.compiler.bundled").source("/events.nupp"))

    local result, diagnostics, moduleType, exports = compilerEnv.checkModuleSource(env, "events", source, {
        moduleName = "events",
        strict = false,
    })
    testAssert.eq(#result.errors, 0)
    assert(result.root ~= nil, "the recheck hands back a tree to compile")
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", tostring(diagnostic.message))
    end
    assert(moduleType == carried.type, "the recheck keeps the module's type")
    assert(exports == carried.exports, "the recheck keeps the module's exports")
    assert(compilerEnv.resolveModuleExports(env, "events") == carried.exports, "later modules see the first check")

    for _, name in ipairs({"latebus", "main"}) do
        local _, checked = compilerEnv.checkModuleSource(env, dir .. "/" .. name .. ".nupp", files[name .. ".nupp"])
        for _, diagnostic in ipairs(checked) do
            assert(diagnostic.severity ~= "error", name .. ": " .. tostring(diagnostic.message))
        end
    end
    fixture.remove(dir)
end

function M.moduleSourceChecksReuseOnlyMatchingSourceAndContext()
    local dir = tempProject({["nupp.lua"] = 'return {include = {"."}}\n'})
    local env = compilerEnv.new(dir, {cache = false})
    local path = dir .. "/sample.nupp"
    local source = "module sample\nexport const value: integer = 1\n"
    local first, diagnostics, firstType, firstExports = compilerEnv.checkModuleSource(env, path, source)
    testAssert.eq(#diagnostics, 0)
    local again, _, againType, againExports = compilerEnv.checkModuleSource(env, path, source)
    assert(
        first == again and firstType == againType and firstExports == againExports,
        "a source-identical check in one environment owns one parse and export graph"
    )
    local strict = compilerEnv.checkModuleSource(env, path, source, {strict = false})
    assert(strict ~= first, "changed strictness must not reuse the earlier check")
    local declared = compilerEnv.checkModuleSource(env, path, source, {strict = false, declarationFile = true})
    assert(declared ~= strict, "a declaration check must not reuse an implementation check")
    local implemented = compilerEnv.checkModuleSource(env, path, source, {strict = false})
    assert(implemented ~= declared, "an implementation check must not reuse declaration mode")
    local compatible, compatDiagnostics = compilerEnv.checkModuleSource(env, path, source, {
        strict = false,
        compat = "lua51"
    })
    testAssert.eq(#compatDiagnostics, 0, "native checking has no Lua compatibility profile")
    assert(compatible ~= strict, "changed compatibility must not reuse the earlier check")
    local named, namedDiagnostics = compilerEnv.checkModuleSource(env, dir .. "/context.nupp", "return 1\n", {
        moduleName = "first"
    })
    testAssert.eq(#namedDiagnostics, 0)
    local renamed, renamedDiagnostics = compilerEnv.checkModuleSource(env, dir .. "/context.nupp", "return 1\n", {
        moduleName = "second"
    })
    testAssert.eq(#renamedDiagnostics, 0)
    assert(renamed ~= named, "changed module ownership must not reuse the earlier check")
    local changed, changedDiagnostics = compilerEnv.checkModuleSource(env, path, source .. "export const other = 2\n")
    assert(changed ~= strict and #changedDiagnostics == 0, "changed source gets its own completed check")
    fixture.remove(dir)
end

function M.bundledSourcesShareTheirPendingAndCompletedExports()
    local dir = tempProject({["nupp.lua"] = 'return {include = {"."}}\n'})
    local env = compilerEnv.new(dir, {cache = false})
    local loaded = assert(env.bundled.types, "the types facade checks through its bundled dependency cycle")
    assert(loaded == env.loadedPaths.types, "the bundled cache and lifecycle share one completed record")
    assert(not loaded.inProgress and loaded.exports.types.Key and loaded.exports.types.Debug)
    assert(loaded.result == nil, "completed bundled interfaces do not retain their parsed implementation")
    assert(loaded.source and loaded.checkContext, "source inspection and check context remain available")
    testAssert.eq(env.bundled.types, loaded, "a repeated bundled lookup retains the exact export graph")
    local reflection = assert(env.bundled["nupp.compiler.runtime.reflect"])
    assert(
        reflection == env.loadedPaths["nupp.compiler.runtime.reflect"],
        "recursive reflection retains one export graph"
    )
    assert(not reflection.inProgress and reflection.source and reflection.resource)
    assert(reflection.result == nil, "recursive bundled implementations also release their parse result")
    testAssert.eq(loaded.resource, "/types/init.nupp")
    assert(loaded.declared and not loaded.declarationOnly)
    local host = assert(env.bundled.ffi)
    testAssert.eq(host, env.loadedPaths["nupp.host.internal.ffi"])
    assert(host.declared and not host.inProgress and host.source and host.result == nil)
    testAssert.eq(host.resource, "/nupp/host/internal/ffi.nupp")
    fixture.remove(dir)
end

function M.warmingBundledMetadataPreservesProjectModulePrecedence()
    local dir = tempProject({
        ["nupp.lua"] = 'return {include = {"."}}\n',
        ["ffi.nupp"] = 'module ffi\nexport const projectOnly = "project"\n',
    })
    local env = compilerEnv.new(dir, {cache = false})
    local bundled = assert(env.bundled.ffi)
    assert(env.loaded.ffi == nil, "reading bundled metadata does not select it over project source")
    local resolved = assert(env.resolveModule(env, "ffi"))
    local selected = assert(env.loaded.ffi)
    assert(selected ~= bundled and selected.path == dir .. "/ffi.nupp")
    assert(selected.type == resolved and selected.exports.values.projectOnly)
    fixture.remove(dir)
end

function M.malformedBundledDeclarationsAreRefusedInBothProfiles()
    local parser = require("nupp.compiler.syntax.parser")
    local dir = tempProject({["nupp.lua"] = 'return {include = {"."}}\n'})
    local environments = {
        compilerEnv.new(dir, {
            cache = false
        }),
        compilerEnv.new(dir, {
            cache = false,
            compat = "lua51"
        }),
    }
    local provider = "nupp.host.internal.ffi"
    local original = parser.parse
    parser.parse = function(source, filename, ...)
        return original(filename == provider and "local =" or source, filename, ...)
    end
    local ok, reason = pcall(function()
        for _, env in ipairs(environments) do
            testAssert.eq(env.bundled.ffi, false, "syntax errors cannot become unknown-but-accepted modules")
            testAssert.eq(env.bundled[provider], false)
            for _, name in ipairs({"ffi", provider}) do
                assert(env.loaded[name] == nil and env.loadedPaths[name] == nil, "refused bundle retained " .. name)
            end
        end
    end)
    parser.parse = original
    fixture.remove(dir)
    assert(ok, reason)
end

function M.moduleSourceCheckFailuresReleaseTheirPendingEntry()
    local dir = tempProject({["nupp.lua"] = 'return {include = {"."}}\n'})
    local env = compilerEnv.new(dir, {cache = false})
    local path = dir .. "/sample.nupp"
    local source = "module sample\nexport const value: integer = 1\n"
    local checker = require("nupp.compiler.check")
    local original = checker.check
    checker.check = function()
        error("check failed deliberately", 0)
    end
    local ok, problem = pcall(compilerEnv.checkModuleSource, env, path, source, {moduleName = "sample"})
    checker.check = original
    assert(not ok and tostring(problem):find("check failed deliberately", 1, true))
    assert(env.loadedPaths[path] == nil and env.loaded.sample == nil, "a thrown check leaves no pending module")
    local _, diagnostics = compilerEnv.checkModuleSource(env, path, source, {moduleName = "sample"})
    testAssert.eq(#diagnostics, 0)
    assert(env.loaded.sample ~= nil and not env.loaded.sample.inProgress, "the entry can be checked after a failure")
    local completed = env.loaded.sample
    checker.check = function()
        error("replacement failed deliberately", 0)
    end
    local replaced = pcall(compilerEnv.checkModuleSource, env, path, source .. "\n", {moduleName = "sample"})
    checker.check = original
    assert(
        not replaced and env.loaded.sample == completed and env.loadedPaths[path] == completed,
        "a thrown replacement restores the completed record it temporarily owned"
    )
    local _, broken = compilerEnv.checkModuleSource(
        env,
        path,
        "module sample\nexport const value: integer = \"bad\"\n",
        {moduleName = "sample"}
    )
    assert(#broken > 0 and not env.loaded.sample.inProgress, "diagnostic failures complete their module record")
    local _, recovered = compilerEnv.checkModuleSource(env, path, source, {moduleName = "sample"})
    testAssert.eq(#recovered, 0, "corrected source can replace the failed check")
    fixture.remove(dir)
end

return M
