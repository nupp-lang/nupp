local test = require("assert")
local sharedcache = require("nupp.core.sharedcache")
local selectioncache = require("nupp.core.selectioncache")
local fs = require("nupp.compiler.fs")
local paths = require("helpers.paths")
local withVariables = require("helpers.variables").with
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
    local selection = {programs = {{codeHex = "00"}}, name = "case"}
    withVariables(
        {NUPP_CACHE_HOME = home, NUPP_CORE_SELF_BUILD_TARGET = false, NUPP_CORE_RUNTIME_FACTS = false},
        function()
            if not selectioncache.keep(paths.root, parts, selection, {version = 8}) then
                test.suite.skip("needs a compiler that can name itself")
            end
            local kept, extra = selectioncache.lookup(paths.root, parts)
            test.eq(kept.programs[1].codeHex, "00")
            test.eq(extra.version, 8)
            withVariables({NUPP_CORE_SELF_BUILD_TARGET = "1"}, function()
                test.eq(selectioncache.lookup(paths.root, parts), nil, "another runtime's dispatch misses")
            end)
            -- A runtime named only by where it is, as an installed one is.
            withVariables({NUPP_CORE_RUNTIME = home .. "/runtime"}, function()
                test.eq(selectioncache.lookup(paths.root, parts), nil, "a runtime without facts misses")
                assert(selectioncache.keep(paths.root, parts, {programs = {{codeHex = "01"}}}, {version = 9}))
                test.eq(selectioncache.lookup(paths.root, parts).programs[1].codeHex, "01")
            end)
            test.eq(selectioncache.lookup(paths.root, parts).programs[1].codeHex, "00", "each has its own")
        end
    )
    os.execute("rm -rf '" .. home .. "'")
end

-- A selection names each library its program binds by where that library is.
function M.test_a_selection_answers_only_for_the_libraries_it_was_made_with()
    local home = os.tmpname()
    os.remove(home)
    assert(fs.mkdir(home))
    local parts = {"case", "mode", "0", "units"}
    withVariables({NUPP_CACHE_HOME = home, NUPP_ZLIB_LIBRARY = "/one/libz.dylib"}, function()
        if not selectioncache.keep(paths.root, parts, {programs = {{codeHex = "00"}}}, {version = 8}) then
            test.suite.skip("needs a compiler that can name itself")
        end
        withVariables({NUPP_ZLIB_LIBRARY = "/two/libz.dylib"}, function()
            test.eq(selectioncache.lookup(paths.root, parts), nil, "another zlib misses")
        end)
        withVariables({NUPP_TOOLCHAIN_DIR = home}, function()
            test.eq(selectioncache.lookup(paths.root, parts), nil, "libraries built elsewhere miss")
        end)
        test.eq(selectioncache.lookup(paths.root, parts).programs[1].codeHex, "00")
    end)
    os.execute("rm -rf '" .. home .. "'")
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

function M.replacingRuntimeFactsRefreshesTheKeyAndDispatch()
    local target = require("nupp.compiler.vm.coretarget")
    local codec = require("nupp.compiler.project.nativeplaincodec")
    local digest = require("nupp.compiler.hash").sha256
    local path = os.tmpname()
    local before = codec.encode({dispatch = {"FrameGet"}})
    local after = codec.encode({dispatch = {"FrameSet"}})
    test.eq(#after, #before)
    withVariables({NUPP_CORE_RUNTIME_FACTS = path, NUPP_CORE_SELF_BUILD_TARGET = false}, function()
        assert(fs.writeFile(path, before))
        test.eq(target.cacheInput(digest), digest(before))
        test.eq(target.supports("FrameGet", 0), true)

        assert(fs.writeFile(path, after))
        test.eq(target.supports("FrameGet", 0), false)
        test.eq(target.supports("FrameSet", 0), true)
        test.eq(target.cacheInput(digest), digest(after))

        assert(os.remove(path))
        test.eq(target.cacheInput(digest), "no-facts")
    end)
end

return M
