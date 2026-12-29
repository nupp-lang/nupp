local test = require("assert")
local sharedcache = require("nupp.core.sharedcache")
local selectioncache = require("nupp.core.selectioncache")
local coretarget = require("nupp.compiler.vm.coretarget")
local fs = require("nupp.compiler.fs")
local paths = require("tests.helpers.paths")
local withVariables = require("tests.helpers.variables").with
local M = {}

-- Windows names its sources by asking git directly, so that answer has to be
-- the one `scripts/shared-cache digest` gives everywhere else.
function M.test_git_digest_matches_the_shared_cache_script()
    local paths = {"scripts", "nupp.lua", "no-such-path"}
    local script = sharedcache.treeDigest(".", paths)
    test.eq(type(script), "string")
    test.eq(sharedcache.gitTreeDigest(".", paths), script)
end

function M.test_git_digest_of_nothing_is_absent()
    test.eq(sharedcache.gitTreeDigest(".", {"no-such-path"}), nil)
end

-- A selection's code is derived for one runtime's dispatch, so it answers only
-- a build for that runtime.
function M.test_a_selection_answers_only_for_the_runtime_it_was_derived_for()
    local home = os.tmpname()
    os.remove(home)
    assert(fs.mkdir(home))
    local parts = {"case", "mode", "0", "units"}
    local bytes = "\0\255\n\r\128\0"
    local selection = {
        programs = {{code = bytes, constants = {{kind = "string", value = bytes}}}},
        data = bytes,
        chunks = {{name = "chunk", bytes = bytes}},
        name = "case"
    }
    withVariables(
        {NUPP_CACHE_HOME = home, NUPP_CORE_SELF_BUILD_TARGET = false, NUPP_CORE_RUNTIME_FACTS = false},
        function()
            if not selectioncache.keep(paths.root, parts, selection, {version = 8}) then
                test.suite.skip("needs a compiler that can name itself")
            end
            local kept, extra = selectioncache.lookup(paths.root, parts)
            test.eq(kept.programs[1].code, bytes)
            test.eq(kept.programs[1].constants[1].value, bytes)
            test.eq(kept.data, bytes)
            test.eq(kept.chunks[1].bytes, bytes)
            test.eq(extra.version, 8)
            withVariables({NUPP_CORE_SELF_BUILD_TARGET = "1"}, function()
                test.eq(selectioncache.lookup(paths.root, parts), nil, "another runtime's dispatch misses")
            end)
            -- A runtime named only by where it is, as an installed one is.
            withVariables({NUPP_CORE_RUNTIME = home .. "/runtime"}, function()
                test.eq(selectioncache.lookup(paths.root, parts), nil, "a runtime without facts misses")
                assert(selectioncache.keep(paths.root, parts, {programs = {{code = "\1"}}}, {version = 9}))
                test.eq(selectioncache.lookup(paths.root, parts).programs[1].code, "\1")
            end)
            test.eq(selectioncache.lookup(paths.root, parts).programs[1].code, bytes, "each has its own")
        end
    )
    os.remove(home, true)
end

-- A selection names each library its program binds by where that library is.
function M.test_a_selection_answers_only_for_the_libraries_it_was_made_with()
    local home = os.tmpname()
    os.remove(home)
    assert(fs.mkdir(home))
    local parts = {"case", "mode", "0", "units"}
    withVariables({NUPP_CACHE_HOME = home, NUPP_ZLIB_LIBRARY = "/one/libz.dylib"}, function()
        if not selectioncache.keep(paths.root, parts, {programs = {{code = "\0"}}}, {version = 8}) then
            test.suite.skip("needs a compiler that can name itself")
        end
        withVariables({NUPP_ZLIB_LIBRARY = "/two/libz.dylib"}, function()
            test.eq(selectioncache.lookup(paths.root, parts), nil, "another zlib misses")
        end)
        withVariables({NUPP_ZSTD_LIBRARY = "/two/libzstd.dylib"}, function()
            test.eq(selectioncache.lookup(paths.root, parts), nil, "another zstd misses")
        end)
        withVariables({NUPP_TOOLCHAIN_DIR = home}, function()
            test.eq(selectioncache.lookup(paths.root, parts), nil, "libraries built elsewhere miss")
        end)
        test.eq(selectioncache.lookup(paths.root, parts).programs[1].code, "\0")
    end)
    os.remove(home, true)
end

-- One compiler makes typed code, untyped code or a release from the same case.
function M.test_a_selection_answers_only_for_the_kind_of_build_it_was_made_by()
    local home = os.tmpname()
    os.remove(home)
    assert(fs.mkdir(home))
    local parts = {"case", "mode", "0", "units"}
    withVariables({NUPP_CACHE_HOME = home, NUPP_CORE_TYPED = false, NUPP_CORE_RELEASE = false}, function()
        if not selectioncache.keep(paths.root, parts, {programs = {{code = "\0"}}}, {version = 8}) then
            test.suite.skip("needs a compiler that can name itself")
        end
        withVariables({NUPP_CORE_TYPED = "1"}, function()
            test.eq(selectioncache.lookup(paths.root, parts).programs[1].code, "\0", "1 asks for nothing more")
        end)
        withVariables({NUPP_CORE_TYPED = "0"}, function()
            test.eq(selectioncache.lookup(paths.root, parts), nil, "untyped code misses")
            assert(selectioncache.keep(paths.root, parts, {programs = {{code = "\1"}}}, {version = 8}))
            test.eq(selectioncache.lookup(paths.root, parts).programs[1].code, "\1")
        end)
        withVariables({NUPP_CORE_RELEASE = "1"}, function()
            test.eq(selectioncache.lookup(paths.root, parts), nil, "a release misses")
        end)
        test.eq(selectioncache.lookup(paths.root, parts).programs[1].code, "\0", "each has its own")
    end)
    os.remove(home, true)
end

-- A piece's key names its runtime as the derivation reads it: as it is when it
-- is asked for, not as it was when the process first asked.
function M.test_kept_pieces_follow_the_runtime_they_are_derived_for()
    local piecestore = require("nupp.core.piecestore")
    local home = os.tmpname()
    os.remove(home)
    assert(fs.writeFile(home .. "/other/catalog-facts", "another runtime's facts"))
    withVariables(
        {NUPP_CACHE_HOME = home, NUPP_CORE_SELF_BUILD_TARGET = false, NUPP_CORE_RUNTIME_FACTS = false},
        function()
            piecestore.remember(paths.root, "record", {made = "here"})
            local kept = piecestore.recall(paths.root, "record")
            if kept == nil then
                test.suite.skip("needs a compiler that can name itself")
            end
            withVariables({NUPP_CORE_RUNTIME = home .. "/other/runtime"}, function()
                test.eq(piecestore.recall(paths.root, "record"), nil, "another runtime's facts miss")
                piecestore.remember(paths.root, "record", {made = "there"})
                test.eq(piecestore.recall(paths.root, "record").made, "there")
            end)
            withVariables({NUPP_CORE_RUNTIME_FACTS = home .. "/other/catalog-facts"}, function()
                test.eq(piecestore.recall(paths.root, "record").made, "there", "the same facts by another name")
            end)
            test.eq(piecestore.recall(paths.root, "record").made, "here")
        end
    )
    os.remove(home, true)
end

function M.runtimeFactsStayFixedForEachOperation()
    local codec = require("nupp.compiler.project.nativeplaincodec")
    local digest = require("nupp.compiler.hash").sha256
    local opcode = require("nupp.compiler.vm.corebytecode").coreOnly().FrameGet
    local first = codec.encode({dispatch = {[opcode + 1] = "FrameGet"}, note = "a"})
    local second = codec.encode({dispatch = {[opcode + 1] = "Invalid"}, note = "bb"})
    test.eq(#first, #second)
    local file = os.tmpname()
    withVariables({NUPP_CORE_RUNTIME_FACTS = file, NUPP_CORE_SELF_BUILD_TARGET = false}, function()
        assert(fs.writeFile(file, first))
        local before = coretarget.capture()
        test.eq(coretarget.supports(before, "FrameGet", opcode), true)
        test.eq(coretarget.cacheInput(digest, before), digest(first))
        assert(fs.writeFile(file, first))
        test.eq(coretarget.capture(), before, "equal facts reuse the snapshot")

        assert(fs.writeFile(file, second))
        local after = coretarget.capture()
        test.eq(coretarget.supports(after, "FrameGet", opcode), false)
        test.eq(coretarget.cacheInput(digest, after), digest(second))
        test.eq(coretarget.supports(before, "FrameGet", opcode), true)
        test.eq(coretarget.cacheInput(digest, before), digest(first))

        assert(fs.writeFile(file, codec.encode({})))
        test.eq(coretarget.supports(coretarget.capture(), "FrameGet", opcode), false, "older facts have no dispatch")
        assert(os.remove(file))
        test.eq(coretarget.cacheInput(digest, coretarget.capture()), "no-facts")
        withVariables({NUPP_CORE_SELF_BUILD_TARGET = "1"}, function()
            local paired = coretarget.capture()
            test.eq(coretarget.supports(paired, "FrameGet", opcode), true)
            test.eq(coretarget.cacheInput(digest, paired), "paired")
        end)
    end)
end

function M.selectionsAndPieceRecordsReuseTheOperationTarget()
    local codec = require("nupp.compiler.project.nativeplaincodec")
    local piecestore = require("nupp.core.piecestore")
    local home = os.tmpname()
    os.remove(home)
    assert(fs.mkdir(home))
    local file = home .. "/catalog-facts"
    local parts = {"case", "mode", "0", "units"}
    withVariables(
        {NUPP_CACHE_HOME = home, NUPP_CORE_RUNTIME_FACTS = file, NUPP_CORE_SELF_BUILD_TARGET = false},
        function()
            assert(fs.writeFile(file, codec.encode({dispatch = {"K"}})))
            local before = coretarget.capture()
            if not selectioncache.keep(paths.root, parts, {name = "first", programs = {}}, {version = 8}, before) then
                test.suite.skip("needs a compiler that can name itself")
            end
            piecestore.remember(paths.root, "record", {name = "first"}, before)
            test.eq(selectioncache.lookup(paths.root, parts, coretarget.capture()).name, "first")
            test.eq(piecestore.recall(paths.root, "record", coretarget.capture()).name, "first")

            assert(fs.writeFile(file, codec.encode({dispatch = {"Invalid"}})))
            local after = coretarget.capture()
            test.eq(selectioncache.lookup(paths.root, parts, after), nil)
            test.eq(piecestore.recall(paths.root, "record", after), nil)
            assert(selectioncache.keep(paths.root, parts, {name = "second", programs = {}}, {version = 8}, after))
            piecestore.remember(paths.root, "record", {name = "second"}, after)
            test.eq(selectioncache.lookup(paths.root, parts, coretarget.capture()).name, "second")
            test.eq(piecestore.recall(paths.root, "record", coretarget.capture()).name, "second")
            test.eq(selectioncache.lookup(paths.root, parts, before).name, "first")
            test.eq(piecestore.recall(paths.root, "record", before).name, "first")
        end
    )
    os.remove(home, true)
end

return M
