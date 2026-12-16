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
        end
    )
    os.execute("rm -rf '" .. home .. "'")
end

return M
