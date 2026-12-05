-- Nothing outside the partial evaluator reaches it yet.
--
-- CI runs only the `partial-evaluation` group for a change confined to
-- `src/nupp/compiler/pe/` and `tests/compiler/pe/` (the classifier's `pe`
-- surface in `.github/scripts/classify-changes.lua`). That is sound only while
-- no compiler, tool or runtime module requires the evaluator, since a change
-- to it could otherwise break them without their suites running. This reads
-- every source under `src/` for a module name inside `nupp.compiler.pe`, the
-- way `toollayeringtest` reads the compiler for the tools.
local lexer = require("nupp.compiler.syntax.lexer")
local fs = require("nupp.compiler.fs")

local HERE = require("helpers.paths").tests
local ROOT = HERE:match("^(.*)/[^/]+$") or "."
local PREFIX = "nupp.compiler.pe"

local M = {}

local function names(value)
    return value == PREFIX or value:sub(1, #PREFIX + 1) == PREFIX .. "."
end

local function literal(token)
    if not token or token.kind ~= "string" then
        return nil
    end
    local chunk = loadstring("return " .. token.text)
    local ok, value = pcall(chunk)

    return ok and type(value) == "string" and value or nil
end

--- Every place `text` names an evaluator module, as readable lines: a string
--- literal such as a require's argument, or an inline module path.
local function reaches(text, path)
    local found = {}
    local tokens = lexer.lex(text, path)
    for index, token in ipairs(tokens) do
        local value = literal(token)
        if value and names(value) then
            found[#found + 1] = ("%s:%d names %s"):format(path, token.line or 0, value)
        end
        local previous = tokens[index - 1]
        if token.kind == "name" and token.text == "nupp" and not (previous and previous.text == ".") then
            local parts = {}
            local at = index
            while tokens[at] and tokens[at].kind == "name" do
                parts[#parts + 1] = tokens[at].text
                if not (tokens[at + 1] and tokens[at + 1].text == ".") then
                    break
                end
                at = at + 2
            end
            local chain = table.concat(parts, ".")
            if names(chain) then
                found[#found + 1] = ("%s:%d names %s"):format(path, token.line or 0, chain)
            end
        end
    end

    return found
end

function M.nothingOutsideThePartialEvaluatorRequiresIt()
    local sources = {}
    for _, path in ipairs(fs.listFiles(ROOT .. "/src")) do
        local relative = path:match("(src/.*)$")
        if relative
            and (relative:match("%.nupp$") or relative:match("%.lua$"))
            and not relative:match("^src/nupp/compiler/pe/")
        then
            sources[#sources + 1] = {path = path, relative = relative}
        end
    end
    assert(#sources > 100, "the sources were not found under " .. ROOT)
    local found = {}
    for _, source in ipairs(sources) do
        local file = assert(io.open(source.path, "rb"))
        local text = file:read("*a")
        file:close()
        for _, line in ipairs(reaches(text, source.relative)) do
            found[#found + 1] = line
        end
    end
    assert(
        #found == 0,
        "the partial evaluator is now reached from outside src/nupp/compiler/pe/:\n  " .. table.concat(
            found,
            "\n  "
        )
        .. "\nRemove the narrow `pe` rules from .github/scripts/classify-changes.lua (and their"
        .. " `except`s) so its changes select what a compiler change does, then delete this suite."
    )
end

-- The reading above has to be able to say no, or its passing says nothing.
function M.theReadingFindsEachShapeOfEdge()
    local function count(text)
        return #reaches(text, "src/nupp/compiler/example.nupp")
    end

    assert(count('local pe = require("nupp.compiler.pe.interpret")') > 0, "a literal require")
    assert(count('const {type Module} = require("nupp.compiler.pe.coreform")') > 0, "a type-only import")
    assert(count('local ok = pcall(require, "nupp.compiler.pe")') > 0, "a protected require")
    assert(count("local m: nupp.compiler.pe.coreform.Module = x") > 0, "an inline module path")
    assert(count('local check = require("nupp.compiler.check")') == 0, "another compiler module")
    assert(count('local perf = require("nupp.compiler.perf")') == 0, "a name sharing the prefix's letters")
    assert(count("-- nupp.compiler.pe is not wired in") == 0, "a comment")
end

return M
