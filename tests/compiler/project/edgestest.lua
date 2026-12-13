-- What a check read (nupp.compiler.project.edges): a record holds in a later
-- session exactly while the module and everything it read are unchanged.
local testAssert = require("assert")
local incremental = require("nupp.compiler.project.incremental")
local edges = require("nupp.compiler.project.edges")
local fs = require("nupp.compiler.fs")

local M = {}

local SOURCES = {
    ["src/top.nupp"] = "module top\nlocal middle = require('middle')\nexport function run(): integer return middle.value() end\n",
    ["src/middle.nupp"] = "module middle\nlocal leaf = require('leaf')\nexport function value(): integer return leaf.one() + 1 end\n",
    ["src/leaf.nupp"] = "module leaf\nexport function one(): integer return 1 end\n",
    ["src/other.nupp"] = "module other\nexport function two(): integer return 2 end\n",
    ["src/ping.nupp"] = "module ping\nlocal pong = require('pong')\nexport function ping(): integer return pong.pong() end\n",
    ["src/pong.nupp"] = "module pong\nlocal ping = require('ping')\nexport function pong(): integer return 2 end\nexport function back(): integer return ping.ping() end\n",
}

local function fixture(callback)
    local root = os.tmpname()
    os.remove(root)
    assert(fs.mkdir(root .. "/src"))
    for path, text in pairs(SOURCES) do
        assert(fs.writeFile(root .. "/" .. path, text))
    end
    root = fs.canonical(root)
    local records = {directory = root .. "/records", stamp = "test-stamp"}
    local ok, problem = pcall(callback, root, records)
    os.execute("rm -rf '" .. root .. "'")
    assert(ok, problem)
end

local function session(root)
    return incremental.new(root, {config = {include = {"src"}}, cacheDir = root .. "/cache", settleCycles = true})
end

-- Checks `names` in a session of their own and keeps every record it made.
local function checkAndKeep(root, records, names)
    local inc = session(root)
    for _, name in ipairs(names) do
        local result = inc.checkFile(root .. "/src/" .. name .. ".nupp")
        for _, diagnostic in ipairs(result.diags) do
            assert(diagnostic.severity ~= "error", name .. ": " .. tostring(diagnostic.msg))
        end
    end
    edges.keepChecked(records, inc, {})
end

-- Whether the kept record of `name` holds in a fresh session.
local function holds(root, records, name)
    local record = edges.lookup(records, root .. "/src/" .. name .. ".nupp")
    if record == nil then
        return nil
    end

    return (edges.holds(records, session(root), record))
end

function M.anUnchangedProjectHoldsWithoutACheck()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top"})
        local inc = session(root)
        local record = assert(edges.lookup(records, root .. "/src/top.nupp"), "top was recorded")
        testAssert.eq(record.modules.middle, root .. "/src/middle.nupp", "its read of middle is recorded")
        testAssert.eq(edges.holds(records, inc, record), true)
        testAssert.eq(inc.q.stats.checkModule or 0, 0, "deciding checked nothing")
    end)
end

function M.anInterfaceEditMissesItsReadersAndNothingElse()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top", "other"})
        assert(fs.writeFile(root .. "/src/leaf.nupp", SOURCES["src/leaf.nupp"] .. "export const extra = 1\n"))
        testAssert.eq(holds(root, records, "leaf"), false, "the edited module")
        testAssert.eq(holds(root, records, "middle"), false, "a module reading it")
        testAssert.eq(holds(root, records, "top"), true, "a module reading one whose interface held")
        testAssert.eq(holds(root, records, "other"), true, "a module reading none of them")
    end)
end

function M.aBodyEditKeepsItsReadersByTheirDigest()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top"})
        assert(fs.writeFile(root .. "/src/leaf.nupp", (SOURCES["src/leaf.nupp"]:gsub("return 1", "return 3"))))
        testAssert.eq(holds(root, records, "leaf"), false, "the edited module")
        local inc = session(root)
        local record = assert(edges.lookup(records, root .. "/src/middle.nupp"))
        testAssert.eq(edges.holds(records, inc, record), true, "its interface is the one middle read")
        testAssert.eq(inc.q.stats.checkModule, 1, "only the edited module was checked to say so")
        testAssert.eq(holds(root, records, "top"), true, "nor did anything top read change")
    end)
end

function M.anUnreadFileChangesNothing()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top"})
        assert(fs.writeFile(root .. "/src/other.nupp", "module other\nexport function two(): integer return 22 end\n"))
        assert(fs.writeFile(root .. "/src/extra.nupp", "module extra\nexport const three = 3\n"))
        testAssert.eq(holds(root, records, "top"), true)
    end)
end

function M.aModuleResolvingElsewhereMisses()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top"})
        assert(fs.mkdir(root .. "/src/leaf"))
        os.remove(root .. "/src/leaf.nupp")
        assert(fs.writeFile(root .. "/src/leaf/init.nupp", SOURCES["src/leaf.nupp"]))
        testAssert.eq(holds(root, records, "middle"), false, "leaf now resolves to another file")
    end)
end

function M.modulesThatReadEachOtherAreDecidedTogether()
    fixture(function(root, records)
        -- A check that read pong half done is not recorded; checking pong itself
        -- once the cycle has closed is.
        checkAndKeep(root, records, {"ping", "pong"})
        testAssert.eq(holds(root, records, "ping"), true, "an unchanged cycle holds")
        testAssert.eq(holds(root, records, "pong"), true)
        assert(fs.writeFile(root .. "/src/pong.nupp", (SOURCES["src/pong.nupp"]:gsub("return 2", "return 4"))))
        testAssert.eq(holds(root, records, "ping"), false, "an edit anywhere in the cycle misses all of it")
        testAssert.eq(holds(root, records, "pong"), false)
    end)
end

function M.aRecordUnderAnotherStampIsNotRead()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top"})
        local other = {directory = records.directory, stamp = "another-compiler"}
        testAssert.eq(edges.lookup(other, root .. "/src/top.nupp"), nil)
    end)
end

function M.aMissingRecordIsCheckedForItsReaders()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top"})
        local leaf = root .. "/src/leaf.nupp"
        local file = records.directory .. "/records/" .. edges.contentDigest(leaf) .. ".buf"
        assert(os.remove(file), "leaf's record is a file of its own")
        testAssert.eq(holds(root, records, "leaf"), nil, "leaf has no record")
        local inc = session(root)
        local record = assert(edges.lookup(records, root .. "/src/top.nupp"))
        testAssert.eq(edges.holds(records, inc, record), true, "leaf, checked, has the interface middle read")
        testAssert.eq(inc.q.stats.checkModule, 1, "leaf alone was checked")
    end)
end

-- A file the project index lists under no path the session checked it by (a
-- require in other letter case, where the file system ignores case) is named
-- as the session names it, so its record still carries its interface.
function M.aFileTheIndexDoesNotNameIsRecordedUnderTheSessionsName()
    fixture(function(root, records)
        local inc = session(root)
        local leaf = root .. "/src/leaf.nupp"
        inc.checkFile(leaf)
        local modules = {}
        for name, path in pairs(inc.projectIndex().modules) do
            if name ~= "leaf" then
                modules[name] = path
            end
        end
        local unlisted = setmetatable({projectIndex = function()
            return {modules = modules}
        end}, {__index = inc})
        local record = assert(edges.checkedRecord(unlisted, leaf))
        testAssert.eq(record.name, "leaf", "named by the session")
        assert(type(record.image) == "table" and type(record.interface) == "string", "with its interface")
    end)
end

-- The diagnostics of checking `name` in `inc` that are errors.
local function errorsOf(inc, root, name)
    local errors = {}
    for _, diagnostic in ipairs(inc.checkFile(root .. "/src/" .. name .. ".nupp").diags) do
        if diagnostic.severity == "error" then
            errors[#errors + 1] = tostring(diagnostic.msg)
        end
    end

    return table.concat(errors, "; ")
end

function M.aHoldingRecordInstallsItsInterfaceInsteadOfACheck()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top"})
        local inc = session(root)
        local restoring = edges.restorer(records, inc)
        restoring.settle(root .. "/src/top.nupp")
        testAssert.eq(restoring.installed(), 2, "middle and leaf are installed")
        testAssert.eq(inc.q.stats.checkModule or 0, 0, "installing checked nothing")
        testAssert.eq(errorsOf(inc, root, "top"), "")
        testAssert.eq(inc.q.stats.checkModule, 1, "top is checked against what was installed")
    end)
end

function M.aBodyEditIsCheckedAndItsReadersInstalled()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top"})
        assert(fs.writeFile(root .. "/src/leaf.nupp", (SOURCES["src/leaf.nupp"]:gsub("return 1", "return 3"))))
        local inc = session(root)
        local restoring = edges.restorer(records, inc)
        restoring.settle(root .. "/src/top.nupp")
        testAssert.eq(restoring.isInstalled("middle"), true, "middle read leaf's interface, which held")
        testAssert.eq(restoring.isInstalled("leaf"), false, "the edited module is checked")
        testAssert.eq(errorsOf(inc, root, "top"), "")
        testAssert.eq(inc.q.stats.checkModule, 2, "top and leaf, and nothing else, were checked")
    end)
end

function M.anInterfaceEditInstallsNothingThatReadIt()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top"})
        assert(fs.writeFile(root .. "/src/leaf.nupp", SOURCES["src/leaf.nupp"] .. "export const extra = 1\n"))
        local inc = session(root)
        local restoring = edges.restorer(records, inc)
        restoring.settle(root .. "/src/top.nupp")
        testAssert.eq(restoring.installed(), 0)
        testAssert.eq(errorsOf(inc, root, "top"), "")
    end)
end

-- Keeps middle's record with leaf's image in it: the record says middle's
-- interface is one it is not.
local function plantWrongImage(root, records, matching)
    local middle = assert(edges.lookup(records, root .. "/src/middle.nupp"))
    local leaf = assert(edges.lookup(records, root .. "/src/leaf.nupp"))
    middle.image = leaf.image
    if matching then
        middle.interface = leaf.interface
    end
    edges.keep(records, middle)
end

function M.aRecordWhoseImageIsNotItsInterfaceInstallsNothing()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top"})
        plantWrongImage(root, records, false)
        local inc = session(root)
        local restoring = edges.restorer(records, inc)
        restoring.settle(root .. "/src/top.nupp")
        testAssert.eq(restoring.isInstalled("middle"), false, "the planted image is refused")
        testAssert.eq(errorsOf(inc, root, "top"), "")
    end)
end

-- Keeps middle's record with middle's own image from after an interface edit:
-- the image decodes as middle, so only its digest says it is not the interface
-- the record vouches for.
function M.aRecordWhoseImageDigestDiffersInstallsNothing()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top"})
        local path = root .. "/src/middle.nupp"
        local kept = assert(edges.lookup(records, path))
        assert(fs.writeFile(path, SOURCES["src/middle.nupp"] .. "export const extra = 1\n"))
        checkAndKeep(root, records, {"middle"})
        local edited = assert(edges.lookup(records, path))
        assert(edited.interface ~= kept.interface, "the edit moved middle's interface")
        assert(fs.writeFile(path, SOURCES["src/middle.nupp"]))
        kept.image = edited.image
        edges.keep(records, kept)
        local inc = session(root)
        local restoring = edges.restorer(records, inc)
        restoring.settle(root .. "/src/top.nupp")
        testAssert.eq(restoring.isInstalled("leaf"), true, "leaf's record holds")
        testAssert.eq(restoring.isInstalled("middle"), false, "an image other than its interface is refused")
        testAssert.eq(errorsOf(inc, root, "top"), "")
    end)
end

-- A session told before each check (`beforeCheck`) installs what a check
-- reads however the check is asked for, not only through `checkFile`.
local function hookedSession(root, records)
    local inc = session(root)
    local restoring = edges.restorer(records, inc)
    inc.beforeCheck(restoring.enter)

    return inc, restoring
end

function M.aModuleReadOnlyThroughALuaModuleIsInstalled()
    fixture(function(root, records)
        local glue = root .. "/src/glue.lua"
        assert(fs.writeFile(glue, "local middle = require('middle')\nreturn { value = middle.value }\n"))
        local first = session(root)
        first.moduleDependencies(glue)
        edges.keepChecked(records, first, {})
        assert(edges.lookup(records, glue), "the Lua module's reads are recorded")
        local inc, restoring = hookedSession(root, records)
        testAssert.eq(table.concat(inc.moduleDependencies(glue), ","), "middle")
        testAssert.eq(restoring.isInstalled("middle"), true, "what it reads is installed")
        testAssert.eq(restoring.isInstalled("leaf"), true)
        testAssert.eq(inc.q.stats.checkModule, 1, "the Lua module alone is checked")
    end)
end

function M.aModuleWhoseFactsAreReadIsInstalled()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top"})
        local inc, restoring = hookedSession(root, records)
        inc.projectDependencyFingerprint("moduleCallGuarantees", "leaf\0one")
        testAssert.eq(restoring.isInstalled("leaf"), true, "the module the fact is of is installed")
        testAssert.eq(inc.q.stats.checkModule or 0, 0, "and not checked")
    end)
end

-- The compiler carries `nupp.vm.storagebinding` as a declaration that requires
-- `nupp.runtime.contracts`; in this project that module is the project's own.
function M.aCarriedDeclarationsProjectImportIsInstalled()
    fixture(function(root, records)
        assert(fs.mkdir(root .. "/src/nupp"))
        assert(fs.mkdir(root .. "/src/nupp/runtime"))
        assert(fs.writeFile(root .. "/src/nupp/runtime/contracts.nupp", "module nupp.runtime.contracts\nexport type CstorageProvider = {name: string}\n"))
        checkAndKeep(root, records, {"nupp/runtime/contracts"})
        assert(edges.lookup(records, root .. "/src/nupp/runtime/contracts.nupp"), "the project module is recorded")
        local inc, restoring = hookedSession(root, records)
        inc.projectDependencyFingerprint("moduleCallableFact", "nupp.vm.storagebinding\0allocbytes\0callableEffects")
        testAssert.eq(restoring.isInstalled("nupp.runtime.contracts"), true, "what the carried declaration requires is installed")
        testAssert.eq(inc.q.stats.checkModule or 0, 0, "loading the declaration checked no project module")
    end)
end

-- A `nupp check` session, or a parallel check worker, does not settle cycles:
-- pong, checked inside ping's cycle, keeps the check that read ping half done.
-- Its record is made from a check against the finished cycle, so a later
-- reader installs both rather than checking them again.
function M.aModuleCheckedInsideACycleIsRecordedWhereCyclesAreNotSettled()
    fixture(function(root, records)
        local reader = "module reader\nlocal ping = require('ping')\nexport function run(): integer return ping.ping() end\n"
        assert(fs.writeFile(root .. "/src/reader.nupp", reader))
        local inc = incremental.new(root, {config = {include = {"src"}}, cacheDir = root .. "/cache"})
        inc.checkFile(root .. "/src/reader.nupp")
        local pong = root .. "/src/pong.nupp"
        local memo = assert(inc.q.memo.checkModule[pong], "pong was checked under its own path")
        assert(memo.value.partial ~= nil, "pong was checked inside ping's cycle")
        local record = assert(edges.checkedRecord(inc, pong), "pong is recorded")
        testAssert.eq(record.name, "pong", "with its interface")
        edges.keepChecked(records, inc, {})
        assert(fs.writeFile(root .. "/src/reader.nupp", (reader:gsub("return ping.ping%(%)", "return ping.ping() + 0"))))
        local again, restoring = hookedSession(root, records)
        testAssert.eq(errorsOf(again, root, "reader"), "")
        testAssert.eq(restoring.isInstalled("ping"), true, "the cycle is installed")
        testAssert.eq(restoring.isInstalled("pong"), true)
        testAssert.eq(again.q.stats.checkModule, 1, "the reader alone is checked")
    end)
end

function M.verifyModeFailsOnAWrongImage()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top"})
        plantWrongImage(root, records, true)
        local restoring = edges.restorer(records, session(root), true)
        local ok, problem = pcall(restoring.settle, root .. "/src/top.nupp")
        testAssert.eq(ok, false, "verify mode refuses the planted record")
        assert(tostring(problem):find("compile cache verify", 1, true), tostring(problem))
        assert(tostring(problem):find(root .. "/src/middle.nupp", 1, true), "it names the module: " .. tostring(problem))
    end)
end

function M.pruningDropsTheRecordsOfRemovedModules()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top", "other"})
        os.remove(root .. "/src/other.nupp")
        edges.prune(records)
        testAssert.eq(edges.lookup(records, root .. "/src/other.nupp"), nil, "the removed module's record is gone")
        assert(edges.lookup(records, root .. "/src/top.nupp"), "a kept module's record stays")
    end)
end

-- Given the session, pruning opens only records of files its project does not
-- list, and still drops the one whose file is gone.
function M.pruningWithASessionDropsTheRecordsOfRemovedModules()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top", "other"})
        os.remove(root .. "/src/other.nupp")
        edges.prune(records, session(root))
        testAssert.eq(edges.lookup(records, root .. "/src/other.nupp"), nil, "the removed module's record is gone")
        assert(edges.lookup(records, root .. "/src/top.nupp"), "a listed module's record stays")
    end)
end

function M.pruningLeavesAnotherCompilersRecord()
    fixture(function(root, records)
        local other = {directory = records.directory, stamp = "another-compiler"}
        checkAndKeep(root, records, {"other"})
        checkAndKeep(root, other, {"other"})
        os.remove(root .. "/src/other.nupp")
        edges.prune(records)
        testAssert.eq(edges.lookup(records, root .. "/src/other.nupp"), nil, "this compiler's record is gone")
        assert(edges.lookup(other, root .. "/src/other.nupp"), "the other compiler's record stays")
    end)
end

return M
