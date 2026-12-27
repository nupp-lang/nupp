local G = require("nupp.compiler.vm.graph")
local clif = require("nupp.compiler.clif.graph")
local fs = require("nupp.compiler.fs")
local ROOT = fs.absolute(assert(debug.getinfo(1, "S").source:match("^@(.*)[/\\]")) .. "/..")
local M = {}

local checkedOwners = {}

-- Checks one module's source and returns its functions as native
-- compilation requests, with the checker's error messages beside them.
local function checkedScope(moduleName, path, source)
    local parser = require("nupp.compiler.syntax.parser")
    local checker = require("nupp.compiler.check")
    local environment = require("nupp.compiler.project.env")
    local trivia = require("nupp.compiler.syntax.triviaarena")
    trivia.installDefault(require("nupp.compiler.syntax.triviaarena.table"))
    local parsed = parser.parse(source, path)
    assert(#parsed.errors == 0, "leaf fixture did not parse")
    local env = environment.new(ROOT, {cache = false, config = {include = {"src"}}})
    local errors = {}
    for _, diagnostic in ipairs(checker.check(parsed, path, env, {})) do
        if diagnostic.severity == "error" then
            errors[#errors + 1] = diagnostic.code .. ": " .. diagnostic.message
        end
    end
    assert(parsed.declaredModuleName == moduleName, "checked leaf module identity")
    local scope = {name = moduleName, path = path, parsed = parsed, functions = {}}
    for _, block in ipairs(parsed.root.blocks) do
        for _, stat in ipairs(block.stats) do
            local node = stat.kind == "exportStmt" and stat.stat or stat
            if node and (node.kind == "localFuncStmt" or node.kind == "funcStmt") then
                local body = node.body
                local declaredName = node.kind == "localFuncStmt" and node.name.text or node.name.base.text
                local kinds = {}
                for index, parameter in ipairs(body.params) do
                    kinds[index] = parameter.type.resolvedType.tag
                end
                local result = body.signatureType.rets[1] and body.signatureType.rets[1].tag
                scope.functions[
                    declaredName
                ] = {
                    name = declaredName,
                    node = node,
                    body = body,
                    scope = scope,
                    paramKinds = kinds,
                    resultKind = result ~= "nil" and result or nil
                }
            end
        end
    end

    return scope, errors
end

local function checkedOwner(moduleName, name)
    if not checkedOwners[moduleName] then
        local path = ROOT .. "/src/" .. moduleName:gsub("%.", "/") .. ".nupp"
        local file = assert(io.open(path, "rb"))
        local source = file:read("*a")
        file:close()
        local scope, errors = checkedScope(moduleName, path, source)
        assert(#errors == 0, errors[1])
        checkedOwners[moduleName] = scope
    end
    local owner = assert(checkedOwners[moduleName].functions[name], "missing checked leaf fixture")
    owner.nativeABI = "leaf"

    return owner
end

local function rejects(call, fragment)
    local ok, problem = pcall(call)
    assert(not ok, "accepted invalid object leaf")
    assert(tostring(problem):find(fragment, 1, true), tostring(problem))
end

function M.leafReturnsKeepExactGraphValuesWithoutVmEntryArguments()
    local g = G.newNative({"uint64"}, "uint64", "leaf")
    local b, target = G.block(g), G.block(g)
    local transported, dead = G.nativeValue(g, "uint64"), G.nativeValue(g, "uint64")
    target.params = {transported, dead}
    b.term = {kind = "jump", edges = {{target = target.id, args = {1, 1}}}}
    target.term = {kind = "return", value = transported, edges = {}}
    G.verify(g)
    G.prune(g)
    G.verify(g)
    assert(#target.params == 1 and g.native.frameFromWindow == nil and g.native.tableArgument == nil)
    local text = clif.emit(g, {name = "slotHash"})
    assert(text:find("function %slotHash(i64) -> i64 tail {", 1, true))
    assert(text:find("return v", 1, true))
    assert(not text:find("sig0", 1, true) and not text:find("return_call", 1, true))
    assert(not text:find("-32", 1, true))
end

function M.leavesCannotAcquireHandlerFramesOrCallManagedServices()
    local function fresh()
        local g = G.newNative({"voidptr", "voidptr", "voidptr", "voidptr", "voidptr", "voidptr"}, "uint64", "leaf")
        return g, G.block(g)
    end

    local g, b = fresh()
    b.term = {kind = "dispatch", args = {1, 2, 3, 4, 5, 6}, edges = {}}
    rejects(
        function()
            G.verify(g)
        end,
        "invalid native dispatch"
    )
    g, b = fresh()
    local recovered = G.emitNative(g, b, "FrameRecover", {5, {kind = "recover"}}, "voidptr")
    local answer = G.emitNative(g, b, "NativeAddress", {recovered}, "uint64")
    b.term = {kind = "return", value = answer, edges = {}}
    rejects(
        function()
            G.verify(g)
        end,
        "cannot access VM state"
    )
    g, b = fresh()
    local declaration = {
        moduleName = "nupp.runtime.vm.helpers",
        name = "pollCleanups",
        params = {"voidptr"},
        result = "nil",
        effects = {mayCollect = true, mayPark = true, mayRaise = true, pure = false}
    }
    G.emitNative(g, b, "NativeHelperCall", {declaration, 1}, nil)
    local answer = G.emitNative(g, b, "NativeConstant", {"0"}, "uint64")
    b.term = {kind = "return", value = answer, edges = {}}
    rejects(
        function()
            G.verify(g)
        end,
        "cannot access VM state or invoke managed helpers"
    )
    rejects(
        function()
            G.newNative({"number"}, "uint64", "leaf")
        end,
        "exact scalar kind"
    )
end

function M.nativeLayoutConstantsComeFromCheckedNuppTypes()
    local units = require("nupp.compiler.pe.units")
    local unitoptions = require("tests.helpers.unitoptions")
    local nativegraph = require("nupp.compiler.vm.nativegraph")
    local moduleName = "nupp.test.nativelayout"
    local path = ROOT .. "/src/nupp/test/nativelayout.nupp"
    local source = [[
module nupp.test.nativelayout
const native = require("nupp.runtime.vm.intrinsics")
local struct Payload
    head: uint8
    word: uint64
end
local type Alias = Payload
local type Pointer = Payload*
export function aliasLayout(unused: uint64): uint64
    return native.sizeOf<Alias>() + native.alignmentOf<Alias>() + native.word(native.fieldOffset<Alias>("word"))
end
local function pointerLayout(unused: uint64): uint64
    return native.sizeOf<Pointer>() + native.alignmentOf<Pointer>()
end
]]

    local function constants(text, name)
        local scope, errors = checkedScope(moduleName, path, text)
        if #errors > 0 then
            error(table.concat(errors, "\n"), 0)
        end
        local owner = assert(scope.functions[name], "missing layout fixture")
        owner.nativeABI = "leaf"
        local g = units.graph(owner, unitoptions.of(owner), nativegraph)
        G.verify(g)
        local found = {}
        for _, block in ipairs(g.blocks) do
            for index, op in ipairs(block.op) do
                assert(not op:find("Call", 1, true), "layout intrinsic left a call: " .. op)
                if op == "NativeConstant" then
                    found[#found + 1] = block.args[index][1] .. ":" .. g.exactTypes[block.dst[index]]
                end
            end
        end

        return table.concat(found, " ")
    end

    local alias = constants(source, "aliasLayout")
    assert(alias == "16:uint64 8:uint64 8:int64", alias)
    local pointer = constants(source, "pointerLayout")
    assert(pointer == "8:uint64 8:uint64", pointer)
    for _, invalid in ipairs({
        {"sizeOf<Alias>", "sizeOf<Missing>", "unknown type"},
        {"sizeOf<Alias>", "sizeOf<Alias, Alias>", "too many type arguments"},
        {"sizeOf<Alias>", "sizeOf", "native layout requires one explicit type argument"},
        {'fieldOffset<Alias>("word")', 'fieldOffset<Alias>("missing")', "native field offset: unknown field"}
    }) do
        local pattern = invalid[1]:gsub("([%(%)])", "%%%1")
        local changed, replacements = source:gsub(pattern, invalid[2], 1)
        assert(replacements == 1)
        rejects(
            function()
                constants(changed, "aliasLayout")
            end,
            invalid[3]
        )
    end
end

function M.nativeUnsignedDivisionKeepsItsExactKindAndTrapOperation()
    local g = G.newNative({"uint64", "uint64"}, "uint64", "leaf")
    local b = G.block(g)
    G.emitNative(g, b, "NativeUDiv", {1, 2}, "uint64")
    b.term = {kind = "return", value = 1, edges = {}}
    G.verify(g)
    G.prune(g)
    G.verify(g)
    assert(clif.emit(g, {name = "unusedDivision"}):find("udiv", 1, true))
    local bad = G.newNative({"uint64", "uint64"}, "uint64", "leaf")
    local entry = G.block(bad)
    G.emitNative(bad, entry, "NativeUDiv", {1, 2}, "int64")
    entry.term = {kind = "return", value = 1, edges = {}}
    rejects(
        function()
            G.verify(bad)
        end,
        "native division requires two unsigned words"
    )
end

function M.localLeafCallsRetainKindsAndRefuseManagedOrChangedCallees()
    local function callGraph()
        local g = G.newNative({"uint64"}, "uint64", "leaf")
        local b = G.block(g)
        G.emitNative(g, b, "NativeConstant", {"42"}, "uint64")
        local declaration = G.nativeLeafDeclaration(checkedOwner("nupp.runtime.vm.objecthash", "slotHash"))
        local answer = G.emitNative(g, b, "NativeLeafCall", {declaration, 1}, "uint64")
        b.term = {kind = "return", value = answer, edges = {}}

        return g, declaration
    end

    local g = callGraph()
    G.verify(g)
    G.prune(g)
    G.verify(g)
    local text = clif.emit(g, {name = "shapeCapacity"})
    assert(text:find("fn0 = %slotHash sig1", 1, true), text)
    assert(text:find("sig1 = (i64) -> i64 tail", 1, true), text)
    assert(not text:find("nupp_rt_", 1, true), text)
    for _, mutation in ipairs({
        {"moduleName", "nupp.runtime.vm.helpers", "native checked declaration source"},
        {"name", "newTable", "native checked declaration source"},
        {"abi", "c", "native leaf declaration ABI"},
        {"result", "int64", "native leaf result kind"},
        {"source", nil, "native operation requires a contract"}
    }) do
        local bad, declaration = callGraph()
        declaration[mutation[1]] = mutation[2]
        rejects(
            function()
                G.verify(bad)
            end,
            mutation[3]
        )
    end
    local bad, declaration = callGraph()
    declaration.params[1] = "float64"
    rejects(
        function()
            G.verify(bad)
        end,
        "native graph operand kind mismatch"
    )
end

function M.leafDeclarationsRequireTheCheckedOwnerAndBody()
    local owner = checkedOwner("nupp.runtime.vm.objecthash", "slotHash")
    local impostor = {}
    for key, value in pairs(owner) do
        impostor[key] = value
    end
    rejects(
        function()
            G.nativeLeafDeclaration(impostor)
        end,
        "checked declaration identity"
    )
    local body = owner.body
    owner.body = {}
    local ok, problem = pcall(G.nativeLeafDeclaration, owner)
    owner.body = body
    assert(not ok and tostring(problem):find("checked body identity", 1, true), tostring(problem))
    local kind = owner.paramKinds[1]
    owner.paramKinds[1] = "float64"
    ok, problem = pcall(G.nativeLeafDeclaration, owner)
    owner.paramKinds[1] = kind
    assert(not ok and tostring(problem):find("checked parameter kind", 1, true), tostring(problem))
    assert(G.nativeLeafDeclaration(owner).params[1] == "uint64")
end

function M.borrowedLeafMemoryKeepsItsGuardsAndCannotClaimHandlerAccess()
    local g = G.newNative({"voidptr", "int64", "uint64"}, "uint64", "leaf")
    local b = G.block(g)
    local read = {source = "borrowed", kind = "uint64", width = 8, signed = false, write = false}
    local write = {source = "borrowed", kind = "uint64", width = 8, signed = false, write = true}
    local answer = G.emitNative(g, b, "NativeLoad", {1, 2, read}, "uint64")
    G.emitNative(g, b, "NativeStore", {1, 2, 3, write})
    b.term = {kind = "return", value = answer, edges = {}}
    G.verify(g)
    G.prune(g)
    G.verify(g)
    local text = clif.emit(g, {name = "shapeFind"})
    assert(text:find("load.i64 v", 1, true) and text:find("store v", 1, true), text)
    assert(not text:find("notrap", 1, true), text)
    read.source = "live"
    rejects(
        function()
            G.verify(g)
        end,
        "borrowed access semantics"
    )
end

function M.rawLeafCallContractsKeepPointersAndEveryTransportedWord()
    local g = G.newNative({"voidptr", "uint64", "uint64", "uint64"}, "uint64", "leaf")
    local b = G.block(g)
    local declaration = G.nativeLeafDeclaration(checkedOwner("nupp.runtime.vm.objecttable", "tableProbe"))
    local answer = G.emitNative(g, b, "NativeLeafCall", {declaration, 1, 2, 3, 4}, "uint64")
    b.term = {kind = "return", value = answer, edges = {}}
    G.verify(g)
    G.prune(g)
    G.verify(g)
    local text = clif.emit(g, {name = "tableRehash"})
    assert(text:find("(i64, i64, i64, i64) -> i64 tail", 1, true), text)
    assert(text:find("call fn0(v1, v2, v3, v4)", 1, true), text)
    declaration.params[1] = "uint64"
    rejects(
        function()
            G.verify(g)
        end,
        "native graph operand kind mismatch"
    )
    local next = G.nativeLeafDeclaration(checkedOwner("nupp.runtime.vm.objecttable", "tableProbe"))
    assert(next.params[1] == "voidptr", "call-site metadata cannot mutate the approved contract")
end

function M.nativeUnsignedRemainderRetainsItsTrapAndExactKind()
    local g = G.newNative({"uint64", "uint64"}, "uint64", "leaf")
    local b = G.block(g)
    G.emitNative(g, b, "NativeURem", {1, 2}, "uint64")
    b.term = {kind = "return", value = 1, edges = {}}
    G.verify(g)
    G.prune(g)
    G.verify(g)
    assert(clif.emit(g, {name = "unusedRemainder"}):find("urem", 1, true))
    for _, operandKind in ipairs({"int64", "boolean"}) do
        local bad = G.newNative({operandKind, operandKind}, "uint64", "leaf")
        local entry = G.block(bad)
        local value = G.emitNative(bad, entry, "NativeURem", {1, 2}, "uint64")
        entry.term = {kind = "return", value = value, edges = {}}
        local ok = pcall(G.verify, bad)
        assert(not ok, "remainder accepted non-unsigned operands")
    end
end

return M
