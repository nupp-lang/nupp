local program = require("nupp.compiler.vm.programgraph")
local checked = {}
local M = setmetatable({}, {__index = program})
local factoryName = "nupp.runtime.provider.corerecord"
local providers = {
    "nupp.internal.metatable",
    "nupp.compiler.floatparts",
    "nupp.compiler.vm.imagebytes",
    "nupp.compiler.project.coveredgraph",
    "nupp.compiler.project.plaincodec",
    factoryName,
}

local function provider(name)
    if checked[name] then
        return checked[name]
    end
    local root = require("helpers.paths").tests .. "/.."
    local path = root .. "/src/" .. name:gsub("%.", "/") .. ".nupp"
    local file = assert(io.open(path, "rb"))
    local parsed = require("nupp.compiler.syntax.parser").parse(file:read("*a"), path)
    file:close()
    assert(#parsed.errors == 0)
    local env = require("nupp.compiler.project.env").new(root, {cache = false})
    local diagnostics = require("nupp.compiler.check").check(parsed, path, env, {moduleName = name})
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity == "warning", diagnostic.message)
    end
    checked[name] = {name = name, path = path, parsed = parsed, diagnostics = diagnostics}

    return checked[name]
end

-- The factory modules the core calls in place of a function taking owned
-- captures (ownedcallables) and of own.manage (managedcalls), each after
-- what it requires, as `nupp build` carries them (guestbuild).
local ownedcallables = require("nupp.compiler.vm.ownedcallables")
local managedcalls = require("nupp.compiler.vm.managedcalls")
local ownershipProviders = {
    callable = {"nupp.internal.metatable", ownedcallables.MODULE},
    managed = {"nupp.internal.metatable", "nupp.runtime.managed", managedcalls.MODULE},
}

-- Adds the checked factory without moving existing inputs. Piece fixtures
-- can put it before their entry, whose initializer must remain last.
function M.inputs(inputs, beforeEntry)
    local records, carried, needs = false, {}, {}

    local function visit(node)
        if type(node) ~= "table" or node.kind == "name" and node.text then
            return
        end
        records = records or node.kind == "recordDecl" and node.declKind == "record"
        needs.callable = needs.callable or ownedcallables.taking(node)
        needs.managed = needs.managed or managedcalls.managing(node)
        for _, child in ipairs(node) do
            visit(child)
        end
    end

    for _, input in ipairs(inputs) do
        carried[input.name] = true
        visit(input.parsed.root)
    end
    local wanted = {}
    if records or carried[factoryName] then
        for _, name in ipairs(providers) do
            wanted[#wanted + 1] = name
        end
    end
    for _, kind in ipairs({"callable", "managed"}) do
        if needs[kind] then
            for _, name in ipairs(ownershipProviders[kind]) do
                wanted[#wanted + 1] = name
            end
        end
    end
    if #wanted > 0 then
        local expanded = {}
        for _, input in ipairs(inputs) do
            expanded[#expanded + 1] = input
        end
        local index = #expanded + 1
        for at, input in ipairs(expanded) do
            if input.name == beforeEntry then
                index = at
                break
            end
        end
        for _, name in ipairs(wanted) do
            if not carried[name] then
                carried[name] = true
                table.insert(expanded, index, provider(name))
                index = index + 1
            end
        end
        inputs = expanded
    end

    return inputs
end

function M.describe(inputs, entry, options)
    return program.describe(M.inputs(inputs, entry), entry, options)
end

return M
