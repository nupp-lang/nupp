local snapshot = require("nupp.snapshot")

local M = {}

function M.resourcesRestoreOnceWithAliasesAndCycles()
    local calls = 0
    local options = {
        resources = {
            {
                kind = "game.counter",
                capture = function(resource)
                    calls = calls + 1
                    return tostring(resource.count)
                end,
                restore = function(resource, descriptor)
                    resource.count = tonumber(descriptor)
                end,
            }
        }
    }
    local counter = {count = 42}
    snapshot.track(counter, "game.counter")
    local root = {counter, counter}
    rawset(root, "self", root)
    local bytes = snapshot.save(root, options)
    assert(calls == 1)
    local copy = snapshot.load(bytes, options)
    assert(copy.self == copy and copy[1] == copy[2])
    assert(copy[1] ~= counter and copy[1].count == 42)
    assert(not pcall(snapshot.loadData, bytes))
    assert(not pcall(snapshot.saveData, counter))
    snapshot.untrack(counter)
    assert(snapshot.loadData(snapshot.saveData(counter)).count == 42)
end

function M.restoreFailureDiscardsStagedResourcesInReverse()
    local discarded = {}
    local options = {
        resources = {
            {
                kind = "game.counter",
                capture = function(resource)
                    return resource.id
                end,
                restore = function(resource, descriptor)
                    resource.id = descriptor
                    if descriptor == "second" then
                        error("restore failed")
                    end
                end,
                discard = function(resource)
                    discarded[#discarded + 1] = resource.id
                end,
            }
        }
    }
    local first, second = {id = "first"}, {id = "second"}
    snapshot.track(first, "game.counter")
    snapshot.track(second, "game.counter")
    local encoded = snapshot.save({first, second}, options)
    local success, problem = pcall(snapshot.load, encoded, options)
    assert(not success and tostring(problem):find("restore failed", 1, true))
    assert(table.concat(discarded, ",") == "second,first")
end

function M.rejectedCandidateDiscardsItsResource()
    local released = false
    local options = {
        resources = {
            {
                kind = "game.counter",
                capture = function()
                    return "42"
                end,
                restore = function(resource, descriptor)
                    resource.count = tonumber(descriptor)
                end,
                discard = function(resource)
                    released = resource.count == 42
                end,
            }
        }
    }
    local counter = {}
    snapshot.track(counter, "game.counter")
    local bytes = snapshot.save(counter, options)
    assert(not pcall(snapshot.load, bytes))
    options.validate = function()
        error("candidate rejected")
    end
    local success, problem = pcall(snapshot.load, bytes, options)
    assert(not success and tostring(problem):find("candidate rejected", 1, true))
    assert(released)
end

return M
