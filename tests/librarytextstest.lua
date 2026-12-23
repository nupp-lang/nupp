local test = require("assert")
local fs = require("nupp.compiler.fs")
local coretexts = require("nupp.compiler.vm.coretexts")
local generator = require("nupp.core.librarytextsgen")
local ROOT = require("helpers.paths").root

local regex = require("regex")
local APPENDSOURCEPATTERN = regex.compile([[(?s)^(.*?)\n-- Matching an option]])
local LINEPATTERN = regex.compile([[[^\n]+]])
local NAMEPATTERN = regex.compile([[^export const ([A-Za-z0-9_]+): uint64 = ([0-9]+)ULL$]])
local BRANCHPATTERN = regex.compile([[^    if id == ([0-9]+)ULL then$]])
local BRANCHPATTERN2 = regex.compile([[^    elseif id == ([0-9]+)ULL then$]])
local HEXPATTERN = regex.compile([[strings\.appendWord\(h, b, 0x([A-Fa-f0-9]+)ULL, ([0-9]+)ULL\)]])
local PATH = ROOT .. "/src/nupp/runtime/core/librarytexts.nupp"
local M = {}

function M.generatedModuleFitsTheOrdinaryVmInitializer()
    local source = assert(fs.readFile(PATH))
    local parsed = require("nupp.compiler.syntax.parser").parse(source, PATH)
    test.eq(#parsed.errors, 0)
    local env = require("nupp.compiler.project.env").new(ROOT, {cache = false, nativeCompilerServices = false})
    local name = "nupp.runtime.core.librarytexts"
    local diagnostics = require("nupp.compiler.check").check(parsed, PATH, env, {moduleName = name})
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", diagnostic.msg)
    end
    local program = require("program")
    local image = program.image(parsed, name, PATH)
    assert(type(image) == "string" and #image > 0, "the full generated module must emit")
end

function M.generatedExportsAndWordBytesMatchTheCanonicalTexts()
    local source = assert(fs.readFile(PATH))
    test.eq(source, generator.source(), "regenerate librarytexts from its canonical generator")
    local exports, branches, current = {}, {}, nil
    local appendSource = APPENDSOURCEPATTERN:find(source)?.:get(1) or source
    for linematch in LINEPATTERN:each(appendSource) do
        local line = linematch.text
        local namematch = NAMEPATTERN:find(line)
        local name, id = namematch?.:get(1), namematch?.:get(2)
        if name then
            assert(not exports[name], "duplicate text export")
            exports[name] = tonumber(id)
        end
        local branch = BRANCHPATTERN:find(line)?.:get(1) or BRANCHPATTERN2:find(line)?.:get(1)
        if branch then
            current = tonumber(branch)
            assert(not branches[current], "duplicate text branch")
            branches[current] = {}
        end
        for hexmatch in HEXPATTERN:each(line) do
            local hex, count = hexmatch:get(1), hexmatch:get(2)
            count = tonumber(count)
            assert(current and count >= 1 and count <= 8 and #hex <= count * 2)
            hex = string.rep("0", count * 2 - #hex) .. hex
            for at = #hex - 1, 1, -2 do
                branches[current][#branches[current] + 1] = string.char(tonumber(hex:sub(at, at + 1), 16))
            end
        end
    end
    for _, entry in ipairs(coretexts.all()) do
        test.eq(exports[entry.name], entry.id, "named text ids remain unchanged")
        test.eq(table.concat(assert(branches[entry.id])), entry.text, entry.name)
        exports[entry.name], branches[entry.id] = nil, nil
    end
    assert(next(exports) == nil and next(branches) == nil, "no unregistered text exports or branches")
end

return M
