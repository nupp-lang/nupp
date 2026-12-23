-- Source programs for the Nupp record and physical-field handlers. The native
-- contract tests additionally exercise wide slots and exact error paths.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local program = require("program")
local envMod = require("nupp.compiler.project.env")

local regex = require("regex")
local HEREPATTERN = regex.compile([=[(?s)^@(.*)[/\\]]=])
local HERE = assert(HEREPATTERN:find(debug.getinfo(1, "S").source)?.:get(1))
local env = envMod.new(HERE .. "/..")

-- Each case names its own module. A struct's native layout is keyed by its
-- module and declaration order for the life of the VM process, and a process
-- that runs two slices of this suite loads it twice, so a name counted from
-- the load would give a second struct the identity of a different first one.
local function run(case, source)
    local name = "native_records_" .. case
    local tree = parser.parse(source, name .. ".nupp")
    test.eq(#tree.errors, 0, "syntax errors")
    local diagnostics = check.check(tree, name .. ".nupp", env, {moduleName = name})
    test.eq(#diagnostics, 0, diagnostics[1] and diagnostics[1].msg or "check diagnostics")

    return program.run(tree, name)
end

local M = {}

function M.recordSlotsRetainValuesAcrossCollectionAndMethodCalls()
    local before, after, yes, no = run(
        "records",
        [[
local record Item
    value: number
    label: string
    function replace(self, value: number): nil
        collectgarbage()
        self.value = value
    end
end
local record Other value: number end
local item = Item(value = -0.0, label = 'retained')
local alias = item
local before = 1 / item.value
item:replace(17.5)
collectgarbage()
local erased: any = item
return before, alias.value, erased is Item, erased is Other
]]
    )
    test.eq(before, -math.huge)
    test.eq(after, 17.5)
    test.eq(yes, true)
    test.eq(no, false)
end

function M.physicalScalarAndWideFieldsKeepTheirExactValues()
    local small, unsigned, wide, flag, fractional = run(
        "scalars",
        [[
local struct Scalars
    small: int8
    unsigned: uint16
    wide: uint64
    flag: boolean
    fractional: float64
end
local value = Scalars(-127, 65535, 18446744073709551615ULL, true, -0.0)
value.small = -23
value.unsigned = 50000
value.wide = 9223372036854775809ULL
collectgarbage()
return value.small as integer, value.unsigned as integer,
    value.wide == 9223372036854775809ULL, value.flag, 1 / value.fractional
]]
    )
    test.eq(small, -23)
    test.eq(unsigned, 50000)
    test.eq(wide, true)
    test.eq(flag, true)
    test.eq(fractional, -math.huge)
end

function M.physicalFloatWritesReadBackThroughTypedFields()
    local first, second = run(
        "floats",
        [[
local struct Pair x: float32 y: float64 end
local value = Pair(1.25, -3.5)
local alias = value
value.x = 4.5
value.y = 9.25
collectgarbage()
return alias.x as number, alias.y
]]
    )
    test.eq(first, 4.5)
    test.eq(second, 9.25)
end

return M
