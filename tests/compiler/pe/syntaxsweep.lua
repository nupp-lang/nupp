-- Small programs that put every kind of operand where every construct takes
-- one, and every kind of statement in every kind of block, each in several
-- surroundings. `pairs` lists them; a pair the checker refuses is no program.
--
-- An operand is a template over a class of value: `$V` is the class's plain
-- value, `$T` its type. A place holds the operand at `$E` and tells `say` what
-- became of it. What a program needs declared is found by the names it uses,
-- so each declaration is used by the code in question alone.
local regex = require("regex")
local WORDPATTERN = regex.compile([[[A-Za-z_][A-Za-z0-9_]*]])
local DECLAREDPATTERN = regex.compile([=[\$[A-Z]]=])
local COUNTPATTERN = regex.compile([=[[0-9]]=])

local M = {}

-- The classes of value: a plain expression of one and its type.
M.CLASSES = {
    int = {value = "3", type = "integer"},
    num = {value = "1.5", type = "number"},
    str = {value = '"ab"', type = "string"},
    bool = {value = "true", type = "boolean"},
    rec = {value = "R(x = 3)", type = "R"},
    tab = {value = "{3, 4}", type = "{integer}"},
    fn = {value = "function(n: integer): integer return n + 1 end", type = "function(integer): integer"},
}
M.CLASS_ORDER = {"int", "num", "str", "bool", "rec", "tab", "fn"}

-- Declarations, in order, each under the name that asks for it.
local DECLARATIONS = {
    {"R", "local record R\n    x: integer\n    function get(self): integer\n        return self.x\n    end\nend"},
    {"P", "local struct P\n    x: integer\nend"},
    {"P2", "local struct P2\n    x: integer\n    y: integer\nend"},
    {"CP", "cdef struct CP\n    x: int32\n    y: float64\nend"},
    {"labs", "cdef function labs(n: int64): int64"},
    {"strlen", "cdef function strlen(s: string): uint64"},
    {"memcmp", "cdef function memcmp(a: string, b: string, n: uint64): int32"},
    {
        "shown",
        [[
local function shown(v: any): string
    if type(v) == "table" then
        return v.x ~= nil and "R" .. tostring(v.x) or "#" .. tostring(#v)
    elseif type(v) == "function" then
        return "f" .. tostring(v(1))
    end
    return tostring(v)
end]]
    },
    {
        "say",
        [[
local function say(...: any): nil
    local out = tostring(select("#", ...))
    for i = 1, select("#", ...) do
        out = out .. "," .. shown((select(i, ...)))
    end
    print(out)
end]]
    },
    {"on", "local function on(): any\n    return true\nend"},
    {"off", "local function off(): any\n    return false\nend"},
    {"none", "local function none(): any\n    return nil\nend"},
    {"one", "local function one(): integer\n    return 1\nend"},
    {"held", "local held: $T = $V"},
    {"fixed", "const fixed: $T = $V"},
    {"dyn", "local function dyn(): any\n    return held\nend"},
    {"give", "local function give(): $T\n    return held\nend"},
    {"many", "local function many(): ($T, $T, $T)\n    return held, held, held\nend"},
    {"dynmany", "local function dynmany(): ...any\n    return held, held, held\nend"},
    {"maybe", "local function maybe(): $T?\n    return held\nend"},
    {"id", "local function id(v: any): any\n    return v\nend"},
    {"same", "local function same(v: $T): $T\n    return v\nend"},
    {"same2", "local function same2(n: integer, v: $T): $T\n    return v\nend"},
    {"named", "local function named(v: $T, n: integer?): $T\n    return v\nend"},
    {"generic", "local function generic<A>(v: A): A\n    return v\nend"},
    {"variadic", "local function variadic(...: any): ...any\n    return ...\nend"},
    {"maker", "local function maker(): function(): $T\n    return function(): $T return held end\nend"},
    {
        "box",
        [[
local box: any = {
    v = held,
    f = function(): any return held end,
    many = function(): ...any return held, held end,
    id = function(v: any): any return v end
}]]
    },
    {"shape", "local shape: {v: $T, n: integer} = {v = held, n = 1}"},
    {"arr", "local arr: {$T} = {held, held}"},
    {
        "H",
        [[
local record H
    v: $T
    function give(self): $T
        return self.v
    end
    function pair(self): ($T, $T)
        return self.v, self.v
    end
    function pass(self, v: $T): $T
        return v
    end
    function pass2(self, n: integer, v: any): any
        return v
    end
end]]
    },
    {"h", "local h = H(v = held)"},
    {"opt", "local opt: H? = on() and h or nil"},
    {"F1", "local record F1\n    v: $T\nend"},
    {"F2", "local record F2\n    n: integer\n    v: $T\nend"},
    {"FA", "local record FA\n    n: integer\n    v: any\nend"},
    {"FC", [[
local record FC
    v: any
    constructor(self, n: integer, v: any)
        self.v = v
    end
end]]},
    {"p", "local p = P(3)"},
    {"place", "local place: $T = $V"},
    {"dplace", "local dplace: any = nil"},
    {"O", "local record O\n    id: integer\nend"},
    {"close", "local function close(takes o: O): nil\n    say('closed', o.id)\nend"},
    {"open", "local function open(id: integer): affine(O, close)\n    return O(id = id)\nend"},
    {"lend", "local function lend(borrows o: O): $T\n    return o.id > 0 and held or held\nend"},
    {"use", "local function use(borrows o: O): integer\n    return o.id\nend"},
    {
        "consume",
        "local function consume(takes o: affine(O, close)): integer\n    local n = o.id\n    own.drop(o)\n    return n\nend"
    },
    {
        "spoil",
        "local function spoil(takes o: affine(O, close)): integer\n    error('spoilt', 0)\n    own.drop(o)\n    return 0\nend"
    },
    {
        "handed",
        "local function handed<A..., R...>(b: boolean, scoped f: function(A...): R..., ...: A...): R...\n"
        .. "    if b then\n        error('kept', 0)\n    end\n    return f(...)\nend"
    },
    -- What a generic function below is given to call, with an integer or an owner.
    {"gReturns", "local function gReturns(n: integer): integer\n    return n + 1\nend"},
    {"gRaises", "local function gRaises(n: integer): integer\n    error('raised', 0)\n    return n\nend"},
    {"gSeveral", "local function gSeveral(n: integer): (integer, integer)\n    return n + 1, n + 2\nend"},
    {"gYields", "local function gYields(n: integer): integer\n    coroutine.yield(n)\n    return n + 1\nend"},
    {
        "gYieldsRaises",
        "local function gYieldsRaises(n: integer): integer\n    coroutine.yield(n)\n    error('raised', 0)\n    return n\nend"
    },
    {
        "oReturns",
        "local function oReturns(takes o: affine(O, close)): integer\n    local n = o.id\n    own.drop(o)\n    return n + 1\nend"
    },
    {
        "oRaises",
        "local function oRaises(takes o: affine(O, close)): integer\n    error('raised', 0)\n    own.drop(o)\n    return 1\nend"
    },
    {
        "oSeveral",
        "local function oSeveral(takes o: affine(O, close)): (integer, integer)\n    local n = o.id\n    own.drop(o)\n"
        .. "    return n + 1, n + 2\nend"
    },
    {
        "oYields",
        "local function oYields(takes o: affine(O, close)): integer\n    local n = o.id\n    own.drop(o)\n"
        .. "    coroutine.yield(n)\n    return n + 1\nend"
    },
    {
        "oYieldsRaises",
        "local function oYieldsRaises(takes o: affine(O, close)): integer\n    local n = o.id\n"
        .. "    own.drop(o)\n    coroutine.yield(n)\n    error('raised', 0)\n    return 1\nend"
    },
    -- Generic functions, by what each does before it calls what it is given. One
    -- told to `stop` raises there.
    {
        "gPlain",
        "local function gPlain<A..., R...>(stop: boolean, f: function(A...): R..., ...: A...): R...\n    return f(...)\nend"
    },
    {
        "gGuard",
        "local function gGuard<A..., R...>(stop: boolean, f: function(A...): R..., ...: A...): R...\n"
        .. "    if stop then\n        error('stopped', 0)\n    end\n    return f(...)\nend"
    },
    {
        "gCheck",
        "local function gCheck(stop: boolean): nil\n    if stop then\n        error('stopped', 0)\n    end\nend"
    },
    {
        "gCalls",
        "local function gCalls<A..., R...>(stop: boolean, f: function(A...): R..., ...: A...): R...\n"
        .. "    gCheck(stop)\n    return f(...)\nend"
    },
    {
        "gNests",
        "local function gNests<A..., R...>(stop: boolean, f: function(A...): R..., ...: A...): R...\n"
        .. "    local n = gGuard(false, gReturns, 1)\n    gCheck(stop or n ~= 2)\n    return f(...)\nend"
    },
    {
        "gFaults",
        "local function gFaults<A..., R...>(stop: boolean, f: function(A...): R..., ...: A...): R...\n"
        .. "    local n = gGuard(false, gReturns, 1)\n    local t: any = stop and {} or {x = {y = n}}\n"
        .. "    local y = t.x.y\n    return f(...)\nend"
    },
    {
        "gPlainOuter",
        "local function gPlainOuter<A..., R...>(stop: boolean, f: function(A...): R..., ...: A...): R...\n"
        .. "    if off() then\n        error('outer', 0)\n    end\n    return gPlain(stop, f, ...)\nend"
    },
    {
        "gGuardOuter",
        "local function gGuardOuter<A..., R...>(stop: boolean, f: function(A...): R..., ...: A...): R...\n"
        .. "    if off() then\n        error('outer', 0)\n    end\n    return gGuard(stop, f, ...)\nend"
    },
    {
        "gCallsOuter",
        "local function gCallsOuter<A..., R...>(stop: boolean, f: function(A...): R..., ...: A...): R...\n"
        .. "    if off() then\n        error('outer', 0)\n    end\n    return gCalls(stop, f, ...)\nend"
    },
    {
        "gNestsOuter",
        "local function gNestsOuter<A..., R...>(stop: boolean, f: function(A...): R..., ...: A...): R...\n"
        .. "    if off() then\n        error('outer', 0)\n    end\n    return gNests(stop, f, ...)\nend"
    },
    {
        "gFaultsOuter",
        "local function gFaultsOuter<A..., R...>(stop: boolean, f: function(A...): R..., ...: A...): R...\n"
        .. "    if off() then\n        error('outer', 0)\n    end\n    return gFaults(stop, f, ...)\nend"
    },
    {
        "why",
        "local function why(e: any): any\n    return type(e) == 'string' and e:find('index', 1, true) and 'stopped' or e\nend"
    },
    {"noise", 'local noise = ""'},
    {"peek", "local function peek(borrows o: O): $T?\n    return o.id > 0 and held or nil\nend"},
    {"gone", "local function gone(borrows o: O): $T?\n    return o.id < 0 and held or nil\nend"},
    {"lendBox", "local function lendBox(borrows o: O): any\n    return box\nend"},
    {"slots", "local slots: {[any]: any} = {}"},
}

-- Operands. `classes` limits one to the classes it has a value of; `varargs`
-- reads the `...` of the function around it; `differs` is one that is not the
-- class's plain value in every place, by its value, its count of values or how
-- its operators bind there. One that `leaves` may end the code around it,
-- and one that `exits` can do so only in a function, or in a loop. An
-- `owner` one makes an owner.
M.OPERANDS = {
    {"literal", "$V"},
    {"paren", "($V)"},
    {"name", "held"},
    {"constName", "fixed"},
    {"parenName", "(held)"},
    {"castName", "held as $T"},
    {"castNameAny", "held as any"},
    {"castDyn", "dyn() as $T"},
    {"castCall", "give() as any"},
    {"castCast", "dyn() as any as $T"},
    {"castMany", "many() as any", differs = true},
    {"castDynMany", "dynmany() as $T", differs = true},
    {"castParen", "(dyn()) as $T"},
    {"parenCast", "(dyn() as $T)"},
    {"castMethod", "h:give() as any"},
    {"castPair", "h:pair() as any", differs = true},
    {"castField", "box.v as $T"},
    {"castIndex", "box['v'] as $T"},
    {"castFieldCall", "box.f() as $T"},
    {"castFieldMany", "box.many() as $T", differs = true},
    {"castSafeCall", "box.f?.() as $T"},
    {"castSafeField", "box?.v as $T"},
    {"castTernary", "(on() ? dyn() : nil) as $T"},
    {"castAnd", "(on() and dyn()) as $T"},
    {"castVararg", "... as $T", varargs = true},
    {"castSwitch", "(switch one() do case 1 -> dyn() else -> nil end) as $T"},
    {"call", "give()"},
    {"dynCall", "dyn()"},
    {"passCall", "same(held)"},
    {"nestedCall", "same(same(held))"},
    {"many", "many()", differs = true},
    {"dynMany", "dynmany()", differs = true},
    {"parenMany", "(many())"},
    {"variadicCall", "variadic(held, held)", differs = true},
    {"namedCall", "named(v = held)"},
    {"pluckCall", "named({v} = shape)"},
    {"genericCall", "generic(held)"},
    {"madeCall", "maker()()"},
    {"fieldCall", "box.f()"},
    {"fieldMany", "box.many()", differs = true},
    {"indexCall", "box['f']()"},
    {"stringCall", 'id "ab"', classes = {str = true}},
    {"tableCall", "id {3, 4}", classes = {tab = true}},
    {"pcallResult", "select(2, pcall(dyn))"},
    {"library", "math.abs(-3)", classes = {int = true}},
    {"libraryField", "math.pi", classes = {num = true}, differs = true},
    {"libraryCast", 'tonumber("3") as integer', classes = {int = true}},
    {"librarySelect", "select(1, held)"},
    {"method", "h:give()"},
    {"methodMany", "h:pair()", differs = true},
    {"methodPass", "h:pass(held)"},
    {"stringMethod", '("AB"):lower()', classes = {str = true}},
    {"safeField", "box?.v"},
    {"safeBracket", "box?.['v']"},
    {"safeCall", "box.f?.()"},
    {"safeMethod", "opt?.:give()"},
    {"safeRecord", "opt?.v"},
    {"field", "box.v"},
    {"shapeField", "shape.v"},
    {"recordField", "h.v"},
    {"structField", "p.x", classes = {int = true}},
    {"newField", "P(3).x", classes = {int = true}},
    {"index", "arr[1]"},
    {"indexDyn", "arr[one()]"},
    {"bracket", "box['v']"},
    {"vararg", "...", varargs = true},
    {"parenVararg", "(...)", varargs = true},
    {"ternary", "on() ? held : held", differs = true},
    {"knownTernary", "true ? held : held", differs = true},
    {"and", "on() and held", differs = true},
    {"or", "none() or held", differs = true},
    {"coalesce", "none() ?? held", differs = true},
    {"maybeCoalesce", "maybe() ?? held", differs = true},
    {"negate", "-(-held)", classes = {int = true, num = true}, differs = true},
    {"length", "#{1, 2, 3}", classes = {int = true}},
    {"lengthName", "#'abc'", classes = {int = true}},
    {"complement", "~(-4)", classes = {int = true}, differs = true},
    {"not", "not off()", classes = {bool = true}},
    {"notEqual", "not (one() == 2)", classes = {bool = true}},
    {"is", "dyn() is $T", classes = {bool = true, int = true, str = true, rec = true}, differs = true},
    {"add", "one() + 2", classes = {int = true}, differs = true},
    {"divide", "held // 1", classes = {int = true}, differs = true},
    {"bits", "held & 7", classes = {int = true}, differs = true},
    {"power", "held ^ 1", classes = {num = true, int = true}, differs = true},
    {"compare", "one() < 2", classes = {bool = true}},
    {"equal", "held == held", differs = true},
    {"concat", "'a' .. dyn()", classes = {str = true, int = true}, differs = true},
    {"interpolated", "`a${held}b`", classes = {str = true, int = true}, differs = true},
    {"interpolatedPlain", "`ab`", classes = {str = true}},
    {"longString", "[[ab]]", classes = {str = true}},
    {"comptime", "comptime do return $V end", classes = {int = true, num = true, str = true, bool = true, tab = true}},
    {"switch", "switch one() do case 1 -> held else -> held end"},
    {"switchTypes", "switch dyn() do case is $T -> held else -> held end"},
    {"do", "do yield held end"},
    {"doStatements", "do local q = dyn() if q == nil then yield held end yield q end"},
    {"calledFunction", "(function(): $T return held end)()"},
    {"calledShort", "(|| -> held)()"},
    {"shortfn", "|n: integer| -> n + 1", classes = {fn = true}, differs = true},
    {"shortfnDo", "|n: integer| -> do return n + 1 end", classes = {fn = true}},
    {"functionName", "same", classes = {fn = true}, differs = true},
    {"functionUpvalue", "function(n: integer): integer return n + one() end", classes = {fn = true}},
    {"tableMany", "{many()}", classes = {int = true}, differs = true},
    {"tableCast", "{dynmany() as integer}", classes = {int = true}, differs = true},
    {"tableNamed", "{x = 3}", classes = {rec = true}, differs = true},
    {"tableEmpty", "{}", classes = {tab = true}, differs = true},
    {"construct", "R(3)", classes = {rec = true}},
    {"constructCast", "R(dyn() as integer)", classes = {int = true}, differs = true},
    {"constructStruct", "P(3)", classes = {rec = true}, differs = true},
    {"constructCdef", "CP(3, 1.5)", classes = {rec = true}, differs = true},
    {"constructH", "H(v = held)", classes = {int = true}, differs = true},
    {"foreign", "labs(-3)", classes = {int = true}},
    {"foreignUnsigned", "strlen('abc')", classes = {int = true}, differs = true},
    {"foreignCast", "labs(-3) as integer", classes = {int = true}},
    {"foreignMany", "memcmp('ab', 'ab', 2)", classes = {int = true}, differs = true},
    {"unsigned", "3ULL", classes = {int = true}, differs = true},
    {"signed", "3LL", classes = {int = true}},
    {"nil", "nil", classes = {int = true}, differs = true, leaves = true},
    {"nilCast", "nil as any", classes = {int = true}, differs = true, leaves = true},
    {"unsafe", "@unsafe held", classes = {int = true}},
    {"borrowedOwner", "use(open(3))", classes = {int = true}, differs = true, owner = true},
    {"lentByOwner", "lend(open(3))", differs = true, owner = true},
    {"lentCast", "lend(open(3)) as any", differs = true, owner = true},
    {"movedOwner", "consume(open(3))", classes = {int = true}, differs = true, owner = true},
    {"castOwner", "use(open(3)) as any", classes = {int = true}, differs = true, owner = true},
    {"yieldedOwner", "use(do yield open(3) end)", classes = {int = true}, differs = true, owner = true},
    {
        "switchedOwner",
        "consume(switch one() do case 1 -> open(3) else -> open(4) end)",
        classes = {int = true},
        differs = true,
        owner = true
    },
    {"ownerOrReturn", "(peek(open(3)) or return)", differs = true, owner = true, exits = true},
    {"ownerOrBreak", "(peek(open(3)) or break)", differs = true, owner = true, exits = true},
    {"ownerOrContinue", "(peek(open(3)) or continue)", differs = true, owner = true, exits = true},
    {"goneOrReturn", "(gone(open(3)) or return)", differs = true, owner = true, leaves = true},
    {"goneOrBreak", "(gone(open(3)) or break)", differs = true, owner = true, leaves = true},
    {"goneOrContinue", "(gone(open(3)) or continue)", differs = true, owner = true, leaves = true},
    {"exitReturn", "dyn() or return", classes = {int = true, str = true}, differs = true, leaves = true},
    {"exitBreak", "dyn() or break", classes = {int = true, str = true}, differs = true, leaves = true},
    {"exitContinue", "none() or continue", classes = {int = true, str = true}, differs = true, leaves = true},
}

-- Places for an operand. `classes` limits one to operands of those classes. An
-- `odd` one raises for most operands, or takes a cast's type for part of its own
-- operator.
local number = {int = true, num = true}
M.PLACES = {
    {"argument", "say($E)"},
    {"firstArgument", "say($E, 1)"},
    {"lastArgument", "say(1, $E)"},
    {"middleArgument", "say(1, $E, 2)"},
    {"typedArgument", "say(same($E))"},
    {"lastTypedArgument", "say(same2(1, $E))"},
    {"anyArgument", "say(id($E))"},
    {"variadicArgument", "say(variadic($E))"},
    {"genericArgument", "say(generic($E))"},
    {"namedArgument", "say(named(v = $E))"},
    {"namedArguments", "say(named(n = 1, v = $E))"},
    {"methodArgument", "say(h:pass($E))"},
    {"lastMethodArgument", "say(h:pass2(1, $E))"},
    {"safeMethodArgument", "say(opt?.:pass($E))"},
    {"fieldArgument", "say(box.id($E))"},
    {"safeArgument", "say(box.id?.($E))"},
    {"closureArgument", "say((function(v: any): any return v end)($E))"},
    {"shortArgument", "say((|v: any| -> v)($E))"},
    {"statementArgument", "same($E) say(1)"},
    {"statementMethodArgument", "h:pass($E) say(1)"},
    {"foreignArgument", "say(labs($E))", classes = {int = true}},
    {"foreignLast", "say(memcmp('ab', 'ac', $E) < 0)", classes = {int = true}},
    {"foreignFirst", "say(memcmp($E, 'ac', 2) < 0)", classes = {str = true}},
    {"protectedArgument", "say(pcall(id, $E))"},
    {"tostringArgument", "say(#tostring($E) > 0)"},
    {"typeArgument", "say(type($E))"},
    {"selectArgument", "say(select(1, $E))"},
    {"selectCount", "say(select('#', $E))"},
    {"packArgument", "say(table.pack($E).n)"},
    {"maxArgument", "say(math.max(1, $E))", classes = number},
    {"floorArgument", "say(math.floor($E))", classes = number},
    {"assertArgument", "say(assert($E))"},
    {"errorArgument", "say(pcall(function(): nil error($E, 0) end))"},
    {"repArgument", "say(('a'):rep($E))", classes = {int = true}},
    {"lenArgument", "say(string.len($E))", classes = {str = true}},
    {"yieldArgument", "say(coroutine.wrap(function(): any coroutine.yield($E) end)())"},
    {"callee", "say(($E)(1))", classes = {fn = true}},
    {"receiver", "say(($E):get())", classes = {rec = true}},
    {"stringReceiver", "say(($E):upper())", classes = {str = true}},
    {"fieldObject", "say(($E).x)", classes = {rec = true}},
    {"safeObject", "say(($E)?.x)", classes = {rec = true}},
    {"indexObject", "say(($E)[1])", classes = {tab = true}},
    {"targetField", "; ($E).x = 3 say(held.x)", classes = {rec = true}},
    {"targetCompound", "; ($E).x += 0 say(held.x)", classes = {rec = true}},
    {"targetCoalesce", "; ($E).x ??= 4 say(held.x)", classes = {rec = true}},
    {"targetIndex", "; ($E)[1] = 3 say(held[1])", classes = {tab = true}},
    {"targetIndexCompound", "; ($E)[1] += 0 say(held[1])", classes = {tab = true}},
    {"targetIndexCoalesce", "; ($E)[1] ??= 4 say(held[1])", classes = {tab = true}},
    {"safeReceiver", "say(($E)?.:get())", classes = {rec = true}},
    {"safeCallee", "say(($E)?.(1))", classes = {fn = true}},
    {"safeIndexObject", "say(($E)?.[1])", classes = {tab = true}},
    {"indexKey", "say(({7, 8, 9})[$E])", classes = {int = true}},
    {"mapKey", "local m: {[any]: any} = {} say(m[$E])"},
    {"safeKey", "say(box?.[$E])"},
    {"constructOnly", "say(F1($E).v)"},
    {"constructLast", "say(F2(1, $E).v)"},
    {"constructAny", "say(FA(1, $E).v)"},
    {"constructCall", "say(F2(v = $E, n = 1).v)"},
    {"constructorLast", "say(FC(1, $E).v)"},
    {"structOnly", "say(P($E).x)", classes = {int = true}},
    {"structFirst", "say(P2($E, 1).x)", classes = {int = true}},
    {"structLast", "say(P2(1, $E).y)", classes = {int = true}},
    {"structCall", "say(P2(one(), $E).y)", classes = {int = true}},
    {"cdefFirst", "say(CP($E, 1.5).x)", classes = {int = true}},
    {"cdefLast", "say(CP(1, $E).y)", classes = number},
    {"cdefOnly", "say(CP($E).x)", classes = {int = true}},
    {"tableItem", "say(#{$E})"},
    {"tableFirst", "say(#{$E, 1})"},
    {"tableLast", "say(#{1, $E})"},
    {"tableNamed", "say(({v = $E}).v)"},
    {"tableKey", "say(({[$E] = 1}) ~= nil)"},
    {"tableValue", "say(({['k'] = $E}).k)"},
    {"returned", "say((function(...: any): any return $E end)(held))"},
    {"returnedMany", "say((function(...: any): ...any return $E end)(held))"},
    {"returnedTyped", "say((function(...: any): $T return $E end)(held))"},
    {"returnedLast", "say((function(...: any): ...any return 1, $E end)(held))"},
    {"returnedFirst", "say((function(...: any): ...any return $E, 1 end)(held))"},
    {"shortBody", "say((|| -> $E)())"},
    {"localValue", "local a = $E say(a)"},
    {"localTyped", "local a: $T = $E say(a)"},
    {"localAny", "local a: any = $E say(a)"},
    {"constValue", "const a = $E say(a)"},
    {"localFirst", "local a, b = $E, 1 say(a, b)"},
    {"localLast", "local a, b = 1, $E say(a, b)"},
    {"localSpread", "local a, b, c = $E say(a, b, c)"},
    {"localCaptured", "local a = $E local f = function(): any return a end say(f())"},
    {"assigned", "place = $E say(place)"},
    {"assignedAny", "dplace = $E say(dplace)"},
    {"assignedLocal", "local a: any = nil a = $E say(a)"},
    {"assignedLast", "local a: any, b: any = nil, nil a, b = 1, $E say(a, b)"},
    {"assignedFirst", "local a: any, b: any = nil, nil a, b = $E, 1 say(a, b)"},
    {"assignedSpread", "local a: any, b: any = nil, nil a, b = $E say(a, b)"},
    {"assignedField", "box.q = $E say(box.q)"},
    {"assignedRecord", "h.v = $E say(h.v)"},
    {"assignedStruct", "p.x = $E say(p.x)", classes = {int = true}},
    {"assignedIndex", "slots[1] = $E say(slots[1])"},
    {"assignedKey", "slots[$E] = 1 say(1)"},
    {"assignedSafe", "box?.q = $E say(box.q)"},
    {"assignedSafeKey", "box?.[$E] = 1 say(1)"},
    {"assignedDiscard", "_ = $E say(1)"},
    {"compound", "local a: $T = held a += $E say(a)", classes = number},
    {"compoundField", "shape.n = 1 shape.n += $E say(shape.n)", classes = {int = true}},
    {"compoundKey", "slots[3] = 1 slots[$E] += 1 say(slots[3])", classes = {int = true}, odd = true},
    {"compoundConcat", "local a: string = 'z' a ..= $E say(a)", classes = {str = true}},
    {"compoundCoalesce", "local a: any = nil a ??= $E say(a)"},
    {"addLeft", "say($E + 1)", classes = number},
    {"addRight", "say(1 + $E)", classes = number},
    {"multiplyLeft", "say($E * 2)", classes = number},
    {"divideRight", "say(6 / $E)", classes = number},
    {"floorDivide", "say(7 // $E)", classes = number},
    {"modulo", "say($E % 2)", classes = number},
    {"power", "say($E ^ 2)", classes = number},
    {"bitsLeft", "say($E & 1)", classes = {int = true}, odd = true},
    {"shiftRight", "say(1 << $E)", classes = {int = true}},
    {"equalLeft", "say($E == held)"},
    {"equalRight", "say(held == $E)"},
    {"equalNil", "say($E == nil)"},
    {"notEqual", "say(nil ~= $E)"},
    {"lessLeft", "say($E < 5)", classes = number},
    {"lessRight", "say(5 < $E)", classes = number},
    {"concatLeft", "say($E .. 'z')", classes = {int = true, str = true}},
    {"concatRight", "say('z' .. $E)", classes = {int = true, str = true}},
    {"negated", "say(- $E)", classes = number},
    {"complemented", "say(~$E)", classes = {int = true}},
    {"inverted", "say(not $E)"},
    {"measured", "say(#$E)", classes = {str = true, tab = true}},
    {"andLeft", "say($E and 1)"},
    {"andRight", "say(on() and $E)"},
    {"orLeft", "say($E or 1)"},
    {"orRight", "say(none() or $E)"},
    {"coalesceLeft", "say($E ?? 1)"},
    {"coalesceRight", "say(none() ?? $E)"},
    {"ternaryTest", "say($E ? 1 : 2)"},
    {"ternaryYes", "say(on() ? $E : nil)"},
    {"ternaryNo", "say(off() ? nil : $E)"},
    {"parenthesized", "say(($E))"},
    {"cast", "say($E as any)"},
    {"tested", "say(($E) is $T)"},
    {"ifTest", "if $E then say(1) else say(2) end"},
    {"ifNotTest", "if not ($E) then say(1) else say(2) end"},
    {"elseifTest", "if off() then say(1) elseif $E then say(2) else say(3) end"},
    {"whileTest", "while $E do say(1) break end say(2)"},
    {"repeatTest", "local n = 0 repeat n = n + 1 until $E or n > 2 say(n)"},
    {"forStart", "for k = $E, 4 do say(k) end", classes = number},
    {"forLimit", "for k = 1, $E do say(k) end", classes = number},
    {"forStep", "for k = 1, 5, $E do say(k) end", classes = number},
    {"forList", "for _, k in ipairs($E) do say(k) end", classes = {tab = true}},
    {"forValues", "for k, w in next, {5}, $E do say(k, w) break end", odd = true},
    {"interpolated", "say(`z${$E}z`)", classes = {int = true, str = true, num = true, bool = true}},
    {"switchValue", "say(switch $E do case 3 -> 1 else -> 2 end)", classes = {int = true}},
    {"switchText", "say(switch $E do case 'ab' -> 1 else -> 2 end)", classes = {str = true}},
    {"switchType", "say(switch $E as any do case is integer -> 1 case is string -> 2 else -> 3 end)"},
    {"switchGuard", "say(switch one() do case 1 where $E -> 1 else -> 2 end)"},
    {"switchResult", "say(switch one() do case 1 -> $E else -> nil end)"},
    {"switchElse", "say(switch one() do case 2 -> nil else -> $E end)"},
    {"yielded", "say(do yield $E end)"},
    {"yieldedLater", "say(do local n = one() yield $E end)"},
    {"fieldDefault", "local record D n: integer v: any = $E end say(D(n = 1).v)"},
    {"doubled", "say($E, $E)"},
    {"nestedCall", "say(id(id($E)))"},
    {"nestedCastCall", "say(id(id($E) as any) as any)"},
    {"nestedTable", "say(#{{$E}, {$E}})"},
    {"nestedConstruct", "say(F1(v = same($E)).v)"},
}

-- Statements, each saying what it did.
M.STATEMENTS = {
    {"empty", "; say(1)"},
    {"local", "local a: integer = one() say(a)"},
    {"localUnset", "local a: any say(a)"},
    {"const", "const a = one() say(a)"},
    {"pattern", "local {x as b} = R(x = 3) say(b)"},
    {
        "localFunction",
        "local function f(n: integer): integer if n < 1 then return 0 end return f(n - 1) + 1 end say(f(3))"
    },
    {
        "method",
        "local record Q x: integer end function Q:more(n: integer): integer return self.x + n end say(Q(x = 1):more(2))"
    },
    {"record", "local record Q x: integer function up(self): integer return self.x + 1 end end say(Q(x = 1):up())"},
    {"struct", "local struct Q x: integer end say(Q(4).x)"},
    {"interface", "local interface Q x: integer end say(1)"},
    {"alias", "local type Q = integer | string local a: Q = one() say(a)"},
    {"foreignFunction", "cdef function toupper(n: int32): int32 say(toupper(97))"},
    {"foreignLoop", "cdef function toupper(n: int32): int32 for k = 97, 98 do say(toupper(k as int32)) end"},
    {"foreignStruct", "cdef struct Q x: int32 end say(Q(4).x)"},
    {"call", "say(one())"},
    {"assign", "dplace = one() say(dplace)"},
    {"compound", "local a = 1 a += 2 say(a)"},
    {"coalesce", "dplace = nil dplace ??= 4 say(dplace)"},
    {"if", "if on() then say(1) end"},
    {"ifElse", "if off() then say(1) elseif none() then say(2) else say(3) end"},
    {"while", "local n = 0 while n < 2 do n += 1 say(n) end"},
    {"whileCall", "local n = 0 while n < one() + 1 do n += 1 if n == 1 then continue end say(n) end"},
    {"repeat", "local n = 0 repeat local m = n + 1 n = m say(n) until m == 2"},
    {"for", "for k = 1, 2 do say(k) end"},
    {"forCall", "for k = 1, one() + 1 do if k == 1 then continue end say(k) end"},
    {"forDown", "for k = 2, 1, -1 do say(k) end"},
    {"forIn", "for k, w in ipairs({5, 6}) do if k == 2 then break end say(k, w) end"},
    {"forPairs", "for k, w in pairs({z = 1}) do say(k, w) end"},
    {"forForeign", "for k = 1, 2 do say(labs(-k)) end"},
    {"goto", "do if on() then goto past end say(1) ::past:: end say(2)"},
    {"gotoLoop", "for k = 1, 2 do if k == 1 then goto next end say(k) ::next:: end"},
    {"gotoBack", "do local k: integer = 0 ::again:: k += 1 if k < 3 then goto again end say(k) end"},
    {"gotoPastOwner", "do if on() then goto past end local o = open(1) say(o.id) ::past:: end say(2)"},
    {"gotoFromOperand", "do local v = 1 + (do if on() then goto past end yield one() end) say(v) ::past:: say(2) end"},
    {"do", "do local a = one() say(a) end"},
    {"doReturn", "say((function(): integer do return 1 end end)())"},
    {"return", "do if off() then return end end say(1)"},
    {"safeAssign", "box?.q = 1 box.w = nil say(box.q)"},
    {"swap", "local a, b = 1, 2 a, b = b, a say(a, b)"},
    {"closure", "local n = 0 local f = function(): nil n += 1 end f() f() say(n)"},
    {"protected", "say(pcall(function(): nil error('no', 0) end))"},
    {"owner", "local o = open(1) say(o.id)"},
    {"ownerDropped", "local o = open(1) own.drop(o) say(1)"},
    {"ownerMoved", "local o = open(1) say(consume(o))"},
    {"ownerOnOnePath", "local o = open(1) if on() then say(consume(o)) end say(2)"},
    {"ownerProtected", "say(pcall(consume, open(1)))"},
    {"ownerProtectedRaise", "local o = open(1) say(pcall(spoil, o))"},
    {"ownerTakenRaise", "say(pcall(function(): any return spoil(open(1)) end))"},
    {"ownerHandedOn", "say(handed(off(), consume, open(1)))"},
    {"ownerKeptBack", "local o = open(1) say(pcall(function(): any return handed(on(), consume, open(2)) end))"},
    {"ownerWrapped", "local w = coroutine.wrap(consume) say(w(open(1)))"},
    {
        "ownerWrappedDead",
        "local w = coroutine.wrap(consume) w(open(1)) for k = 2, 3 do local o = open(k) say((pcall(function(): any return w(o) end))) end"
    },
    {"ownerInLoop", "for k = 1, 2 do local o = open(k) if k == 1 then continue end say(o.id) end"},
    {"ownerCaptured", "local o = open(1) local c = function(): nil takes (o) say(o.id) end c()"},
    {"ownerPassed", "goto past ::past:: local n = use(open(1)) + use(open(2)) say(n)"},
    {
        "ownerOfATarget",
        "lendBox(open(1)).z = do local q = use(open(2)) say(q) yield q end lendBox(open(4)).z = (peek(open(5)) ?? 1) say(0)"
    },
    {"ownerOfASafeTarget", "lendBox(open(1))?.z = do local q = use(open(2)) say(q) yield q end say(0)"},
    {"ownerOfAKey", "slots[use(open(1))] = do local q = use(open(2)) say(q) yield q end say(0)"},
    {
        "ownersOfTargets",
        "lendBox(open(1)).z = do lendBox(open(2)).w = do say(use(open(3))) yield 1 end say(4) yield 2 end say(0)"
    },
    {
        "ownerBesideADo",
        "local q = use(open(1)) + (do do local o = open(2) say(o.id) end say(use(open(3))) yield 1 end) say(q)"
    },
    {
        "ownerOfASelector",
        "say(switch use(open(1)) do case 1 -> do local q = use(open(2)) say(q) yield q end else -> 0 end) say(0)"
    },
    {
        "ownersAndYields",
        "say(do if on() then local q = use(open(1)) say(q) yield use(open(2)) end local w = use(open(3)) yield w end) say(0)"
    },
    {"namedVararg", "local function f(...xs: any): any return xs[1] end say(f(4, 5))"},
    {"genericFunction", "local function f<A>(v: A): A return v end say(f(4))"},
    {"constructor", "local record Q x: integer constructor(self, n: integer) self.x = n end end say(Q(4).x)"},
    {"metamethod", "local q: any = setmetatable({}, {__add = function(a: any, b: any): any return 7 end}) say(q + 1)"},
    {
        "coroutine",
        "local c = coroutine.wrap(function(a: any): any local b = coroutine.yield(a) return b end) say(c(1)) say(c(2))"
    },
    {
        "comptimeFunction",
        "@comptime local function tw(n: integer): integer return n * 2 end const a: integer = comptime do return tw(2) end say(a)"
    },
}

-- Blocks for a statement, at `$S`.
M.BLOCKS = {
    {"plain", "$S"},
    {"do", "do $S end"},
    {"then", "if on() then $S end"},
    {"else", "if off() then say(0) else $S end"},
    {"knownThen", "if true then $S end"},
    {"while", "local u = 0 while u < 1 do u += 1 $S end"},
    {"repeat", "local u = 0 repeat u += 1 $S until u > 0"},
    {"for", "for u = 1, 2 do $S end"},
    {"forIn", "for _, u in ipairs({1, 2}) do $S end"},
    {"nestedFor", "for u = 1, 2 do for w = 1, 2 do $S end end"},
    {"closure", "local g = function(): any $S end g()"},
    {"localFunction", "local function g(): any $S end g()"},
    {"method", "local record G x: integer function go(self): any $S end end G(x = 1):go()"},
    {"shortfn", "local g = || -> do $S return 1 end g()"},
    {"doExpression", "say(do $S yield 1 end)"},
    {"switchArm", "say(switch one() do case 1 -> do $S yield 1 end else -> 2 end)"},
    {"protected", "say(pcall(function(): any $S end))"},
    {"coroutine", "coroutine.wrap(function(): any $S end)()"},
    {"afterGoto", "do if on() then goto there end say(0) ::there:: end $S"},
    {"afterExit", "for u = 1, 3 do if u == 2 then break end end $S"},
    {"afterLoop", "for u = 1, 2 do say(u) end $S"},
}

-- What is around the code in question, at `$C`.
M.SURROUNDINGS = {
    {"top", "$C"},
    {"module", "module main\n$D$C"},
    {"function", "local function run(...: any): any\n$C\nend\nrun(held)", varargs = true},
    {"topLoop", "for i = 1, 2 do\n$C\nend"},
    {
        "functionLoop",
        "local function run(...: any): any\nfor i = 1, one() + 1 do\n$C\nend\nend\nrun(held)",
        varargs = true
    },
    {"afterReturn", "if off() then\nreturn\nend\n$C"},
    {"arm", "if on() then\n$C\nend"},
    -- Past as many loops that start to run now and turn out to call, every
    -- expression's statements are built as written.
    {
        "afterCallingLoops",
        "local function run(...: any): any\n" .. (
            "for k = 1, 2 do noise = tostring(k) end\n"
        ):rep(4) .. "$C\nend\nrun(held)",
        varargs = true
    },
}

-- Where an entry is the whole of a `do` expression, or of an arm's, in a loop it
-- may leave, with what each says followed by what the next statement does: an
-- owner a statement makes closes before that. `plainLoop` is the statement
-- alone.
local RUN = "local function run(...: any): any\nfor i = 1, one() + 1 do\n$C\nend\nend\nrun(held)"
local NEXT = 'print("#%d") %s print("next")'
M.ORDERED = {
    {"plainLoop", RUN, varargs = true, entry = "do " .. NEXT .. " end"},
    {"doLoop", RUN, varargs = true, entry = "dplace = do " .. NEXT .. " yield 1 end"},
    {
        "doAfterCallingLoops",
        "local function run(...: any): any\n" .. (
            "for k = 1, 2 do noise = tostring(k) end\n"
        ):rep(4) .. "for i = 1, one() + 1 do\n$C\nend\nend\nrun(held)",
        varargs = true,
        entry = "dplace = do " .. NEXT .. " yield 1 end"
    },
    {"doTopLoop", "for i = 1, 2 do\n$C\nend", entry = "dplace = do " .. NEXT .. " yield 1 end"},
    {
        "switchLoop",
        RUN,
        varargs = true,
        entry = "dplace = switch one() do case 1 -> do " .. NEXT .. " yield 1 end else -> 2 end"
    },
    {"ifLoop", RUN, varargs = true, entry = "dplace = do if on() then " .. NEXT .. " yield 1 end yield 2 end"}
}

-- `text` with the declarations it names in front, or at `$D`.
local function declared(text, class)
    local needed, names = {}, {}

    local function need(source)
        for wordmatch in WORDPATTERN:each(source) do
            local word = wordmatch.text
            names[word] = true
        end
    end

    need((DECLAREDPATTERN:replace(text, " ")))
    for at = #DECLARATIONS, 1, -1 do
        local name, source = DECLARATIONS[at][1], DECLARATIONS[at][2]
        if names[name] then
            source = source:gsub("%$T", class.type):gsub("%$V", function()
                return class.value
            end)
            need(source)
            table.insert(needed, 1, source)
        end
    end
    local before = #needed > 0 and table.concat(needed, "\n") .. "\n" or ""
    if text:has("$D") then
        return (text:gsub("%$D", function()
            return before
        end))
    end

    return before .. text
end

local function fill(text, values)
    return (text:gsub("%$([A-Z])", function(letter)
        return values[letter]
    end))
end

-- Whether `place` or `operand` is limited to classes without `class`.
local function excludes(entry, class)
    return entry.classes ~= nil and not entry.classes[class]
end

--- The pairs as groups of entries a program can hold together: each operand
--- of a class in one place, and each statement in one block. An entry has its
--- `name`, its `code` on one line, whether it reads `...`, and what its operand
--- and its place say of it (`differs`, `leaves`, `odd`). A `narrow` group's place
--- takes no integer.
function M.groups()
    local out = {}
    for _, className in ipairs(M.CLASS_ORDER) do
        local class = M.CLASSES[className]
        for _, place in ipairs(M.PLACES) do
            if not excludes(place, className) then
                local entries = {}
                for _, operand in ipairs(M.OPERANDS) do
                    if not excludes(operand, className) then
                        local values = {T = class.type, V = class.value}
                        values.E = fill(operand[2], values)
                        entries[
                            #entries + 1
                        ] = {
                            name = operand[1],
                            code = fill(place[2], values),
                            varargs = operand.varargs and not place[1]:startswith("returned"),
                            differs = operand.differs,
                            leaves = operand.leaves,
                            exits = operand.exits,
                            owner = operand.owner
                        }
                    end
                end
                out[
                    #out + 1
                ] = {
                    name = className .. " " .. place[1],
                    place = place[1],
                    class = class,
                    className = className,
                    entries = entries,
                    odd = place.odd,
                    narrow = place.classes ~= nil and not place.classes.int
                }
            end
        end
    end
    for _, block in ipairs(M.BLOCKS) do
        local entries = {}
        for _, statement in ipairs(M.STATEMENTS) do
            entries[#entries + 1] = {name = statement[1], code = fill(block[2], {S = statement[2]})}
        end
        out[#out + 1] = {name = "statement " .. block[1], class = M.CLASSES.int, statements = true, entries = entries}
    end

    return out
end

--- The program of `entries` in `surrounding`, with the line of the first: each
--- is on a line of its own, after a line of output that numbers it, and the
--- last line of output says that none of them left the code around it.
function M.program(entries, surrounding, class)
    local lines = {}
    for index, entry in ipairs(entries) do
        lines[index] = (surrounding.entry or 'do print("#%d") %s end'):format(index, entry.code)
    end
    lines[#lines + 1] = 'print("#end")'
    local code = table.concat(lines, "\n")
    local text = declared(
        (surrounding[2]:gsub("%$C", function()
            return code
        end)),
        class
    ) .. "\n"
    local at = text:index(lines[1])
    local before = text:sub(1, at - 1):count("\n")

    return text, before + 1
end

-- Generic functions that do something before they call what they are given:
-- each kind with each kind of function to call, with and without an owner, two
-- deep or not, protected and in a coroutine, resumed to its end or closed. Each
-- entry has what it `expected`ly says.
function M.generics()
    local entries = {}
    local befores = {"gPlain", "gGuard", "gCalls", "gNests", "gFaults"}
    local calls = {"Returns", "Raises", "Several", "Yields", "YieldsRaises"}

    local function add(b, f, owner, stop, depth, under, tail)
        local yields = f:startswith("Yields")
        local given = owner == "none" and "4" or owner == "fresh" and "open(4)" or "p"
        local call = befores[
            b
        ] .. (
            depth == 2 and "Outer(" or "("
        ) .. tostring(stop) .. ", " .. (owner == "none" and "g" or "o") .. f .. ", " .. given .. ")"
        local body = "local h = open(9) say(h.id) " .. (
            owner == "named" and "local p = open(4) " or ""
        ) .. (tail and "return " .. call or "local r = " .. call .. " say('back') return r")
        local made = "function(): ...any " .. body .. " end"
        -- What it says, as the program should.
        local said = {"1,9"}

        local function closed(id)
            said[#said + 1] = "2,closed," .. id
        end

        local function taken()
            if owner ~= "none" then
                closed(4)
            end
        end

        local stopped = stop and b > 1
        local results, failure = f == "Several" and tail and "5,6" or "5", nil
        if stopped then
            failure = "stopped"
        elseif f:endswith("Raises") then
            failure = "raised"
        end
        local suspended = yields and not stopped
        local count = select(2, COUNTPATTERN:replace(results, "")) + 1
        local answer = failure and "2,false," .. failure or count .. ",true," .. results

        local function ending()
            if not tail and not failure then
                said[#said + 1] = "1,back"
            end
            closed(9)
        end

        local code
        if under == "pcall" then
            if yields then
                return
            end
            code = "local ok, x, y = pcall("
                .. made
                .. ") if not ok then say(ok, why(x)) elseif y == nil then say(ok, x) "
                .. "else say(ok, x, y) end"
            taken()
            ending()
            said[#said + 1] = answer
        else
            code = "local co = coroutine.create(" .. made .. ") local ok, x, y = coroutine.resume(co) "
            if suspended then
                code = code .. "say(ok, x) "
                taken()
                said[#said + 1] = "2,true,4"
                if under == "closed" then
                    code = code .. "say((coroutine.close(co))) say(coroutine.status(co))"
                    closed(9)
                    said[#said + 1] = "1,true"
                else
                    code = code .. "ok, x, y = coroutine.resume(co) "
                end
            elseif under == "closed" then
                return
            end
            if under ~= "closed" then
                code = code
                    .. "if not ok then say(ok, why(x)) elseif y == nil then say(ok, x) else say(ok, x, y) end "
                    .. "say(coroutine.status(co))"
                if not suspended then
                    taken()
                end
                ending()
                said[#said + 1] = answer
            end
            said[#said + 1] = "1,dead"
        end
        entries[
            #entries + 1
        ] = {
            name = table.concat(
                {befores[b], f, owner, stop and "stop" or "go", depth, under, tail and "tail" or "local"},
                " "
            ),
            code = code,
            owner = owner ~= "none",
            expected = table.concat(said, ";") .. ";"
        }
    end

    for b = 1, #befores do
        for _, f in ipairs(calls) do
            for _, owner in ipairs({"none", "fresh", "named"}) do
                for _, stop in ipairs({false, true}) do
                    for depth = 1, 2 do
                        for _, under in ipairs({"pcall", "coroutine", "closed"}) do
                            -- What stops, stops before any function it is given.
                            if not stop or b > 1 and (f == "Returns" or f == "Several") then
                                add(b, f, owner, stop, depth, under, true)
                                add(b, f, owner, stop, depth, under, false)
                            end
                        end
                    end
                end
            end
        end
    end

    return entries
end

return M
