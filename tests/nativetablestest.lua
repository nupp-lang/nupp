-- Table semantics as the contracts state them (2.4, 2.13, 4.2, 9), run as
-- small programs through the installed runtime: under a compiler built with
-- `scripts/vm-cli build --native-core` every store, lookup, append and border
-- here runs on the Nupp table handlers; without the object the Rust step
-- answers the same programs, which is what makes the suite differential.
local testAssert = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local check = require("tests.helpers.fragment")
local program = require("tests.program")
local envMod = require("nupp.compiler.project.env")

local HERE = assert(debug.getinfo(1, "S").source:match("^@(.*)[/\\]"))
local env = envMod.new(HERE .. "/..")

local function run(lines)
    local src = table.concat(lines, "\n")
    local result = parser.parse(src, "test.nupp")
    testAssert.eq(#result.errors, 0, "syntax errors")
    local diags = check.check(result, "test.nupp", env, check.library("nativetablestest"))
    testAssert.eq(#diags, 0, "check diagnostics" .. (diags[1] and (": " .. diags[1].message) or ""))

    return program.run(result, "native_tables_test", "test.nupp")
end

local M = {}

function M.hashKeysIterateInInsertionOrderAcrossGrowth()
    local order, count = run({
        "local m: {[string]: integer} = {}",
        "for i = 1, 100 do m[\"k\" .. i] = i end",
        "for i = 1, 100, 3 do m[\"k\" .. i] = nil end",
        "for i = 101, 140 do m[\"k\" .. i] = i end",
        "m.k5 = 500",
        "local order: {string} = {}",
        "local count = 0",
        "for k, v in pairs(m) do order[#order + 1] = k; count = count + 1 end",
        "return table.concat(order, \",\"), count",
    })
    local expected = {}
    for i = 1, 140 do
        if i > 100 or i % 3 ~= 1 then
            expected[#expected + 1] = "k" .. i
        end
    end
    testAssert.eq(count, #expected, "every surviving key is visited once")
    testAssert.eq(order, table.concat(expected, ","), "first insertion decides the order; a rewrite keeps it")
end

function M.nextContinuesFromAnyKeyAndSkipsNilValues()
    local first, afterB, afterD, visited = run({
        "local m: {[string]: any} = {}",
        "m.a = 1; m.b = 2; m.c = 3; m.d = 4",
        "m.c = nil",
        "local k1 = next(m)",
        "local k2 = next(m, \"b\")",
        "local k3 = next(m, \"d\")",
        "local visited = 0",
        "for k in pairs(m) do visited = visited + 1; m[k] = nil end",
        "return k1 as string, k2 as string, k3 as string, visited",
    })
    testAssert.eq(first, "a", "the first key")
    testAssert.eq(afterB, "d", "a key whose value went nil is skipped")
    testAssert.eq(afterD, nil, "the last key has no successor")
    testAssert.eq(visited, 3, "clearing the current key during traversal visits every key once")
end

-- Clearing the array part's last entry trims it; the traversal standing on
-- that key goes on to the hash part rather than refusing the key.
function M.clearingTheLastArrayEntryDuringTraversalContinues()
    local visited, cleared, last = run({
        "local t: {[integer]: boolean} = {}",
        "for i = 1, 5 do t[i] = true end",
        "t[100] = true",
        "local visited = 0",
        "for k in pairs(t) do visited = visited + 1; t[k] = nil end",
        "local u: {boolean} = {true, true, true}",
        "for k in pairs(u) do if k == 3 then u[k] = nil end end",
        "return visited, next(t) == nil, #u",
    })
    testAssert.eq(visited, 6, "every key is visited once")
    testAssert.eq(cleared, true, "every key was cleared")
    testAssert.eq(last, 2, "the last entry went")
end

function M.rehashDropsNilEntriesAndKeepsTheRest()
    local keys, absent = run({
        "local m: {[string]: any} = {}",
        "m.a = 1; m.b = 2; m.c = 3; m.d = 4; m.e = 5; m.f = 6",
        "m.b = nil; m.d = nil; m.f = nil",
        "for i = 1, 20 do m[\"g\" .. i] = i end",
        "local keys: {string} = {}",
        "for k in pairs(m) do keys[#keys + 1] = k end",
        "return table.concat(keys, \",\"), m.b == nil and m.d == nil and m.f == nil",
    })
    local expected = {"a", "c", "e"}
    for i = 1, 20 do
        expected[#expected + 1] = "g" .. i
    end
    testAssert.eq(keys, table.concat(expected, ","), "live entries keep their order through a rehash")
    testAssert.eq(absent, true, "nil-valued keys stay absent")
end

function M.integerKeysFillTheArrayPartAndMigrateFromTheHash()
    local length, second, third, fifth, sparse = run({
        "local t: {[number]: string} = {}",
        "t[3] = \"c\"",
        "t[5] = \"e\"",
        "t[2] = \"b\"",
        "t[1] = \"a\"",
        "local sparse = #t",
        "t[4] = \"d\"",
        "return #t, t[2], t[3], t[5], sparse",
    })
    testAssert.eq(sparse, 3, "keys contiguous from 1 are the border; a gap stops it")
    testAssert.eq(length, 5, "filling the gap pulls the keys past it into the array part")
    testAssert.eq(second, "b", "a migrated key reads back")
    testAssert.eq(third, "c", "a migrated key reads back")
    testAssert.eq(fifth, "e", "the key past the gap reads back after migration")
end

function M.typedIntegerIndicesAppendAndRead()
    local length, middle, past = run({
        "local a: {integer} = {}",
        "for i = 1, 100 do a[i] = i * 2 end",
        "local past = a[101]",
        "return #a, a[50], past",
    })
    testAssert.eq(length, 100, "a hundred appends by integer index")
    testAssert.eq(middle, 100, "the fiftieth entry")
    testAssert.eq(past, nil, "past the border reads nil")
end

function M.theBorderShrinksPastTrailingNils()
    local afterLast, afterHole, afterBoth, afterHoleOnly = run({
        "local t: {integer} = {1, 2, 3, 4, 5}",
        "t[5] = nil",
        "local afterLast = #t",
        "t[2] = nil",
        "local afterHoleOnly = #t",
        "t[4] = nil",
        "local afterHole = #t",
        "t[3] = nil",
        "return afterLast, afterHole, #t, afterHoleOnly",
    })
    testAssert.eq(afterLast, 4, "clearing the last entry shrinks by one")
    testAssert.eq(afterHoleOnly, 4, "a hole in the middle leaves the border")
    testAssert.eq(afterHole, 3, "clearing the last entry shrinks past the hole's neighbor")
    testAssert.eq(afterBoth, 1, "the border scans back past every trailing nil")
end

function M.negativeZeroIsTheKeyZero()
    local read, overwritten, count = run({
        "local t: {[number]: string} = {}",
        "t[0] = \"z\"",
        "local read = t[-0.0]",
        "t[-0.0] = \"w\"",
        "local count = 0",
        "for _ in pairs(t) do count = count + 1 end",
        "return read, t[0], count",
    })
    testAssert.eq(read, "z", "-0 reads the entry 0 wrote")
    testAssert.eq(overwritten, "w", "-0 writes the entry 0 holds")
    testAssert.eq(count, 1, "one entry, not two")
end

function M.floatBooleanAndObjectKeysAreTheirOwnIdentity()
    local half, big, yes, no, byTable, byOther, byFunction = run({
        "local t: {[any]: any} = {}",
        "local key: {integer} = {}",
        "local other: {integer} = {}",
        "local function f() return 1 end",
        "t[1.5] = \"half\"",
        "t[2 ^ 53] = \"big\"",
        "t[true] = \"yes\"",
        "t[false] = \"no\"",
        "t[key] = \"table\"",
        "t[f] = \"function\"",
        "return t[1.5] as string, t[2 ^ 53] as string, t[true] as string, t[false] as string, t[key] as string, t[other] as string, t[f] as string",
    })
    testAssert.eq(half, "half", "a fractional key")
    testAssert.eq(big, "big", "a whole float past the array part")
    testAssert.eq(yes, "yes", "true as a key")
    testAssert.eq(no, "no", "false as a key")
    testAssert.eq(byTable, "table", "a table key by identity")
    testAssert.eq(byOther, nil, "another table is another key")
    testAssert.eq(byFunction, "function", "a function key")
end

function M.int64KeysBeyondTheExactRangeAreKeys()
    local found, other, length = run({
        "local t: {[integer]: string} = {}",
        "local big: integer = 9007199254740993",
        "t[big] = \"boxed\"",
        "t[big + 1] = \"next\"",
        "return t[9007199254740993], t[big + 1], #t",
    })
    testAssert.eq(found, "boxed", "an integer a double cannot hold is a key")
    testAssert.eq(other, "next", "its neighbor is another key")
    testAssert.eq(length, 0, "neither is in the array part")
end

function M.stringKeysAreByContent()
    local long, built, longCount = run({
        "local m: {[string]: integer} = {}",
        "local long = string.rep(\"x\", 60)",
        "m[long] = 1",
        "m[\"a\" .. \"b\"] = 2",
        "m[string.rep(\"y\", 60)] = 3",
        "m[string.rep(\"x\", 60)] = 4",
        "local longCount = 0",
        "for _ in pairs(m) do longCount = longCount + 1 end",
        "return m[string.rep(\"x\", 60)], m.ab, longCount",
    })
    testAssert.eq(long, 4, "a long string built twice is one key")
    testAssert.eq(built, 2, "a concatenated short key reads by name")
    testAssert.eq(longCount, 3, "three distinct keys")
end

function M.structuralRecordsReadFreshStringsAndSlicesByContent()
    local named, fresh, sliced = run({
        "local record = {field = 37}",
        "local decode = assert(loadstring(\"return \\\"field\\\"\"))",
        "local key = decode() as string",
        "local slice = string.sub(\"__field__\", 3, 7)",
        "local dynamic: any = record",
        "return record.field as integer, dynamic[key] as integer, dynamic[slice] as integer",
    })
    testAssert.eq(named, 37, "the statically named field")
    testAssert.eq(fresh, 37, "a fresh uninterned string names the field")
    testAssert.eq(sliced, 37, "a slice names the same field")
end

function M.dynamicRecordKeysPreserveAbsentAndNilMetamethods()
    local own, absent, nilKey, calls = run({
        "local count = 0",
        "local record = {field = 37}",
        "local meta = {__index = function(t: any, key: any): string",
        "    count = count + 1",
        "    if key == nil then return \"nil-key\" end",
        "    return \"missing:\" .. tostring(key)",
        "end}",
        "local dynamic: any = setmetatable(record, meta)",
        "local function read(key: any): any return dynamic[key] end",
        "local own = read(\"field\")",
        "local absent = read(\"absent\")",
        "local nilKey = read(nil)",
        "return own as integer, absent as string, nilKey as string, count",
    })
    testAssert.eq(own, 37, "a present field bypasses __index")
    testAssert.eq(absent, "missing:absent", "an absent key reaches __index")
    testAssert.eq(nilKey, "nil-key", "nil remains a lookup operand")
    testAssert.eq(calls, 2, "one callback for each absent lookup")
end

function M.fieldStoresOnTablesKeepTheirPosition()
    local x, order = run({
        "local m: {[string]: any} = {}",
        "m.x = 1; m.y = 2; m.z = 3",
        "m.x = nil",
        "local gone = m.x",
        "m.x = 9",
        "local order: {string} = {}",
        "for k in pairs(m) do order[#order + 1] = k end",
        "return gone as string, table.concat(order, \",\")",
    })
    testAssert.eq(x, nil, "a cleared field reads nil")
    testAssert.eq(order, "x,y,z", "a cleared field written again keeps its first position")
end

function M.metatablesAnswerAbsentKeysOnly()
    local inherited, own, log, rawValue, viaIndexFn = run({
        "local base: {[string]: any} = {value = \"base\"}",
        "local written: {string} = {}",
        "local meta: {[string]: any} = {}",
        "meta.__index = base",
        "meta.__newindex = function(t: {[string]: any}, k: string, v: any) written[#written + 1] = k; rawset(t, k, v) end",
        "local obj: {[string]: any} = setmetatable({}, meta)",
        "obj.first = 1",
        "obj.first = 2",
        "obj[\"second\"] = 3",
        "local fn: {[string]: any} = setmetatable({}, {__index = function(t: {[string]: any}, k: string): string return \"computed:\" .. k end})",
        "return obj.value as string, obj.first as integer, table.concat(written, \",\"), rawget(obj, \"value\") as string, fn.anything as string",
    })
    testAssert.eq(inherited, "base", "__index as a table answers an absent key")
    testAssert.eq(own, 2, "a present key is stored raw")
    testAssert.eq(log, "first,second", "__newindex runs for absent keys only")
    testAssert.eq(rawValue, nil, "rawget sees through no metatable")
    testAssert.eq(viaIndexFn, "computed:anything", "__index as a function is called with the key")
end

function M.setContractReadsMembersThroughTheMetatable()
    local present, collision, saved, size, visited, savedKey, stopped, ordinary = run({
        "local record View is Set<string>",
        "    count: boolean",
        "end",
        "function View:__contains(element: string): boolean return element == \"member\" end",
        "function View:__len(): integer return 1 end",
        "function View:__pairs(): (function(any, any): ((string, true) | (nil)), string, nil)",
        "    local function step(name: any, previous: any): ((string, true) | (nil))",
        "        if previous ~= nil then return nil end",
        "        return name as string, true",
        "    end",
        "    return step, \"member\", nil",
        "end",
        "local function member<T>(set: Set<T>, element: T): boolean",
        "    return table.contains(set, element)",
        "end",
        "local view = View(count = true)",
        "local selected: Set<string> = view",
        "local seen: {string} = {}",
        "for key, value in pairs(selected) do",
        "    local present: true = value",
        "    if present then seen[#seen + 1] = key end",
        "end",
        "local contains = table.contains",
        "local savedPairs: any = pairs",
        "local iterator: any = savedPairs(view)",
        "local savedKey = iterator()",
        "local stop = iterator()",
        "local stopped = stop == nil and iterator() == nil",
        "local ordinary = \"\"",
        "for key, value in pairs({a = 1, b = 2}) do ordinary = ordinary .. key .. value end",
        "return member(view, \"member\"), table.contains(view, \"count\"), contains(view, \"member\"),",
        "    #selected, table.concat(seen, \",\"), savedKey, stopped, ordinary",
    })
    testAssert.eq(present, true)
    testAssert.eq(collision, false, "a record field is not a set element")
    testAssert.eq(saved, true, "membership also works when the function is saved")
    testAssert.eq(size, 1)
    testAssert.eq(visited, "member", "the iterator sees elements instead of record fields")
    testAssert.eq(savedKey, "member")
    testAssert.eq(stopped, true, "exhaustion does not restart the saved iterator")
    testAssert.eq(ordinary, "a1b2", "ordinary hash tables keep their iteration order")
end

function M.setMembershipUsesTheActualMetatable()
    local direct, saved, directKey, savedKey, directReceiver, savedReceiver = run({
        "local meta = {__metatable = false, __contains = function(_: any, key: any): boolean return key == \"x\" end}",
        "local subject: any = setmetatable({}, meta)",
        "local library: any = table",
        "local contains: any = library[\"contains\"]",
        "local raw: any = {x = true}",
        "local invalid: any = false",
        "local directReceiver = pcall(function() return table.contains(invalid, \"x\") end)",
        "local savedReceiver = pcall(function() return contains(invalid, \"x\") end)",
        "return table.contains(subject, \"x\"), contains(subject, \"x\"),",
        "    table.contains(raw, nil as any), contains(raw, nil), directReceiver, savedReceiver",
    })
    testAssert.eq(direct, true)
    testAssert.eq(saved, true)
    testAssert.eq(directKey, false)
    testAssert.eq(savedKey, false)
    testAssert.eq(directReceiver, false)
    testAssert.eq(savedReceiver, false)
end

function M.customHashSetsHandleCollisionsAndUseDefaultOperators()
    run({
        [[
local calls = 0
local function hash(key: string): integer
    calls += 1
    return #key % 2
end

local set = table.newhashset(hash, "aa", "bb", "c", "bb", "ddd")
assert(#set == 4 and calls == 5)
assert(table.contains(set, "aa") and table.contains(set, "bb"))
assert(table.contains(set, "c") and table.contains(set, "ddd"))
assert(not table.contains(set, "zz") and calls == 10)

local visited: {[string]: true} = {}
for key, value in pairs(set) do
    assert(value and visited[key] == nil)
    visited[key] = true
end
assert(visited.aa and visited.bb and visited.c and visited.ddd and calls == 10)

local builtin = table.createset("aa", "ee")
assert(getmetatable(builtin) == nil and #builtin == 2)
assert(rawget(builtin, "aa") == true and table.contains(builtin, "ee") and calls == 10)
local union: table.Set<string> = set | builtin
assert(union == table.createset("aa", "bb", "c", "ddd", "ee"))
assert((set & builtin) == table.createset("aa"))
assert((set - builtin) == table.createset("bb", "c", "ddd"))
assert((set ~ builtin) == table.createset("bb", "c", "ddd", "ee"))
assert(set < union and set <= union and set == (set | set))
    ]]
    })
end

function M.customHashSetsPreserveTheFirstRepresentativeOfEachKey()
    run({
        [[
local function collision(_: any): integer
    return -7
end

local a = table.createset("same")
local b = table.createset("same")
assert(a == b and not rawequal(a, b))
local new = table.newhashset
local set = new(collision, a, b, a, false, false, 1 / 1, 1, 0, -0.0)
assert(#set == 5)
assert(table.contains(set, a) and table.contains(set, b) and table.contains(set, false))
assert(not table.contains(set, table.createset("same")))
assert(table.contains(set, 1) and table.contains(set, 0))
local visited: {[any]: true} = {}
for key in pairs(set) do
    assert(visited[key] == nil)
    visited[key] = true
    if rawequal(key, 1) then
        assert(math.type(key) == "float")
    end
end
assert(visited[a] and visited[b] and visited[false] and visited[1] and visited[0])

local empty = new(collision)
assert(#empty == 0 and not table.contains(empty, a))
for _ in pairs(empty) do
    error("empty set yielded an element")
end
assert(not pcall(function(): nil
    new(collision, nil)
end))
assert(not pcall(function(): nil
    new(collision, 0 / 0)
end))
    ]]
    })
end

function M.nilAndNaNKeysAreErrorsAndReadNil()
    local nilOk, nilMessage, nanOk, nanMessage, readNaN = run({
        "local t: {[any]: any} = {}",
        "t[1] = \"one\"",
        "local nilKey: any = nil",
        "local nilOk, nilMessage = pcall(function() t[nilKey] = 1 end)",
        "local nan = 0 / 0",
        "local nanOk, nanMessage = pcall(function() t[nan] = 1 end)",
        "return nilOk, tostring(nilMessage), nanOk, tostring(nanMessage), t[nan]",
    })
    testAssert.eq(nilOk, false, "storing under nil raises")
    assert(nilMessage:find("nil", 1, true), "the nil message names nil: " .. nilMessage)
    testAssert.eq(nanOk, false, "storing under NaN raises")
    assert(nanMessage:find("NaN", 1, true), "the NaN message names NaN: " .. nanMessage)
    testAssert.eq(readNaN, nil, "reading under NaN is nil")
end

function M.storesDuringCollectionKeepTheirValues()
    local kept, hashKept = run({
        "local keep: {[integer]: {integer}} = {}",
        "local names: {[string]: {integer}} = {}",
        "for i = 1, 20000 do",
        "    local garbage: {integer} = {i, i + 1, i + 2}",
        "    if i % 7 == 0 then keep[#keep + 1] = garbage end",
        "    if i % 11 == 0 then names[\"n\" .. i] = garbage end",
        "end",
        "collectgarbage(\"collect\")",
        "collectgarbage(\"collect\")",
        "local kept = 0",
        "for i = 1, #keep do local entry = keep[i] as {integer}; if entry[1] == i * 7 and entry[3] == i * 7 + 2 then kept = kept + 1 end end",
        "local hashKept = 0",
        "for k, v in pairs(names) do if \"n\" .. v[1] == k then hashKept = hashKept + 1 end end",
        "return kept, hashKept",
    })
    testAssert.eq(kept, math.floor(20000 / 7), "every value stored while cycles ran survives")
    testAssert.eq(hashKept, math.floor(20000 / 11), "every hash entry stored while cycles ran survives")
end

function M.equalLongStringsShareAKeyAfterACollection()
    for _, padding in ipairs({0, 20}) do
        local read, stored, visits, removed = run({
            "local function make(): string return table.concat({(\"x\"):rep(60), \"key\"}, \"/\") end",
            "local first, second = make(), make()",
            "local m: {[string]: integer} = {}",
            "for i = 1, " .. padding .. " do m[\"pad\" .. i] = i end",
            "m[first] = 1",
            "m[first] = nil",
            "collectgarbage(\"collect\")",
            "m[second] = 2",
            "local read = m[first]",
            "m[first] = 3",
            "local stored = m[second]",
            "local visits = 0",
            "for _ in pairs(m) do visits = visits + 1; if visits > 100 then break end end",
            "m[second] = nil",
            "return read, stored, visits, m[first] == nil",
        })
        testAssert.eq(read, 2, "the first string finds what the second stored")
        testAssert.eq(stored, 3, "the second string finds what the first stored")
        testAssert.eq(visits, padding + 1, "a traversal visits the key once")
        testAssert.eq(removed, true, "removing it through one string removes it for both")
    end
end

function M.aTraversalGoesOnPastALongKeyRemovedAndCollected()
    for _, count in ipairs({6, 40}) do
        local visits, left = run({
            "local m: {[string]: integer} = {}",
            "for i = 1, " .. count .. " do m[(\"x\"):rep(60) .. i] = i end",
            "local visits = 0",
            "for k in pairs(m) do",
            "    visits = visits + 1",
            "    m[k] = nil",
            "    collectgarbage(\"collect\")",
            "end",
            "return visits, next(m) == nil",
        })
        testAssert.eq(visits, count, "every key is visited once")
        testAssert.eq(left, true, "none is left")
    end
end

return M
