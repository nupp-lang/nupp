-- The Avoozl skills' internal scripts (`graph`, `body`) at the commit
-- AGENTS.md pins, fetched once into build/avoozl/ and reused after.

local regex = require("regex")
local COMMITPATTERN = regex.compile([[pinned to commit `([A-Fa-f0-9]+)`]])
local PINNEDTAGPATTERN = regex.compile([=[pinned to tag `([^`]+)`[[:space:]]+\(commit[[:space:]]+`([A-Fa-f0-9]+)`\)]=])
local HEXPATTERN = regex.compile([[^[A-Fa-f0-9]+$]])
local HEADPATTERN = regex.compile([=[([A-Fa-f0-9]+)[[:space:]]*$]=])

local change = dofile("scripts/authorchecks/change.lua")
local M = {}

M.URL = "https://github.com/mtdowling/avoozl.git"

--- Return the fetch ref and expected commit. An unreleased revision
--- needs the full object ID because the checkout starts empty.
function M.pin(text)
    text = text or ""
    local commit = COMMITPATTERN:find(text)?.:get(1)
    if commit and #commit == 40 then
        return commit, commit
    end

    local found = PINNEDTAGPATTERN:find(text)

    return found?.:get(1), found?.:get(2)
end

--- The shell command that fetches `ref` into folder `dir` and prints the
--- commit it checked out. Git runs hooks with GIT_DIR naming the pushing
--- checkout, so the command drops git's location variables first: with
--- them set, `git -C dir` would fetch and check out into that checkout and
--- move its HEAD.
function M.fetchCommand(dir, ref)
    if #ref ~= 40 or not HEXPATTERN:test(ref) then
        ref = "refs/tags/" .. ref
    end
    local q = change.quote
    local git = "git -C " .. q(dir)

    return table.concat(
        {
            "unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_PREFIX",
            "rm -rf " .. q(dir) .. " && mkdir -p " .. q(dir),
            git .. " init -q",
            git .. " fetch -q --depth 1 " .. q(M.URL) .. " " .. q(ref),
            git .. " checkout -q FETCH_HEAD",
            git .. " rev-parse HEAD 2>&1",
        },
        " && "
    )
end

--- The folder holding `graph` and `body`, or nil and why not. A fetch that
--- fails or runs past the check's bound is a `not run`, never a failure of
--- the change.
function M.scripts(ctx)
    local ref, commit = M.pin(change.readFile("AGENTS.md"))
    if not ref then
        return nil, "AGENTS.md has no valid Avoozl pin"
    end
    local dir = "build/avoozl/" .. commit
    local scripts = dir .. "/skill/scripts/internal"
    if change.readFile(dir .. "/.fetched") then
        return scripts
    end
    local out, ok, stopped = ctx.run(M.fetchCommand(dir, ref))
    if stopped then
        return nil, "fetching Avoozl " .. ref .. " ran past the bound"
    elseif not ok then
        return nil, "cannot fetch Avoozl " .. ref .. ": " .. out:trimend()
    end
    local head = HEADPATTERN:find(out)?.:get(1) or ""
    if head:sub(1, #commit) ~= commit then
        return nil, ("Avoozl %s is %s, not the pinned %s"):format(ref, head:sub(1, 12), commit)
    end
    local marker = io.open(dir .. "/.fetched", "wb")
    if marker then
        marker:write(head, "\n")
        marker:close()
    end

    return scripts
end

return M
