-- What a check read (nupp.compiler.project.edges): a record holds in a later
-- session exactly while the module and everything it read are unchanged.
local testAssert = require("assert")
local incremental = require("nupp.compiler.project.incremental")
local edges = require("nupp.compiler.project.edges")
local fs = require("nupp.compiler.fs")

local M = {}

local SOURCES = {
    [
        "src/top.nupp"
    ] = "module top\nlocal middle = require(\"middle\")\nexport function run(): integer return middle.value() end\n",
    [
        "src/middle.nupp"
    ] = "module middle\nlocal leaf = require(\"leaf\")\nexport function value(): integer return leaf.one() + 1 end\n",
    ["src/leaf.nupp"] = "module leaf\nexport function one(): integer return 1 end\n",
    ["src/other.nupp"] = "module other\nexport function two(): integer return 2 end\n",
    [
        "src/ping.nupp"
    ] = "module ping\nlocal pong = require(\"pong\")\nexport function ping(): integer return pong.pong() end\n",
    [
        "src/pong.nupp"
    ] = "module pong\nlocal ping = require(\"ping\")\nexport function pong(): integer return 2 end\nexport function back(): integer return ping.ping() end\n",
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

function M.anEditMissesItsReadersAndNothingElse()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top", "other"})
        assert(fs.writeFile(root .. "/src/leaf.nupp", (SOURCES["src/leaf.nupp"]:gsub("return 1", "return 3"))))
        testAssert.eq(holds(root, records, "leaf"), false, "the edited module")
        testAssert.eq(holds(root, records, "middle"), false, "a module reading it")
        testAssert.eq(holds(root, records, "top"), false, "a module reading that one")
        testAssert.eq(holds(root, records, "other"), true, "a module reading none of them")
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

function M.aMissingRecordMissesItsReaders()
    fixture(function(root, records)
        checkAndKeep(root, records, {"top"})
        local leaf = root .. "/src/leaf.nupp"
        local file = records.directory .. "/records/" .. edges.contentDigest(leaf) .. ".buf"
        assert(os.remove(file), "leaf's record is a file of its own")
        testAssert.eq(holds(root, records, "top"), false)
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
