-- Lua 5.5 behaviors a plain chunk keeps on every runtime: a goto that ends an
-- outer loop's iteration, table.pack and table.unpack, the environment a
-- chunk `load` was given, and the no values a function answering nil, or a
-- library function answering nothing, gives.
local test = require("assert")
local M = {}

local function three()
    return 1, 2, 3
end

function M.aGotoEndsTheIterationOfTheLoopWhoseBodyItsLabelEnds()
    local seen = {}
    for row = 1, 3 do
        local column = 0
        while true do
            column = column + 1
            if column > row then
                goto nextrow
            end
            seen[#seen + 1] = row .. ":" .. column
        end
        ::nextrow::
    end
    test.eq(table.concat(seen, " "), "1:1 2:1 2:2 3:1 3:2 3:3")

    local kept = {}
    for _, word in ipairs({"a", "", "b"}) do
        for _, letter in ipairs({"x", "y"}) do
            if word == "" then
                goto continue
            end
            if letter == "y" then
                goto inner
            end
            kept[#kept + 1] = word .. letter
            ::inner::
        end
        ::continue::
    end
    test.eq(table.concat(kept, " "), "ax bx")
end

function M.tablePackCountsItsValuesNilsIncluded()
    local packed = table.pack(1, nil, 3)
    test.eq(packed.n, 3)
    test.eq(packed[1], 1)
    test.eq(packed[2], nil)
    test.eq(packed[3], 3)
    test.eq(table.pack().n, 0)
    test.eq(table.pack(three()).n, 3)
    test.eq(table.pack(0, three())[4], 3)

    local function packs(...)
        return table.pack(...)
    end

    test.eq(packs(nil, nil).n, 2)
    local pack = table.pack
    test.eq(type(pack), "function")
    test.eq(pack("a", "b").n, 2)
    test.eq(select(2, pcall(table.pack, 7)).n, 1)
end

function M.tableUnpackGivesItsRange()
    test.eq(select("#", table.unpack({1, 2, 3})), 3)
    test.eq(select("#", table.unpack({1, nil, 3}, 1, 3)), 3)
    local b, c = table.unpack({1, 2, 3}, 2)
    test.eq(b, 2)
    test.eq(c, 3)
    test.eq(select("#", table.unpack({1, 2, 3}, 3, 2)), 0)
    local packed = table.pack(three())
    test.eq(select(3, table.unpack(packed, 1, packed.n)), 3)
end

-- A chunk `load` is given an environment reads and writes its globals there
-- and nowhere else, the standard libraries included: a template's sandbox is
-- such a table. The native core once read `io` and `os` taken as values
-- straight from the program.
-- A function that answers nothing gives a Lua caller no values, as a Lua
-- function with no return does: a Nupp function declared to answer nil is
-- one, whether it ends or returns bare.
function M.aFunctionAnsweringNilGivesNoValues()
    local function nothing()
    end

    test.eq(select("#", nothing()), 0)
    local buffer = require("bytes").Buffer.create("abc")
    local close = buffer.close
    test.eq(select("#", buffer:writer():close()), 0, "a Nupp method declared to answer nil")
    test.eq(select("#", close(buffer)), 0, "the same function as a value")
    test.eq(#{close(buffer)}, 0, "a table built from its results holds none")
end

-- So does a library function that answers nothing, last in a list.
function M.aLibraryFunctionAnsweringNothingGivesNoValues()
    local t = {}
    test.eq(select("#", table.insert(t, "a")), 0, "table.insert")
    test.eq(#{table.insert(t, "b")}, 0, "table.insert ending a table")
    test.eq(select("#", print()), 0, "print")
    test.eq(select("#", warn("@on")), 0, "warn")
    test.eq(#t, 2, "and each call still did its work")

    local function relay(...)
        return ...
    end

    test.eq(select("#", relay(table.insert(t, "c"))), 0, "a call given what it answers")
end

function M.aChunkGivenAnEnvironmentReadsAndWritesOnlyIt()
    local env = {marker = "env"}

    local function run(source)
        local chunk = assert(load(source, "=sandboxed", "t", env))

        return chunk()
    end

    test.eq(run("return marker"), "env")
    test.eq(run("return io"), nil, "io as a value")
    test.eq(run("return os"), nil, "os as a value")
    test.eq(run("return {io = io, os = os, print = print}").io, nil, "io in a table")
    test.eq(run("return io and io.open"), nil, "a library function through its table")
    test.eq(run("return (function() return os end)()"), nil, "a nested function's read")
    test.eq(run("local function f() return io end return f()"), nil, "a local function's read")
    test(not pcall(run, "return io.open(\"/etc/passwd\")"), "a library call")
    test(not pcall(run, "io.stdout:write(\"escaped\")"), "a method call")
    test(not pcall(run, "return os.getenv(\"HOME\")"), "a call of a library field")

    run("written = 1; io = \"shadowed\"")
    test.eq(env.written, 1, "a write lands in the environment")
    test.eq(rawget(_G, "written"), nil, "and not in the program's globals")
    test.eq(env.io, "shadowed")
    test.eq(type(io), "table", "the program's own io is untouched")
    test.eq(run("return io"), "shadowed", "a library name reads what was written")

    local wrote = nil
    env.io = {
        stdout = {
            write = function(self, text)
                wrote = text

                return self
            end
        }
    }
    run("io.stdout:write(\"through the environment\")")
    test.eq(wrote, "through the environment", "a method call reaches what the environment holds")

    -- `_ENV` is the environment itself, as Lua 5.5 names it. The Rust VM's
    -- chunks are not held to it here.
    if rawget(_G, "__nupp_load_image") == nil then
        test.eq(run("return _ENV"), env)
        test.eq(run("return _ENV.marker"), "env")
        test.eq(run("return (function() return _ENV.marker end)()"), "env")
        run("_ENV.viaenv = 2")
        test.eq(env.viaenv, 2)
    end

    -- With none given, a chunk's globals are the program's, the checked
    -- extensions of its libraries included.
    test.eq(assert(load("return io, os"))(), io)
    test.eq(select(2, assert(load("return io, os"))()), os)
    test.eq(assert(load("return table.Array"))(), table.Array)
end

return M
