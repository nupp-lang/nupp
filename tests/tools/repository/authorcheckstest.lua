-- The author checks (scripts/author-checks.lua), called in process on
-- fixture changes: each check with a change that passes, one that fails, and
-- one whose problem is already on the base. No git, no process: a fixture
-- change reads its files from tables, and a fake context answers the
-- commands a check would run.

local test = require("assert")

local change = dofile("scripts/authorchecks/change.lua")
local size = dofile("scripts/authorchecks/size.lua")
local runner = dofile("scripts/authorchecks/runner.lua")
local text = dofile("scripts/authorchecks/text.lua")
local markdown = dofile("scripts/authorchecks/markdown.lua")
local duplicates = dofile("scripts/authorchecks/duplicates.lua")
local avoozl = dofile("scripts/authorchecks/avoozl.lua")
local json = dofile("scripts/authorchecks/json.lua")
local docexamples = dofile("scripts/authorchecks/docexamples.lua")
local uses = dofile("scripts/authorchecks/uses.lua")

local M = {}

-- A change from a head tree and a base tree, each a table of path to text,
-- with the diff between them worked out line by line: enough for fixtures,
-- whose edits are whole lines appended, dropped or replaced at one place.
local function fixture(base, head, renames)
    local files = {}
    local paths = {}
    for path in pairs(base) do
        paths[path] = true
    end
    for path in pairs(head) do
        paths[path] = true
    end
    local moved = {}
    for old, new in pairs(renames or {}) do
        moved[old], moved[new] = new, old
    end
    local sorted = {}
    for path in pairs(paths) do
        sorted[#sorted + 1] = path
    end
    table.sort(sorted)
    for _, path in ipairs(sorted) do
        local before, after = base[path], head[path]
        if moved[path] and after and not before then
            before = base[moved[path]]
        end
        if moved[path] and before and not after then
            -- The old side of a rename; its new side carries it.
        elseif before ~= after then
            local a = before and change.lines(before) or {}
            local b = after and change.lines(after) or {}
            local first = 1
            while first <= #a and first <= #b and a[first] == b[first] do
                first = first + 1
            end
            local lastA, lastB = #a, #b
            while lastA >= first and lastB >= first and a[lastA] == b[lastB] do
                lastA, lastB = lastA - 1, lastB - 1
            end
            local file = {
                path = after and path or nil,
                old = before and (moved[path] or path) or nil,
                status = (moved[path] and "R") or (not before and "A") or (not after and "D") or "M",
                added = {},
                removed = {},
            }
            for n = first, lastB do
                file.added[#file.added + 1] = {line = n, text = b[n]}
            end
            for n = first, lastA do
                file.removed[#file.removed + 1] = {line = n, at = lastB >= first and first or first - 1, text = a[n]}
            end
            files[#files + 1] = file
        end
    end
    local c = change.new(
        files,
        function(path)
            return head[path]
        end,
        function(path)
            return base[path]
        end
    )
    c.exists = function(path)
        if head[path] then
            return true
        end
        for name in pairs(head) do
            if name:sub(1, #path + 1) == path .. "/" then
                return true
            end
        end

        return false
    end
    c.specs = function()
        local out = {}
        for path in pairs(head) do
            if path:match("^specs/") then
                out[#out + 1] = path
            end
        end

        return out
    end
    c.mergeBase = "base"

    return c
end

-- A context that never runs out of time and answers commands from `answers`,
-- a list of {pattern, output, ok}; a command no pattern matches prints
-- nothing and succeeds.
local function context(answers)
    local ran = {}
    return {
        ran = ran,
        bound = 10,
        over = function()
            return false
        end,
        skip = function()
        end,
        run = function(cmd)
            ran[#ran + 1] = cmd
            for _, answer in ipairs(answers or {}) do
                if cmd:find(answer[1], 1, true) then
                    return answer[2], answer[3] ~= false, false
                end
            end

            return "", true, false
        end,
    }
end

local function rep(line, count)
    local out = {}
    for i = 1, count do
        out[i] = line .. i
    end

    return table.concat(out, "\n") .. "\n"
end

local function joined(found)
    return table.concat(found.problems or {}, "\n")
end

function M.aDiffNamesAddedAndRemovedLinesAtTheirOwnNumbers()
    local files = change.parse(
        table.concat(
            {
                "diff --git a/src/a.nupp b/src/a.nupp",
                "index 1..2 100644",
                "--- a/src/a.nupp",
                "+++ b/src/a.nupp",
                "@@ -3 +3,2 @@",
                "--- a comment the change removes",
                "+++ not a header",
                "+local two = 2",
                "diff --git a/old.md b/specs/new.md",
                "similarity index 90%",
                "rename from old.md",
                "rename to specs/new.md",
                "diff --git a/gone.lua b/gone.lua",
                "deleted file mode 100644",
                "--- a/gone.lua",
                "+++ /dev/null",
                "@@ -1 +0,0 @@",
                "-return 1",
                "diff --git a/new.lua b/new.lua",
                "new file mode 100644",
                "--- /dev/null",
                "+++ b/new.lua",
                "@@ -0,0 +1 @@",
                "+return 2",
            },
            "\n"
        )
    )
    test.eq(#files, 4)
    test.eq(files[1].removed[1].text, "-- a comment the change removes")
    test.eq(files[1].removed[1].line, 3)
    test.eq(files[1].removed[1].at, 3)
    test.eq(files[1].added[1].text, "++ not a header")
    test.eq(files[1].added[2].line, 4)
    test.eq(files[2].status, "R")
    test.eq(files[2].old, "old.md")
    test.eq(files[2].path, "specs/new.md")
    test.eq(files[3].status, "D")
    test.eq(files[3].path, nil)
    test.eq(files[4].status, "A")
    test.eq(files[4].old, nil)
end

function M.fileSizeWarnsPastOneThousandAndFailsAcrossTwoThousand()
    local c = fixture(
        {
            ["src/grown.nupp"] = rep("x", 990),
            ["src/crossed.nupp"] = rep("x", 1990),
            ["src/big.nupp"] = rep("x", 2500),
            ["tests/longtest.lua"] = rep("x", 10),
        },
        {
            ["src/grown.nupp"] = rep("x", 1010),
            ["src/crossed.nupp"] = rep("x", 2010),
            ["src/big.nupp"] = rep("x", 2510),
            ["src/added.lua"] = rep("x", 2100),
            ["tests/longtest.lua"] = rep("x", 3000),
            ["src/made.nupp"] = "-- Generated by a tool\n" .. rep("x", 3000),
        }
    )
    local found = size.check(c, context())
    test.eq(#found.problems, 2, joined(found))
    test(joined(found):find("src/crossed.nupp: 2010 lines (1990 on the base)", 1, true))
    test(joined(found):find("src/added.lua: 2100 lines (0 on the base)", 1, true))
    test.eq(#found.warnings, 2, table.concat(found.warnings, "\n"))
    test(found.warnings[1]:find("src/big.nupp", 1, true) and found.warnings[1]:find("already past", 1, true))
    test(found.warnings[2]:find("src/grown.nupp", 1, true))
end

function M.aCheckPastItsBoundIsNotRunAndNamesWhatItSkipped()
    local ticks = 0
    local clock = {
        now = function()
            return 0
        end,
        tick = function()
            ticks = ticks + 1
            return ticks
        end,
    }
    local rows = runner.run(
        {},
        {
            {
                name = "slow",
                bound = 2,
                check = function(_, ctx)
                    while not ctx.over() do
                    end
                    ctx.skip("the rest")
                    return {}
                end
            },
            {
                name = "found",
                bound = 2,
                check = function()
                    return {problems = {"broken"}, warnings = {"loose"}}
                end
            },
            {
                name = "raised",
                bound = 2,
                check = function()
                    error("boom")
                end
            },
            {
                name = "clean",
                bound = 2,
                check = function()
                    return {warnings = {"loose"}}
                end
            },
        },
        clock
    )
    test.eq(rows[1].result, "not run")
    test(rows[1].found.notes[1]:find("not reached: the rest", 1, true))
    test.eq(rows[2].result, "fail")
    test.eq(rows[3].result, "fail")
    test(rows[3].found.problems[1]:find("boom", 1, true))
    test.eq(rows[4].result, "warn")
    test(runner.failed(rows))
    local rendered = runner.render(rows)
    test(rendered:find("| slow | not run | 0.0 |", 1, true), rendered)
    test(rendered:find("- fail: broken", 1, true), rendered)
end

function M.headingAnchorsFollowGitHub()
    local anchors = markdown.anchors(
        change.lines(
            table.concat(
                {
                    "# Work-loop sessions",
                    "## Check the `spec`",
                    "## Check the `spec`",
                    "```",
                    "# not a heading",
                    "```",
                    '<a id="kept"></a>',
                },
                "\n"
            )
        )
    )
    test(anchors["work-loop-sessions"])
    test(anchors["check-the-spec"])
    test(anchors["check-the-spec-1"])
    test(not anchors["not-a-heading"])
    test(anchors.kept)
end

function M.anAddedLinkNamesAFileAndAHeadingThatExist()
    local docs = "# Guide\n\n## Running\n"
    local c = fixture({["docs/guide.md"] = docs, ["docs/old.md"] = "[broken](missing.md)\n"}, {
        ["docs/guide.md"] = docs,
        ["docs/old.md"] = "[broken](missing.md)\nmore\n",
        [
            "docs/new.md"
        ] = table.concat(
            {
                "[ok](guide.md#running)",
                "[no file](nothere.md)",
                "[no heading](guide.md#walking)",
                "[web](https://example.com/x.md)",
                "`[code](nothere.md)`",
            },
            "\n"
        ),
    })
    local found = text.links(c, context())
    test.eq(#found.problems, 2, joined(found))
    test(joined(found):find("docs/new.md:2: links nothere.md", 1, true))
    test(joined(found):find("docs/new.md:3: links guide.md#walking", 1, true))
end

function M.aLinkElsewhereToARemovedFileOrHeadingFails()
    local c = fixture(
        {
            ["docs/a.md"] = "# A\n\n## Kept\n\n## Dropped\n",
            ["docs/b.md"] = "see\n",
            ["docs/c.md"] = "[a](a.md#dropped) [k](a.md#kept) [b](b.md)\n",
        },
        {["docs/a.md"] = "# A\n\n## Kept\n", ["docs/c.md"] = "[a](a.md#dropped) [k](a.md#kept) [b](b.md)\n",}
    )
    local listing = "docs/c.md:1:[a](a.md#dropped) [k](a.md#kept) [b](b.md)\n"
    local found = text.links(c, context({{"git grep", listing}}))
    test.eq(#found.problems, 2, joined(found))
    test(joined(found):find("links a.md#dropped, a heading this change removes", 1, true))
    test(joined(found):find("links b.md, which this change removes", 1, true))

    -- An anchor already missing on the base is not this change's.
    c = fixture({["docs/a.md"] = "# A\n\none\ntwo\n", ["docs/c.md"] = "[a](a.md#never)\n"}, {
        ["docs/a.md"] = "# A\n\none\n",
        ["docs/c.md"] = "[a](a.md#never)\n",
    })
    found = text.links(c, context({{"git grep", "docs/c.md:1:[a](a.md#never)\n"}}))
    test.eq(#found.problems, 0, joined(found))
end

function M.aLineATickOrAMoveAddsAgainIsNotTheChangesOwn()
    local before = "- [ ] `t` The cache no longer holds [it](gone.md)\n  - Done.\n"
    local after = "- [x] `t` The cache no longer holds [it](gone.md)\n  - Done.\n"
    local c = fixture({["specs/todo/t/s.md"] = before}, {["specs/todo/t/s.md"] = after})
    test.eq(#change.own(c.files[1]), 0)
    test.eq(#text.history(c).problems, 0)
    test.eq(#text.links(c, context()).problems, 0)
    -- The same line, new, is the change's own.
    c = fixture({["specs/todo/t/s.md"] = "x\n"}, {["specs/todo/t/s.md"] = "x\n" .. after})
    test.eq(#text.history(c).problems, 1)
    test.eq(#text.links(c, context()).problems, 1)
end

function M.aTimedOutScanIsNotRunRatherThanAPass()
    local c = fixture({["docs/b.md"] = "x\n", ["docs/c.md"] = "see `docs/b.md`\n"}, {
        ["docs/c.md"] = "see `docs/b.md`\n"
    })
    local skipped = {}
    local ctx = context()
    ctx.run = function()
        return "", false, true
    end
    ctx.skip = function(what)
        skipped[#skipped + 1] = what
    end
    text.links(c, ctx)
    text.paths(c, ctx)
    test.eq(#skipped, 2, table.concat(skipped, ", "))
end

-- The bound is the process boundary itself, so this starts processes: a
-- command past its bound is stopped with the children it started.
function M.aCommandPastItsBoundIsKilledWithItsChildren()
    if package.config:sub(1, 1) == "\\" then
        test.suite.skip("the runner's bounds are POSIX process groups; CI runs the checks on Linux")
    end
    local started = os.time()
    local out, ok, stopped = runner.bounded("sleep 30; echo late", 1)
    test(stopped)
    test(not ok)
    test.eq(out:find("late", 1, true), nil)
    test(os.time() - started < 10)
    out, ok, stopped = runner.bounded("echo early", 5)
    test(ok and not stopped and out:find("early", 1, true))
end

function M.anExportsNameIsTheWordAfterItsKind()
    test.eq(change.exportName("export function draw(): nil"), "draw")
    test.eq(change.exportName("export sealed interface Shape"), "Shape")
    test.eq(change.exportName("export const LIMIT = 4"), "LIMIT")
    test.eq(change.exportName("local function x()"), nil)
    test.eq(change.moduleName("src/os/path.nupp"), "os.path")
    test.eq(change.moduleName("src/serde/init.nupp"), "serde")
end

function M.aBacktickedPathOnAnAddedLineExists()
    local c = fixture({["src/a.nupp"] = "x\n", ["scripts/old"] = "x\n"}, {
        ["src/a.nupp"] = "x\n",
        [
            "docs/x.md"
        ] = "Run `scripts/missing` and `src/a.nupp:3`, not `specs/todo/CATEGORY/NAME.md` or `src/*.nupp`.\n",
        ["specs/todo/t/s.md"] = "- [ ] `t` Add `src/planned.nupp`\n  - It exists.\n",
    })
    local found = text.paths(c, context())
    test.eq(#found.problems, 1, joined(found))
    test(joined(found):find("docs/x.md:1: names `scripts/missing`", 1, true))
end

function M.aPathTheChangeRemovesIsNamedNowhereButInTickedTasks()
    local spec = table.concat(
        {
            "- [x] `done` Delete `scripts/old`",
            "  - `scripts/old` is gone.",
            "- [ ] `open` Use `scripts/old`",
            "  - Done.",
        },
        "\n"
    )
    local c = fixture({["scripts/old"] = "x\n", ["specs/todo/t/s.md"] = spec}, {["specs/todo/t/s.md"] = spec})
    local listing = table.concat(
        {
            "specs/todo/t/s.md:1:- [x] `done` Delete `scripts/old`",
            "specs/todo/t/s.md:2:  - `scripts/old` is gone.",
            "specs/todo/t/s.md:3:- [ ] `open` Use `scripts/old`",
        },
        "\n"
    )
    local found = text.paths(c, context({{"git grep", listing}}))
    test.eq(#found.problems, 1, joined(found))
    test(joined(found):find("specs/todo/t/s.md:3: names `scripts/old`, which this change removes", 1, true))
end

function M.aRemovedExportStillNamedInTheDocsFails()
    local c = fixture(
        {
            [
                "src/widget.nupp"
            ] = "export function draw(): nil end\nexport function size(): integer return 1 end\nlocal x = 1\n",
        },
        {["src/widget.nupp"] = "export function size(): integer return 2 end\nlocal x = 1\n",}
    )
    local removed = text.removedExports(c)
    test.eq(#removed, 1)
    test.eq(removed[1].name, "draw")
    test.eq(removed[1].module, "widget")
    local ctx = context({
        {"widget.draw", "docs/w.md:4:Call `widget.draw()` to paint.\ndocs/w.md:9:widget.draw in prose\n"}
    })
    local found = text.exportsInDocs(c, ctx)
    test.eq(#found.problems, 1, joined(found))
    test(joined(found):find("docs/w.md:4: names `widget.draw`", 1, true))
end

function M.anAddedSpecLineHoldsNoHistoryNote()
    local c = fixture({["specs/todo/t/s.md"] = "This was Superseded long ago.\n"}, {
        [
            "specs/todo/t/s.md"
        ] = table.concat(
            {
                "This was Superseded long ago.",
                "The cache no longer holds it.",
                'The lint refuses "Amended" and `no longer`.',
            },
            "\n"
        ),
        ["docs/history.md"] = "Amended in 2025.\n",
    })
    local found = text.history(c)
    test.eq(#found.problems, 1, joined(found))
    test(joined(found):find("specs/todo/t/s.md:2:", 1, true))
end

local SPEC = table.concat(
    {
        "# S",
        "",
        "<!-- task-graph -->",
        "graph",
        "<!-- /task-graph -->",
        "",
        "## Tasks",
        "",
        "- [ ] `p` Phase (**PHASE**)",
        "  - [x] `a` Do a",
        "    - A works.",
        "  - [ ] `b` Do b",
        "    - B works.",
    },
    "\n"
)

function M.aTickedTaskKeepsItsLinesAndMayMove()
    local reworded = SPEC:gsub("A works%.", "A works better.")
    local c = fixture({["specs/todo/t/s.md"] = SPEC}, {["specs/todo/t/s.md"] = reworded})
    local found = text.ticked(c, context())
    test.eq(#found.problems, 1, joined(found))
    test(joined(found):find("changes ticked task `a`", 1, true))

    local unticked = SPEC:gsub("%[x%] `a`", "[ ] `a`")
    found = text.ticked(fixture({["specs/todo/t/s.md"] = SPEC}, {["specs/todo/t/s.md"] = unticked}), context())
    test.eq(#found.problems, 1, joined(found))

    local done = SPEC:gsub("%[ %] `b`", "[x] `b`")
    c = fixture({["specs/todo/t/s.md"] = SPEC}, {["specs/done/t/s.md"] = done}, {
        ["specs/todo/t/s.md"] = "specs/done/t/s.md"
    })
    found = text.ticked(c, context())
    test.eq(#found.problems, 0, joined(found))
end

function M.aDeletedSpecTakesItsTickedTasksWithIt()
    local c = fixture({["specs/todo/t/s.md"] = SPEC}, {})
    test.eq(#text.ticked(c, context()).problems, 0)

    local dropped = SPEC:gsub("  %- %[x%] `a` Do a\n    %- A works%.\n", "")
    local found = text.ticked(fixture({["specs/todo/t/s.md"] = SPEC}, {["specs/todo/t/s.md"] = dropped}), context())
    test.eq(#found.problems, 1, joined(found))
    test(joined(found):find("removes ticked task `a`", 1, true))
end

function M.aTickedTaskDropsItsWaitOnlyOnADeletedSpec()
    local waiting = SPEC:gsub("    %- A works%.", "    - Depends on spec: `gate`\n%0")
    local base = {["specs/todo/t/s.md"] = waiting, ["specs/todo/g/gate.md"] = "# Gate"}
    local found = text.ticked(fixture(base, {["specs/todo/t/s.md"] = SPEC}), context())
    test.eq(#found.problems, 0, joined(found))

    -- The spec is still there: unchanged, moved, or deleted at one path
    -- and added at another, as git shows a move it can't pair.
    for _, case in ipairs({
        {gate = "specs/todo/g/gate.md"},
        {gate = "specs/done/g/gate.md", renames = {["specs/todo/g/gate.md"] = "specs/done/g/gate.md"}},
        {gate = "specs/done/g/gate.md"},
    }) do
        local head = {["specs/todo/t/s.md"] = SPEC, [case.gate] = "# Gate"}
        found = text.ticked(fixture(base, head, case.renames), context())
        test.eq(#found.problems, 1, joined(found))
    end

    local reworded = SPEC:gsub("A works%.", "A works better.")
    found = text.ticked(fixture(base, {["specs/todo/t/s.md"] = reworded}), context())
    test.eq(#found.problems, 1, joined(found))
end

function M.aPhasePrChangesItsSpecOnlyByTicks()
    local ticked = SPEC:gsub("%[ %] `b`", "[x] `b`"):gsub("\ngraph\n", "\ngraph two\n")
    local c = fixture({["specs/todo/t/s.md"] = SPEC}, {["specs/todo/t/s.md"] = ticked})
    c.body = "<!-- spec-phase:specs/todo/t/s.md phase:p -->"
    test.eq(#text.ticked(c, context()).problems, 0)

    local edited = ticked:gsub("B works%.", "B works, and has a Door: bullet.")
    c = fixture({["specs/todo/t/s.md"] = SPEC}, {["specs/todo/t/s.md"] = edited})
    c.body = "<!-- spec-phase:specs/todo/t/s.md phase:p -->"
    local found = text.ticked(c, context())
    test.eq(#found.problems, 1, joined(found))
    test(joined(found):find("only by ticks", 1, true))
end

function M.provisioningKeepsTheCheckTimeAvailable()
    local second = 0

    local function now()
        return second
    end

    local saved = runner.bounded
    runner.bounded = function(command, seconds)
        if command == "setup" then
            test.eq(seconds, 45)
            second = second + 15
        else
            test.eq(seconds, 8)
        end

        return "", true, false
    end
    local ok, rows = pcall(
        runner.run,
        {},
        {
            {
                name = "archive",
                bound = 10,
                check = function(_, ctx)
                    second = second + 2
                    local _, prepared = ctx.provision("setup", 45)
                    test(prepared)
                    test(not ctx.over())
                    local _, checked = ctx.run("check")
                    test(checked)

                    return {}
                end,
            }
        },
        {now = now, tick = now}
    )
    runner.bounded = saved
    assert(ok, rows)
    test.eq(rows[1].result, "pass", table.concat(rows[1].found.problems or {}, "\n"))
    test.eq(rows[1].seconds, 17)
end

function M.aSpecArchivePreservesParsedLinkDestinations()
    local old, done = "specs/todo/t/s.md", "specs/done/t/s.md"
    local inbound = "specs/done/r/reader.md"
    local base, head, reports = {}, {}, {}

    local function spec(slug, target, isLink, title)
        local address = "[spec](" .. target .. (title and ' "' .. title .. '"' or "") .. ")"
        local line = "    - See " .. (isLink and address or "`" .. address .. "`")
        local source = "- [x] `" .. slug .. "` Complete\n" .. line
        local first, last = line:find(address, 1, true)
        reports[source] = isLink
            and ('<link sourcepos="2:%d-2:%d" destination="%s" title="%s">'):format(first, last, target, title or "")
            or ""

        return source
    end

    local function check()
        local c = fixture(base, head, {[old] = done})
        c.body = "<!-- spec-phase:" .. old .. " phase:p -->"
        local ctx = context()
        ctx.provision = function(command, bound)
            test.eq(command, "sh scripts/toolchain cmark")
            test.eq(bound, 45)
            return "/mock-cmark", true
        end
        ctx.run = function(command)
            local path = assert(command:match("'([^']+)'$"))
            local source = assert(change.readFile(path))

            return assert(reports[source], source), true
        end

        return text.ticked(c, ctx)
    end

    base[old] = spec("a", "neighbor.md#tasks", true, "Details")
    head[done] = spec("a", "../../todo/t/neighbor.md#tasks", true, "Details")
    base[inbound] = spec("b", "../../todo/t/s.md#tasks", true)
    head[inbound] = spec("b", "../t/s.md#tasks", true)
    test.eq(#check().problems, 0)

    head[inbound] = spec("b", "../t/s.md#different", true)
    test(joined(check()):find("changes ticked task `b`", 1, true))

    head[done] = spec("a", "../../todo/t/ignored.md?foo/../neighbor.md#tasks", true, "Details")
    test(joined(check()):find("changes ticked task `a`", 1, true))

    base[inbound] = spec("b", "../../todo/t/s.md#tasks", false)
    head[inbound] = spec("b", "../t/s.md#tasks", false)
    test(joined(check()):find("changes ticked task `b`", 1, true))
end

local function withScripts(fn)
    local saved = text.avoozl.scripts
    text.avoozl.scripts = function()
        return "AVOOZL"
    end
    local ok, problem = pcall(fn)
    text.avoozl.scripts = saved
    assert(ok, problem)
end

function M.graphFailsOnlyARefusalTheBaseDidNotHave()
    withScripts(function()
        local c = fixture({["specs/todo/t/old.md"] = "old\n"}, {
            ["specs/todo/t/new.md"] = "new\n",
            ["specs/todo/t/old.md"] = "old edited\n",
        })
        local ctx = context({
            {"old.md' base", "", false},
            {"new.md", "specs/todo/t/new.md:1: no tasks", false},
            {"old.md", "specs/todo/t/old.md:1: no tasks", false},
        })
        local found = text.graph(c, ctx)
        test.eq(#found.problems, 1, joined(found))
        test(joined(found):find("new.md:1: no tasks", 1, true))
        test.eq(#found.notes, 1)
        test(found.notes[1]:find("old.md:1: no tasks", 1, true))
    end)
    local none = text.graph(fixture({}, {["docs/x.md"] = "x\n"}), context())
    test.eq(#(none.problems or {}), 0)
end

function M.aPrBodyCarriesItsSpecSectionOrPhaseChecklist()
    test.eq(text.body(fixture({}, {}), context()).notRun, "no PR body; CI checks it")
    withScripts(function()
        local c = fixture({}, {["specs/todo/t/s.md"] = SPEC})
        c.body = "Adds s.\n\n<!-- task-graph -->\nold\n<!-- /task-graph -->\n"
        local fresh = "Adds s.\n\n<!-- task-graph -->\nnew\n<!-- /task-graph -->\n"
        local found = text.body(c, context({{"--spec", fresh}}))
        test.eq(#found.problems, 1, joined(found))
        test(joined(found):find("task graph section is stale", 1, true))
        c.body = fresh .. "\n<!-- code-agent -->\n"
        test.eq(#text.body(c, context({{"--spec", fresh}})).problems, 0)

        c = fixture({}, {["specs/todo/t/s.md"] = SPEC})
        c.body = "Spec.\n\n## Tasks\n\n- [ ] `b` Do b\n\n## Graph\n\n<!-- spec-phase:specs/todo/t/s.md phase:p -->"
        test.eq(#text.body(c, context({{"AVOOZL/body", c.body}})).problems, 0)
        found = text.body(c, context({{"AVOOZL/body", (c.body:gsub("%[ %]", "[x]"))}}))
        test.eq(#found.problems, 1, joined(found))
    end)
end

function M.onePrChecksEveryPhaseWithItsOwnHeading()
    withScripts(function()
        local spec = "specs/todo/t/s.md"
        local done = "specs/done/t/s.md"
        local c = fixture({[spec] = SPEC}, {[done] = SPEC})
        local tasks = "### `p`\n\n- [x] `a` Do a\n\n### `q`\n\n- [x] `b` Do b"
        local generated = "Spec.\n\n## Tasks\n\n" .. tasks .. "\n\n## Graph\n"

        local function check(list, expected, ok)
            c.body = "Summary.\n\n## Tasks\n\n"
                .. list
                .. "\n\n## Fixes\n\nRelated fix.\n\n"
                .. "<!-- spec-phase:"
                .. spec
                .. " phase:p,q -->"
            local ctx = context({{"'AVOOZL/body' nupp-lang/nupp main '" .. spec .. "' 'p,q'", expected, ok}})

            return text.body(c, ctx).problems
        end

        test.eq(#check(tasks, generated), 0)
        test.eq(#check(tasks:gsub("\n\n### `q`.*", ""), generated), 1)
        test.eq(#check(tasks:gsub("%[x%] `b`", "[ ] `b`"), generated), 1)
        test.eq(#check(tasks:gsub("`q`", "`p`"), generated), 1)
        test.eq(#check(tasks, "unknown phase", false), 1)
    end)
end

function M.aDuplicateGroupWarnsWhenItTouchesAnAddedLine()
    local c = fixture({["src/a/x.nupp"] = rep("x", 20)}, {
        ["src/a/x.nupp"] = rep("x", 20) .. "y\n",
        ["src/a/y.nupp"] = "z\n"
    })
    local inputs, changed = duplicates.inputs(c, function()
        return {"src/a/x.nupp", "src/a/y.nupp", "src/a/z.nupp", "src/a/t.lua"}
    end)
    test.eq(table.concat(inputs, " "), "src/a/x.nupp src/a/y.nupp src/a/z.nupp")
    test.eq(table.concat(changed, " "), "src/a/x.nupp src/a/y.nupp")
    local report = json.decode(
        [[{"groups": [
        {"tokenCount": 90, "occurrences": [
            {"file": "/root/src/a/x.nupp", "range": {"start": {"line": 18}, "end": {"line": 21}}},
            {"file": "/root/src/a/z.nupp", "range": {"start": {"line": 1}, "end": {"line": 4}}}]},
        {"tokenCount": 80, "occurrences": [
            {"file": "/root/src/a/x.nupp", "range": {"start": {"line": 1}, "end": {"line": 5}}},
            {"file": "/root/src/a/z.nupp", "range": {"start": {"line": 9}, "end": {"line": 13}}}]}
    ], "complete": true, "ok": true, "empty": null}]]
    )
    local warnings = duplicates.added(c, report, "/root")
    test.eq(#warnings, 1, table.concat(warnings, "\n"))
    test.eq(warnings[1], "90 tokens repeated at src/a/x.nupp:18, src/a/z.nupp:1")
end

local doors = dofile("scripts/authorchecks/doors.lua")
local strength = dofile("scripts/authorchecks/strength.lua")

local SCHEMA = table.concat(
    {
        "local REPORT_SCHEMA = {",
        '    type = "object",',
        "    properties = {",
        '        ok = {type = "boolean"},',
        "    },",
        "}",
        "local other = 1",
    },
    "\n"
)

function M.eachPublicSurfaceAChangeTouchesIsFlaggedByName()
    local c = fixture(
        {
            ["src/nupp/compiler/vm/corebytecode.nupp"] = "    DataGet = 244,\n",
            ["src/nupp/compiler/vm/corelibrary.nupp"] = '{name = "SNAP", id = 9, call = "x"},\n',
            ["src/nupp/tools/run.nupp"] = 'local a = os.getenv("NUPP_OLD")\nlocal b = os.getenv("NUPP_MOVED")\n',
            ["src/nupp/tools/other.nupp"] = "local c = 1\n",
            ["src/os/path.nupp"] = "export function join(): string return '' end\n",
            ["src/nupp/tools/cli/duplicates.nupp"] = SCHEMA,
            ["src/nupp/tools/cli/plain.nupp"] = SCHEMA,
            ["bin/old-tool"] = "x\n",
            ["scripts/internal-tool"] = "x\n",
            ["scripts/documented-tool"] = "x\n",
            ["tests/tools/envtest.lua"] = "x\n",
        },
        {
            ["src/nupp/compiler/vm/corebytecode.nupp"] = "    DataGet = 244,\n    DataSet = 245,\n",
            ["src/nupp/compiler/vm/corelibrary.nupp"] = '{name = "SNAP", id = 10, call = "x"},\n',
            ["src/nupp/tools/run.nupp"] = 'local a = os.getenv("NUPP_NEW")\n',
            ["src/nupp/tools/other.nupp"] = 'local c = os.getenv("NUPP_MOVED")\n',
            ["src/os/path.nupp"] = "export function join(): string return '' end\nexport function split(): nil end\n",
            ["src/nupp/tools/cli/duplicates.nupp"] = SCHEMA:gsub('ok = {type = "boolean"},', 'ok = {type = "string"},'),
            ["src/nupp/tools/cli/plain.nupp"] = SCHEMA:gsub("local other = 1", "local other = 2"),
            ["tests/tools/envtest.lua"] = 'os.getenv("NUPP_TEST_ONLY")\n',
        }
    )
    local found = doors.find(
        c,
        function()
            return false
        end,
        function(path)
            return path == "scripts/documented-tool"
        end
    )
    local said = {}
    for _, entry in ipairs(found) do
        said[#said + 1] = entry.kind .. " " .. entry.name
    end
    test.eq(
        table.concat(said, "\n"),
        table.concat(
            {
                "call id SNAP",
                "environment variable NUPP_NEW",
                "environment variable NUPP_OLD",
                "export os.path.split",
                "opcode DataSet",
                "removed script bin/old-tool",
                "removed script scripts/documented-tool",
                "schema duplicates",
            },
            "\n"
        )
    )
end

function M.aFlaggedChangePassesOnTheHeadingOrASpecBullet()
    local c = fixture({["src/nupp/compiler/vm/corebytecode.nupp"] = "    DataGet = 244,\n"}, {
        ["src/nupp/compiler/vm/corebytecode.nupp"] = "    DataGet = 244,\n    DataSet = 245,\n",
    })
    local none = context({{"Door:", ""}})
    c.body = "Adds an opcode."
    test.eq(#doors.check(c, none).problems, 1)
    c.body = "Adds an opcode.\n\n## One-way doors\n\n- `DataSet`: opcode 245.\n"
    test.eq(#doors.check(c, none).problems, 0)
    -- A phase PR: no doors section, and the spec's bullet names the opcode.
    c.body = "<!-- spec-phase:specs/todo/t/s.md phase:p -->"
    local bullet = context({{"Door:", "  - Door: one-way: opcode `DataSet` (245) ships in images.\n"}})
    local found = doors.check(c, bullet)
    test.eq(#found.problems, 0)
    test(found.notes[1]:find("a spec's Door: bullet names it", 1, true))
    -- A bullet holds a name only as a word of its own.
    local inside = context({{"Door:", "  - Door: one-way: opcode `DataSetter` ships.\n"}})
    c.body = "Adds an opcode."
    test.eq(#doors.check(c, inside).problems, 1)
    c.body = "<!-- spec-phase:specs/todo/t/s.md phase:p -->"
    -- No body, as in the hook or a merge group: a warning.
    c.body = nil
    found = doors.check(c, none)
    test.eq(#found.problems, 0)
    test.eq(#found.warnings, 1)
end

function M.newCasesAreFoundAndAMarkedOneIsNoted()
    local suite = "local M = {}\nfunction M.old()\nend\nreturn M\n"
    local grown = table.concat(
        {
            "local M = {}",
            "function M.old()",
            "end",
            "function M.fresh()",
            "end",
            "-- base-passes: it pins today's answer before the rewrite",
            "function M.pinned()",
            "end",
            "return M",
        },
        "\n"
    )
    local c = fixture({["tests/a/thingtest.lua"] = suite, ["src/a.nupp"] = "x\n"}, {
        ["tests/a/thingtest.lua"] = grown,
        ["src/a.nupp"] = "y\n",
    })
    local cases, marked = strength.newCases(c)
    test.eq(table.concat(cases, " "), "thingtest/fresh")
    -- A suite at the top of tests/ is a suite too.
    local top = fixture({["tests/toptest.lua"] = suite, ["src/a.nupp"] = "x\n"}, {
        ["tests/toptest.lua"] = grown,
        ["src/a.nupp"] = "y\n",
    })
    test.eq(table.concat((strength.newCases(top)), " "), "toptest/fresh")
    test.eq(marked[1].case, "thingtest/pinned")
    test.eq(marked[1].reason, "it pins today's answer before the rewrite")
    local found = strength.check(c, context())
    test(found.notRun:find("Test strength job", 1, true))
    -- Tests alone: nothing for a new case to fail on.
    local only = fixture({["tests/a/thingtest.lua"] = suite}, {["tests/a/thingtest.lua"] = grown})
    found = strength.check(only, context())
    test.eq(found.notRun, nil)
    test(found.notes[#found.notes]:find("touches only tests", 1, true))
    test(strength.coverage().notRun:find("no diff coverage yet", 1, true))
end

-- A context whose runs come from `outputs`, one per example in order: a
-- string is what a run printed, a table a whole run, and false a run its
-- bound stopped. It records what it skipped.
local function docContext(outputs, allDocs)
    local ctx = context()
    ctx.allDocs = allDocs
    ctx.listPages = function()
        return "docs/page.md\nsrc/a.nupp\n"
    end
    ctx.skipped = {}
    ctx.skip = function(what)
        ctx.skipped[#ctx.skipped + 1] = what
    end
    ctx.runBlocks = function(_, examples)
        ctx.examples = examples
        local runs = {}
        for i = 1, #examples do
            local out = outputs[i]
            if type(out) == "string" then
                runs[i] = {status = 0, out = out, err = ""}
            elseif out then
                runs[i] = out
            end
        end

        return runs
    end

    return ctx
end

local function page(...)
    return table.concat({...}, "\n") .. "\n"
end

function M.aDocExampleClaimMatchesWhatTheCorePrints()
    local doc = page("# Page", "", "```lua", "print(1 + 1)  --> 2", "```")
    local c = fixture({}, {["docs/page.md"] = doc})
    local found = docexamples.check(c, docContext({"2\n"}))
    test.eq(joined(found), "")
    found = docexamples.check(c, docContext({"3\n"}))
    test.eq(joined(found), "docs/page.md:3: line 4 claims `2`, and the core printed `3`")
    -- An output line no claim names fails, and so does a claim nothing printed.
    found = docexamples.check(c, docContext({"2\nextra\n"}))
    test(joined(found):find("printed `extra`, which no claim names", 1, true), joined(found))
    found = docexamples.check(c, docContext({""}))
    test(joined(found):find("nothing more was printed", 1, true), joined(found))
    -- A run that raises fails with its first line of standard error.
    found = docexamples.check(c, docContext({{status = 1, out = "", err = "nupp: x.lua:1: boom\nstack\n"}}))
    test.eq(joined(found), "docs/page.md:3: exited 1: nupp: x.lua:1: boom")
end

function M.aDocClaimComparesSpacesLooselyAndTakesDotsAndNotes()
    local claims = docexamples.claims({
        line = 10,
        body = {
            "print(a, b)       --> 1 two",
            "print(tostring({})) --> table: 0x... -- an address",
            "print(debug.traceback(co, 'where'))  --> where",
            "--> stack traceback:",
            "print(x) -- 1 here",
        },
    })
    test.eq(#claims, 4)
    test.eq(claims[2].text, "table: 0x...")
    test.eq(claims[4].line, 14)
    test.eq(docexamples.compare(claims, "1\ttwo\ntable: 0x10ef84fc0\nwhere\nstack traceback:\n"), nil)
    test(docexamples.compare(claims, "1\ttwo\nfile (0x1)\nwhere\nstack traceback:\n"))
    test(docexamples.matches("a.b (x)", "a.b (x)"), "punctuation is literal")
    test(not docexamples.matches("a.b", "axb"), "a dot is a dot")
end

function M.aMarkedDocBlockDoesNotRunAndAnUnmarkedOneDoes()
    local doc = page(
        "```lua:fragment",
        "x = {",
        "```",
        "```lua:refused",
        "local n: integer = 1",
        "```",
        "```lua:norun [task.lua]",
        "return run(path)",
        "```",
        "````markdown",
        "```lua",
        "print(1)",
        "```",
        "````",
        "```lua [nupp.lua]",
        "return {include = {'src'}}",
        "```",
        "```nupp",
        "print(1)",
        "```"
    )
    local c = fixture({}, {["docs/page.md"] = doc})
    local ctx = docContext({""})
    local found = docexamples.check(c, ctx)
    test.eq(joined(found), "")
    test.eq(#ctx.examples, 1)
    test.eq(ctx.examples[1].block.line, 15)
    test(found.notes[#found.notes]:find("1 blocks run, 3 marked blocks skipped", 1, true), found.notes[#found.notes])
    -- A page the change does not touch is not run, and nothing is not a pass
    -- of a run.
    local other = fixture({["docs/page.md"] = doc, ["src/a.nupp"] = "x\n"}, {
        ["docs/page.md"] = doc,
        ["src/a.nupp"] = "y\n"
    })
    test(docexamples.check(other, docContext({})).notes[1]:find("no Lua example", 1, true))
end

function M.anUntouchedFailingDocBlockWarnsUnlessEveryPageRuns()
    local base = page("```lua", "print(1) --> 1", "```", "", "```lua", "print(2) --> 2", "```")
    local head = base:gsub("print%(2%) %-%-> 2", "print(3) --> 3")
    local c = fixture({["docs/page.md"] = base}, {["docs/page.md"] = head})
    local found = docexamples.check(c, docContext({"0\n", "3\n"}))
    test.eq(#found.problems, 0)
    test.eq(#found.warnings, 1)
    test(found.warnings[1]:find("did not touch", 1, true), found.warnings[1])
    found = docexamples.check(c, docContext({"0\n", "3\n"}, true))
    test.eq(#found.problems, 1)
    -- A block the row's bound kept from running is not reached, and the
    -- row says so; under --all-docs that fails.
    local ctx = docContext({"1\n", false})
    found = docexamples.check(c, ctx)
    test.eq(joined(found), "")
    test.eq(ctx.skipped[1], "docs/page.md:5")
    found = docexamples.check(c, docContext({"1\n", false}, true))
    test.eq(joined(found), "docs/page.md:5: not reached")
    -- A changed block its own bound stopped has hung, and fails.
    found = docexamples.check(c, docContext({"1\n", {hung = true}}))
    test.eq(joined(found), "docs/page.md:5: ran past its 15 s bound")
    -- A change that only removes a line from a block changes the block.
    local before = page("```lua", "local x = 1", "x = 2", "print(x) --> 2", "```")
    local after = page("```lua", "local x = 1", "print(x) --> 2", "```")
    found = docexamples.check(fixture({["docs/page.md"] = before}, {["docs/page.md"] = after}), docContext({"1\n"}))
    test.eq(joined(found), "docs/page.md:1: line 3 claims `2`, and the core printed `1`")
end

function M.aCommentBesideAPrintThatIsNoClaimWarns()
    local c = fixture({}, {["README.md"] = page("```lua", "print(next(t) == nil)  -- false here", "```")})
    local found = docexamples.check(c, docContext({"true\n"}))
    test(joined(found):find("which no claim names", 1, true), joined(found))
    test(found.warnings[1]:find("README.md:2: a comment beside a print", 1, true), found.warnings[1])
end

function M.theAvoozlPinIsReadFromAgentsMd()
    local tag, commit = avoozl.pin("pinned to tag `v0.7.6` (commit `3b2ae6beb`). Don't")
    test.eq(tag, "v0.7.6")
    test.eq(commit, "3b2ae6beb")
    test.eq(avoozl.pin("no pin here"), nil)
end

function M.aCommitPinFetchesTheExactRevisionWithoutATag()
    local sha = "0123456789abcdef0123456789abcdef01234567"
    local ref, commit = avoozl.pin("pinned to commit `" .. sha .. "`. Don't")
    test.eq(ref, sha)
    test.eq(commit, sha)
    test.eq(avoozl.pin("pinned to commit `012345678`"), nil)
    test.eq(avoozl.pin("pinned to commit `" .. sha .. "a`"), nil)
    local cmd = avoozl.fetchCommand("build/avoozl/" .. sha, ref)
    test(cmd:find("'" .. sha .. "'", 1, true), cmd)
    test.eq(cmd:find("refs/tags/", 1, true), nil)
end

-- The pre-push hook runs with GIT_DIR naming the pushing checkout. The fetch
-- drops it before any git command, or it fetches into that checkout and
-- moves its HEAD.
function M.theAvoozlFetchIgnoresTheHooksGitDir()
    local cmd = avoozl.fetchCommand("build/avoozl/abc", "v1")
    local unset = cmd:match("^unset ([^&]+) &&")
    test(unset, cmd)
    test(unset:find("GIT_DIR", 1, true) and unset:find("GIT_WORK_TREE", 1, true), unset)
    test(cmd:find("git -C 'build/avoozl/abc' init -q", 1, true), cmd)
    test(cmd:find("'refs/tags/v1'", 1, true), cmd)
end

function M.aNewExportNothingOutsideItsModuleNamesFails()
    local c = fixture(
        {["src/nupp/w.nupp"] = "export function old(): nil end\n", ["src/other/x.nupp"] = "local y = 1\n"},
        {
            [
                "src/nupp/w.nupp"
            ] = "export function old(): nil end\nexport function fresh(): nil end\n"
            .. "export function used(): nil end\n",
            ["src/other/x.nupp"] = "export function elsewhere(): nil end\n",
        }
    )
    local added = uses.newExports(c)
    test.eq(#added, 2)
    test.eq(added[1].name, "fresh")
    local listing = "src/nupp/w.nupp:fresh\nsrc/nupp/w.nupp:used\ntests/x/wtest.nupp:used\nsrc/nupp/w.nupp:old\n"
    local ctx = context({{"git grep", listing}})
    local found = uses.exports(c, ctx)
    test.eq(#found.problems, 1, joined(found))
    test(joined(found):find("src/nupp/w.nupp:2: exports `fresh`", 1, true), joined(found))
    test(ctx.ran[1]:find("-o -w -I -F", 1, true), ctx.ran[1])
    test.eq(uses.exports(fixture({}, {["docs/x.md"] = "x\n"}), context()).problems, nil)
end

function M.aDeletedFileOrSuiteStillNamedInScriptsFails()
    local c = fixture(
        {
            ["tests/a/gonetest.lua"] = "local M = {}\n",
            ["tests/a/movedtest.lua"] = "local M = {}\n",
            ["scripts/s.sh"] = "x\n",
        },
        {["tests/a/movedtest.nupp"] = "local M = {}\n", ["scripts/s.sh"] = "x\n"}
    )
    local paths, suites = uses.deleted(c)
    test.eq(table.concat(paths, ","), "tests/a/gonetest.lua,tests/a/movedtest.lua")
    test.eq(table.concat(suites, ","), "gonetest")
    local found = uses.names(
        c,
        context({
            {"-n -I -F", "scripts/s.sh:3:run tests/a/movedtest.lua\n"},
            {"-n -I -w -F", ".github/x.lua:7:    gonetest = true,\n.github/x.lua:8:    gonetestsuite = true,\n"},
        })
    )
    test.eq(#found.problems, 2, joined(found))
    test(joined(found):find("scripts/s.sh:3: names `tests/a/movedtest.lua`, which this change deletes", 1, true))
    test(joined(found):find(".github/x.lua:7: names `gonetest`", 1, true))
    -- A name of a file the base already lacked is not the change's.
    local ctx = context({{"git grep", "scripts/s.sh:1:tests/a/gonetest.lua\n"}})
    test.eq(#uses.names(fixture({["scripts/s.sh"] = "x\n"}, {["scripts/s.sh"] = "y\n"}), ctx).problems, 0)
    test.eq(#ctx.ran, 0)
end

function M.aDeletedCaseIsNamedInThePrBodyWithItsReplacementOrReason()
    local triage = "retiredtest                   | retire-with | stencil-tier          | x\n"
    local c = fixture(
        {
            ["tests/a/keeptest.lua"] = "function M.one()\nend\nfunction M.two()\nend\nfunction M.three()\nend\n",
            ["tests/a/retiredtest.lua"] = "function M.gone()\nend\n",
            ["tests/triage.nupp"] = triage,
        },
        {
            ["tests/a/keeptest.nupp"] = "function M.one(): nil\nend\n",
            ["tests/a/othertest.nupp"] = "function M.two(): nil\nend\n",
            ["tests/triage.nupp"] = "\n",
        }
    )
    test.eq(table.concat(uses.deletedCases(c), ","), "keeptest/three")
    local unbodied = uses.cases(c)
    test(unbodied.notRun, "no body, nothing to check it against")
    c.body = "## Cases\n\n- `keeptest/three`\n"
    test.eq(#uses.cases(c).problems, 1)
    c.body = "## Cases\n\n- `keeptest/three`: the table in `othertest/two` covers it\n"
    test.eq(#uses.cases(c).problems, 0)
end

return M
