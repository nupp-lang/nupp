-- A program `nupp __core-compiler` emits is rebuilt from the pieces it kept
-- (nupp.core.piecestore), and what it emits is what a cold build emits:
--
--   NUPP_RUNTIME=core bin/nupp run tests/core/guests/incremental.lua
--
-- The program is four modules staged under the guest project, beside a
-- fifth its checks read for a type that the program does not carry. It is
-- built cold by the parallel workers, then again unchanged, after an edit to
-- one module's body, and after an edit to another's exported interface. The
-- workers then rebuild the kept catalog after a second interface edit, after
-- an edit that moves the declaration in the module the program does not
-- carry, after one that changes that module's interface, and after one that
-- changes a callable fact its caller observed, and their cold
-- catalog after an edit that makes a module read another. Each rebuild must
-- reuse exactly the pieces its edit leaves standing -- every one, all but the
-- edited module, and all but the edited module and the modules that read its
-- interface -- and its bundle must be byte for byte the bundle of a build
-- that reuses no piece (NUPP_GUEST_PIECE_STORE=0) of the same sources.
--
-- The runtime's kernels are kept in the same store on the core, so the
-- unchanged rebuild also holds a bundle selected from kept kernels to the one
-- selected afresh. Every build pays the runtime's session; the first pays its
-- selection too, a few minutes on the VM and several more on the core.
local fs = require("nupp.compiler.fs")
local process = require("nupp.compiler.process")

local regex = require("regex")
local REUSEDPATTERN = regex.compile([[guest pieces: [^\n]* reused ([0-9]+) of ([0-9]+)]])
local LOWEREDPATTERN = regex.compile(
    [=[guest module workers: [^[:space:]]+ checked and lowered ([0-9]+) of ([0-9]+) modules]=]
)
local COUNTPATTERN = regex.compile(
    [[guest cold catalog: emitted ([0-9]+) modules with [^\n]* reusing ([0-9]+) kept pieces]]
)

local ROOT = fs.absolute(os.getenv("NUPP_COMPILER_ROOT") or ".")
local OUT = ROOT .. "/build/core-incremental"
-- Under the guest project's include, where the entry and what it requires
-- are found by their names.
local STAGE = ROOT .. "/build/core-guest-programs/source/incrementalcase"
local ENTRY = "build/core-guest-programs/source/incrementalcase/main"
local BUNDLE = "main.bundle"

local failures = 0

local function check(ok, what)
    print((ok and "ok    " or "FAIL  ") .. what)
    if not ok then
        failures = failures + 1
    end
end

local function say(line)
    io.stderr:write("  ", line, "\n")
end

local SHAPES = [[
module incrementalcase.shapes

export function area(width: integer, height: integer): integer
    return width * height
end
]]

local SHAPES_WIDER = [[
module incrementalcase.shapes

export function area(width: integer, height: integer): integer
    return width * height
end

export function perimeter(width: integer, height: integer): integer
    return 2 * (width + height)
end
]]

local COUNTS = [[
module incrementalcase.counts

export function total(limit: integer): integer
    local sum: integer = 0
    for index = 1, limit do
        sum = sum + index
    end

    return sum
end
]]

-- The same function, summing in the other order: what it answers and every
-- fact a caller's check reads of it stand.
local COUNTS_EDITED = [[
module incrementalcase.counts

export function total(limit: integer): integer
    local sum: integer = 0
    for index = 1, limit do
        sum = index + sum
    end

    return sum
end
]]

-- The same function, now able to raise: its answer stands, and a caller's
-- check observes a different callable fact of it.
local COUNTS_RAISING = [[
module incrementalcase.counts

export function total(limit: integer): integer
    local sum: integer = 0
    for index = 1, limit do
        sum = index + sum
        if sum < 0 then
            error("overflow")
        end
    end

    return sum
end
]]

local PLAN = [[
module incrementalcase.plan

local shapes = require("incrementalcase.shapes")
const {type Count} = require("incrementalcase.units")

export function floor(rooms: Count): integer
    return rooms * shapes.area(3, 4)
end
]]

-- The same plan, now reading the counts module as well.
local PLAN_COUNTING = [[
module incrementalcase.plan

local shapes = require("incrementalcase.shapes")
const {type Count} = require("incrementalcase.units")
local counts = require("incrementalcase.counts")

export function floor(rooms: Count): integer
    return rooms * shapes.area(3, 4) + counts.total(0)
end
]]

-- Read for its type alone, so the program does not carry it.
local UNITS = [[
module incrementalcase.units

export type Count = integer
]]

-- The same declaration a line further down.
local UNITS_MOVED = [[
module incrementalcase.units

-- A comment that moves the declaration.
export type Count = integer
]]

local UNITS_WIDER = [[
module incrementalcase.units

-- A comment that moves the declaration.
export type Count = integer

export type Length = integer
]]

local SHAPES_WIDEST = [[
module incrementalcase.shapes

export function area(width: integer, height: integer): integer
    return width * height
end

export function perimeter(width: integer, height: integer): integer
    return 2 * (width + height)
end

export function diagonal(width: integer, height: integer): integer
    return width * width + height * height
end
]]

local MAIN = [[
module incrementalcase.main

local counts = require("incrementalcase.counts")
local plan = require("incrementalcase.plan")

export const result = counts.total(10) + plan.floor(2)
]]

local function stage(name, text)
    assert(fs.writeFile(STAGE .. "/" .. name .. ".nupp", text), "cannot stage " .. name)
end

-- Builds the staged program into `directory` with `env` beside the store's;
-- answers its bundle, how many pieces it reused of how many, and for the
-- workers whether they rebuilt the kept catalog ("kept") or a cold one.
local function build(label, directory, env)
    -- The serial controls read the serial piece counts. A host may use
    -- parallel compiler builds by default. Only the worker cases opt in.
    local merged = {NUPP_CACHE_HOME = OUT .. "/store", NUPP_CORE_CATALOG = "1", NUPP_CORE_BUILD_JOBS = "1"}
    for name, value in pairs(env or {}) do
        merged[name] = value
    end
    local started = os.time()
    local status, output = process.capture({ROOT .. "/bin/nupp", "__core-compiler", directory, ENTRY}, {
        cwd = ROOT,
        env = merged,
    })
    assert(status == 0, label .. " did not build:\n" .. output:sub(-4000))
    local reusedmatch = REUSEDPATTERN:find(output)
    local reused, count = reusedmatch?.:get(1), reusedmatch?.:get(2)
    local path = nil
    if env and env.NUPP_CORE_BUILD_JOBS ~= nil then
        local loweredmatch = LOWEREDPATTERN:find(output)
        local lowered, carried = loweredmatch?.:get(1), loweredmatch?.:get(2)
        if lowered then
            path, reused, count = "kept", tonumber(carried) - tonumber(lowered), carried
        else
            path = "cold"
            local countmatch = COUNTPATTERN:find(output)
            count, reused = countmatch?.:get(1), countmatch?.:get(2)
        end
        assert(count, output)
    end
    say(
        (
            "%s: reused %s of %s in %ds%s"
        ):format(
            label,
            tostring(reused),
            tostring(count),
            os.time() - started,
            path and ", " .. path .. " catalog" or ""
        )
    )

    return assert(
        fs.readFile(directory .. "/" .. BUNDLE),
        label .. " wrote no bundle"
    ), tonumber(reused), tonumber(count), path
end

-- What a build that reuses nothing emits from the sources as staged now.
local function cold(label)
    local bundle = build(label .. ", cold", OUT .. "/cold-" .. label, {NUPP_GUEST_PIECE_STORE = "0"})
    return bundle
end

process.run({"rm", "-rf", OUT, STAGE})
assert(process.run({"mkdir", "-p", OUT, STAGE}) == 0, "cannot create " .. OUT)
stage("shapes", SHAPES)
stage("counts", COUNTS)
stage("plan", PLAN)
stage("units", UNITS)
stage("main", MAIN)

local first, reused, count = build("parallel first build", OUT .. "/first", {
    NUPP_CORE_BUILD_JOBS = "2",
    NUPP_CORE_DISCOVERY_PROBE = "emit"
})
check(reused == 0, "a build with an empty store reuses no piece")
local modules = count or 0
check(modules >= 4, "the program carries its four modules")

local again
again, reused = build("unchanged", OUT .. "/unchanged")
check(reused == modules, "an unchanged rebuild reuses every piece")
check(again == first, "an unchanged rebuild emits the same bundle")
check(first == cold("unchanged"), "the first build emits what a build reusing nothing emits")

stage("counts", COUNTS_EDITED)
local body
body, reused = build("body edit", OUT .. "/body")
check(reused == modules - 1, "a body edit recompiles only the edited module")
check(body ~= first, "the body edit changes the bundle")
check(body == cold("body"), "the body-edit rebuild emits what a cold build of it emits")

stage("shapes", SHAPES_WIDER)
local interface
interface, reused = build("interface edit", OUT .. "/interface")
check(reused == modules - 3, "an interface edit recompiles the module and the two that read it, one through the other")
check(interface == cold("interface"), "the interface-edit rebuild emits what a cold build of it emits")

stage("shapes", SHAPES_WIDEST)
local WORKERS = {NUPP_CORE_BUILD_JOBS = "2", NUPP_CORE_DISCOVERY_PROBE = "emit"}
local parallel, path
parallel, reused, _, path = build("parallel interface edit", OUT .. "/parallel-interface", WORKERS)
check(path == "kept", "the workers rebuild the kept catalog after an interface edit")
check(reused == modules - 3, "the workers check again and lower the edited module and the two that read it")
check(parallel == cold("parallel"), "the workers' interface-edit rebuild emits what a cold build of it emits")

stage("units", UNITS_MOVED)
local moved
moved, reused, _, path = build("moved declaration", OUT .. "/moved", WORKERS)
check(path == "kept", "the workers rebuild the kept catalog after a declaration moved")
check(reused == modules, "a moved declaration in a module the program does not carry lowers nothing")
check(moved == parallel, "a moved declaration in a module the program does not carry changes no byte")
check(moved == cold("moved"), "the moved-declaration rebuild emits what a cold build of it emits")

stage("units", UNITS_WIDER)
local wider
wider, reused, _, path = build("outside interface edit", OUT .. "/outside-interface", WORKERS)
check(path == "kept", "the workers rebuild the kept catalog after an interface edit it does not carry")
check(reused == modules - 2, "an interface edit the program does not carry lowers the two modules that read it")
check(wider == cold("outside"), "the outside interface-edit rebuild emits what a cold build of it emits")

stage("counts", COUNTS_RAISING)
local raising
raising, reused, _, path = build("callable fact edit", OUT .. "/callable-fact", WORKERS)
check(path == "kept", "the workers rebuild the kept catalog after a callable fact changed")
check(reused == modules - 2, "a changed callable fact lowers the module and the one that observed it")
check(raising == cold("raising"), "the callable-fact rebuild emits what a cold build of it emits")

stage("plan", PLAN_COUNTING)
local counting
counting, reused, _, path = build("new read", OUT .. "/new-read", WORKERS)
check(path == "cold", "a module that reads another sends the workers to a cold catalog")
-- The plan now calls a function that can raise, so its own callable facts
-- change for main, which calls it.
check(reused == modules - 2, "the cold catalog lowers the module that now reads another and its caller")
check(counting == cold("counting"), "the cold catalog's rebuild emits what a cold build of it emits")

process.run({"rm", "-rf", STAGE})
print(("%d failed"):format(failures))
os.exit(failures == 0 and 0 or 1)
