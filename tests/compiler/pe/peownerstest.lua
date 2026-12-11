-- Every function owner of a module the core form reads has a core function:
-- the evaluator finds one for anonymous closures, for closures a module's
-- initializer makes, for a record's static functions and for functions inside
-- a construct the core form refuses, not only for declared functions, so no
-- owner falls back to `functiongraph` for want of one.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local corepiece = require("nupp.compiler.vm.corepiece")
local recordfactory = require("helpers.recordfactory")
local tagged = require("nupp.compiler.vm.taggedprofile")
local route = require("nupp.compiler.pe.route")
local M = {}

local NAME = "peowners"
local PATH = "=" .. NAME .. ".nupp"

local SOURCE = [[
module peowners

local function twice(a: integer): integer
    return a * 2
end

-- Module-level closures: in a table the module builds, and bound to a local.
local ops = {
    double = function(a: integer): integer
        return twice(a)
    end,
    nest = function(a: integer): integer
        local function add(b: integer): integer
            return a + b
        end
        return add(1)
    end
}

local triple = function(a: integer): integer
    return a * 3
end

-- An anonymous closure a declared function makes.
local function adder(a: integer): function(integer): integer
    return function(b: integer): integer
        return a + b
    end
end

-- A record method beside a field default, and a static function.
local record Counter
    count: integer = 0

    function bump(self): integer
        return 1
    end

    function zero(): integer
        return 0
    end
end

-- A closure inside an unsigned numeric for, which the core form refuses in
-- `shorten`.
local function shorten(): integer
    local total: integer = 0
    for _ = 1ULL, 2ULL do
        local f = function(a: integer): integer
            return a + 1
        end
        total = f(total)
    end
    return total
end

export const result = ops.double(1) + ops.nest(2) + triple(3) + adder(1)(2) + Counter():bump() + Counter.zero()
    + shorten()
]]

local function checked()
    local parsed = parser.parse(SOURCE, PATH)
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, PATH, env, {
        moduleName = NAME,
        strict = false,
        lints = {["unused-binding"] = "off"}
    })
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", tostring(diagnostic.line) .. ": " .. diagnostic.msg)
    end

    return {name = NAME, path = PATH, parsed = parsed, diagnostics = diagnostics}
end

local function built()
    local p = recordfactory.describe({checked()}, NAME)
    for _, piece in ipairs(corepiece.compile(p, tagged.forVersion(corepiece.VERSION))) do
        if piece.module.name == NAME then
            return piece
        end
    end
    error("the program's own piece")
end

local piece = built()

local function routes()
    local out = {}
    for at, owner in ipairs(piece.owners) do
        out[owner.key] = piece.routes[at]
    end

    return out
end

local function show(route)
    return type(route) == "table" and table.concat(route, "; ") or tostring(route)
end

function M.everyFunctionOwnerHasACoreFunction()
    local seen = 0
    for at, owner in ipairs(piece.owners) do
        local taken = piece.routes[at]
        if type(taken) == "table" then
            for _, why in ipairs(taken) do
                assert(not why:find("no core function", 1, true), tostring(owner.key) .. ": " .. why)
            end
        end
        if taken ~= false then
            seen = seen + 1
        end
    end
    test(seen >= 11, "every function owner is routed")
end

function M.closuresAreTheEvaluators()
    local taken = routes()
    local keys = {"twice", "adder", "adder/<function>", "Counter:bump", "Counter:zero"}
    -- The module-level closures: `double`, `nest` and the `add` it declares,
    -- and `triple`.
    for _, key in ipairs({"<function>", "<function>#2", "<function>#2/add", "<function>#3"}) do
        keys[#keys + 1] = key
    end
    for _, key in ipairs(keys) do
        test.eq(taken[key], true, key .. ": " .. show(taken[key]))
    end
end

-- A function inside a construct the core form refuses has a core function
-- still, which the evaluator builds, and the function around it says why
-- the evaluator does not build it.
function M.aFunctionInARefusedConstructSaysWhy()
    local taken = routes()
    test.eq(taken["shorten/<function>"], true, show(taken["shorten/<function>"]))
    local outer = show(taken.shorten)
    assert(outer:find("unsupported unsigned numeric for", 1, true), outer)
end

return M
