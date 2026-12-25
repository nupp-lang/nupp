-- The derived command registry and shared terminal policy.
const terminal = require("io.cli")

local ansi = require("io.cli")
local cli = require("nupp.tools.cli")
local json = require("testjson")

local HERE = require("helpers.paths").absoluteTests
local NUPP = HERE .. "/../bin/nupp"
local incli = require("helpers.incli")
local scratchdir = require("helpers.scratchdir")

local M = {}

function M.everyRegisteredCommandHasAGrammarAndHelp()
    local names = cli.names()
    assert(#names >= 14, "every command is registered: " .. #names)
    assert(table.concat(names, ","):find("bench", 1, true), "bench is a registered command")
    assert(not table.concat(names, ","):find("test-runner", 1, true), "the runner is not a public command")
    assert(not table.concat(names, ","):find("coverage", 1, true), "coverage is a test mode, not a command")
    for _, name in ipairs(names) do
        assert(name ~= "", "a command has a name")
    end
end

function M.completionsAskTheProgramWhereTheCursorIs()
    local bash = cli.completion("bash")
    assert(bash:find("__complete bash", 1, true), "Bash asks nupp for the candidates at the cursor")
    assert(bash:find("compgen -f", 1, true), "and hands a path slot to Bash's own file completion")
    assert(bash:find("complete -F _nupp nupp", 1, true), "installs Bash completion")

    local zsh = cli.completion("zsh")
    assert(zsh:find("#compdef nupp", 1, true), "installs Zsh completion")
    assert(zsh:find("__complete zsh", 1, true), "Zsh asks nupp for the candidates at the cursor")
    assert(zsh:find("_files", 1, true), "and hands a path slot to _files")

    local fish = cli.completion("fish")
    assert(fish:find("complete -c nupp", 1, true), "installs Fish completion")
    assert(fish:find("__complete fish", 1, true), "Fish asks nupp for the candidates at the cursor")
    assert(fish:find("__fish_complete_path", 1, true), "and hands a path slot to Fish's path completion")
end

-- What `nupp __complete bash CWORD WORDS...` answers, one candidate per line.
local function completeAt(dir, cursor, words)
    local quoted = {}
    for index, word in ipairs(words) do
        quoted[index] = "'" .. word .. "'"
    end
    local argv = {"__complete", "bash", tostring(cursor)}
    for _, word in ipairs(words) do
        argv[#argv + 1] = word
    end
    local _, out = incli.run(argv, {cwd = dir})
    local lines = {}
    for line in out:gmatch("[^\n]+") do
        lines[#lines + 1] = line
    end

    return lines
end

function M.completionOffersOnlyWhatTheCommandAtTheCursorTakes()
    local here = HERE .. "/.."
    local json = table.concat(completeAt(here, 2, {"check", "--js"}), " ")
    assert(json == "--json", "check --js completes check's own --json and not ast's --json-pretty: " .. json)
    local writ = completeAt(here, 2, {"version", "--writ"})
    assert(#writ == 0, "version takes no --write: " .. table.concat(writ, " "))
    local file = completeAt(here, 3, {"lsp", "inspect", ""})
    assert(file[1] == ":files", "lsp inspect FILE is a path: " .. table.concat(file, " "))
    local root = completeAt(here, 3, {"build", "--output", ""})
    assert(root[1] == ":dirs", "build --output DIR is a directory: " .. table.concat(root, " "))
end

function M.bashCompletesAProgramPathFromTheFilesystem()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir .. "/src"))
    assert(io.open(dir .. "/src/main.nupp", "wb")):close()
    assert(io.open(dir .. "/src/other.nupp", "wb")):close()
    local bin = NUPP:match("^(.*)/nupp$")
    local script = table.concat(
        {
            'eval "$(nupp completions bash)"',
            "COMP_WORDS=(nupp run src/ma)",
            "COMP_CWORD=2",
            "_nupp",
            'printf "%s\\n" "${COMPREPLY[@]}"',
        },
        "; "
    )
    -- A process: the subject is the completion script under Bash, which calls
    -- the launcher it finds on PATH.
    local pipe = assert(io.popen(("cd '%s' && PATH='%s':\"$PATH\" bash -c '%s' 2>&1"):format(dir, bin, script)))
    local out = pipe:read("*a")
    pipe:close()
    require("helpers.scratchdir").remove(dir)
    assert(out == "src/main.nupp\n", "run src/ma<TAB> completes the file: " .. out)
end

function M.colourIsDecidedOncePerStreamAndOverriddenByMode()
    terminal.setcolormode("never")
    local plain = terminal.style(io.stdout)
    assert(plain.strong("x") == "x", "never means the text is returned unchanged")
    -- The no-colour path returns the very string it was given, so a plain report
    -- allocates nothing to say it is plain.
    assert(plain.strong == plain.faint, "and every style is the same identity function")

    terminal.setcolormode("always")
    local painted = terminal.style(io.stdout)
    assert(painted.strong("x") == "\27[1mx\27[0m", "always wraps in an escape")
    assert(terminal.severity(painted, "error")("e") == "\27[1;31me\27[0m", "an error is red")
    assert(terminal.severity(painted, "warning")("w") == "\27[1;33mw\27[0m", "a warning is yellow")
    -- A severity that is not one of the known names is treated the way the
    -- renderer already treats it: as an error.
    assert(
        terminal.severity(painted, "wat")("x") == terminal.severity(painted, "error")("x"),
        "an unknown severity paints as an error"
    )

    terminal.withcolormode("never", function()
        assert(not terminal.colorenabled(io.stdout), "a scoped mode applies in its body")
    end)
    assert(terminal.colorenabled(io.stdout), "a scoped mode restores the caller's mode")

    local ok = pcall(function()
        terminal.withcolormode("never", function()
            error("expected test error")
        end)
    end)
    assert(not ok, "a scoped mode preserves errors")
    assert(terminal.colorenabled(io.stdout), "an error also restores the caller's mode")

    terminal.setcolormode("auto")
end

function M.aTableAlignsOnMeasuredTextAndPaintsAfterPadding()
    terminal.setcolormode("never")
    local plain = terminal.style(io.stdout)
    local rendered = terminal.table()
        :style(plain)
        :column("lint")
        :column("level")
        :column("summary")
        :row()
        :cell("a")
        :cell("error")
        :cell("first")
        :row()
        :cell("longer-name")
        :cell("off")
        :cell("second")
        :tostring()
    assert(
        rendered == "lint         level  summary\n" .. "a            error  first\n" .. "longer-name  off    second\n",
        "columns are as wide as their widest cell, heading included:\n" .. rendered
    )
    -- The last column is not padded. A run of trailing spaces is invisible in a
    -- terminal and very visible in anything that reads the output back.
    for line in rendered:gmatch("[^\n]+") do
        assert(not line:find("%s$"), "no line ends in padding: " .. line)
    end

    -- The point of the shared renderer: an escape is bytes with no width, so
    -- padding has to happen before painting or the escapes line up and the text
    -- does not. Both rows below carry a painted cell of a different length.
    terminal.setcolormode("always")
    local painted = terminal.style(io.stdout)
    local coloured = terminal.table()
        :style(painted)
        :column("name", nil, painted.strong)
        :column("note")
        :row()
        :cell("a")
        :cell("x")
        :row()
        :cell("longer")
        :cell("y")
        :tostring()
    local lines = {}
    for line in coloured:gmatch("[^\n]+") do
        lines[#lines + 1] = line
    end
    assert(lines[1]:find("\27%[1;35mname\27%[0m  "), "the heading is painted as a heading: " .. lines[1])
    -- Padding sits outside the escape, not inside it: styled whitespace is invisible
    -- under bold and very visible under anything that paints a background.
    assert(lines[2]:find("\27%[1ma\27%[0m     ", 1, false), "a short cell is padded after its paint")
    assert(lines[3]:find("\27%[1mlonger\27%[0m", 1, false), "a full-width cell needs no padding")

    -- A cell may paint itself whatever its column says, and may carry an aside that
    -- is painted apart from its text and measured along with it -- so a column
    -- carrying one still lines up with the column beside it.
    local mixed = terminal.table()
        :style(painted)
        :column("name", nil, painted.strong)
        :column("note")
        :row()
        :cell("a", painted.faint, " (extra)")
        :cell("x")
        :row()
        :cell("longer-still")
        :cell("y")
        :tostring()
    assert(mixed:find("\27%[2ma\27%[0m\27%[2m %(extra%)\27%[0m", 1, false), "a cell overrides its column's paint")
    local noted, plainRow
    for line in mixed:gmatch("[^\n]+") do
        if line:find("extra", 1, true) then
            noted = line
        elseif line:find("longer%-still") then
            plainRow = line
        end
    end

    local function columnAt(line)
        return #(line:gsub("\27%[[0-9;]*m", "")):match("^(.-)%s%s%S")
    end

    assert(
        columnAt(noted) == columnAt(plainRow),
        "an annotated cell is measured with its note, so the next column does not move"
    )

    terminal.setcolormode("never")
    assert(
        terminal.table():column("only"):tostring() == "",
        "no rows prints nothing at all rather than a heading over nothing"
    )
    assert(
        terminal.table()
            :column("n", "right")
            :column("what")
            :row()
            :cell("7")
            :cell("a")
            :row()
            :cell("1234")
            :cell("b")
            :tostring() == "   n  what\n   7  a\n1234  b\n",
        "a right aligned column pads on the left"
    )
    terminal.setcolormode("auto")
end

function M.aTableCutsTheLastColumnToFitRatherThanLettingItWrap()
    local long = "a description far longer than the window it is being printed into"

    -- The style decides whether a cut can be shown by dimming, so it is passed here
    -- rather than read from the process: a caller printing unpainted gets the marker
    -- whatever the mode says.
    local function build(width)
        return terminal.table()
            :style(terminal.style(io.stdout))
            :width(width)
            :column("name")
            :column("summary")
            :row()
            :cell("alpha")
            :cell(long)
            :row()
            :cell("beta")
            :cell("short")
    end

    terminal.setcolormode("never")
    -- No width is no edge, so nothing is cut. This is the pipe, and a pipe gets every
    -- byte: something reads it later that wanted all of them.
    local whole = build(nil):tostring()
    assert(whole:find(long, 1, true), "with no width the cell is printed whole")

    local fitted = build(40):tostring()
    for line in fitted:gmatch("[^\n]+") do
        assert(#line <= 40, "every line fits the width: " .. #line .. " " .. line)
    end
    assert(not fitted:find(long, 1, true), "the long cell was cut")
    assert(fitted:find("short", 1, true), "a cell that already fits is untouched")
    -- Nothing wraps: a row is still a row.
    local rows = 0
    for _ in fitted:gmatch("[^\n]+") do
        rows = rows + 1
    end
    assert(rows == 3, "heading and two rows, none of them wrapped: " .. rows)
    -- A cut says so, painted or not: unpainted the marker is the only thing saying
    -- the description continues.
    assert(fitted:find("...", 1, true), "an unpainted cut says it was cut")

    terminal.setcolormode("always")
    local painted = build(40):tostring()
    local cut
    for line in painted:gmatch("[^\n]+") do
        if line:find("alpha", 1, true) then
            cut = line
        end
    end
    assert(cut:find("\27%[2m"), "a painted cut fades toward the edge: " .. cut)
    -- The marker is inside the faded run rather than after it, so the line trails
    -- off into the dots instead of stopping and then being labelled.
    assert(cut:find("%.%.%.\27%[0m"), "the marker is the last of the fade, not a mark after it: " .. cut)
    assert(#(cut:gsub("\27%[[0-9;]*m", "")) == 40, "the fade and marker are inside the width, not past it")

    -- A cell's aside survives the cut. It is the shorter and more particular half, so
    -- losing it silently would lose the whole of what it said.
    terminal.setcolormode("never")
    local noted = terminal.table()
        :style(terminal.style(io.stdout))
        :width(40)
        :column("name")
        :column("summary")
        :row()
        :cell("alpha")
        :cell(long, nil, " (note)")
        :tostring()
    assert(noted:find(" (note)", 1, true), "the aside is kept and the text cut around it")
    for line in noted:gmatch("[^\n]+") do
        assert(#line <= 40, "still fits: " .. line)
    end

    -- Too narrow to cut usefully: what would survive is a few letters and a fade,
    -- which says less than the wrapped line it replaced.
    local cramped = build(22):tostring()
    assert(cramped:find(long, 1, true), "below the floor the cell is left alone to wrap")

    terminal.setcolormode("auto")
end

function M.tableBuilderRejectsIncompleteRowsBeforeWritingAndCanBeReused()
    terminal.setcolormode("never")
    -- A named file read back by its name: the VM's file handles have neither
    -- io.tmpfile nor seek.
    local path = os.tmpname()
    local file = assert(io.open(path, "wb"))

    local function written()
        file:flush()
        local reader = assert(io.open(path, "rb"))
        local text = reader:read("*a")
        reader:close()

        return text
    end

    local output = terminal.table(file)

    local function refused(body, message)
        local ok, reason = pcall(body)
        assert(not ok and tostring(reason):find(message, 1, true), tostring(reason))
    end

    refused(
        function()
            output:row()
        end,
        "define a column"
    )
    refused(
        function()
            output:cell("early")
        end,
        "begin a row"
    )
    assert(output:column("name") == output)
    assert(output:column("kind") == output)
    assert(output:row() == output)
    assert(output:cell("very long name") == output)
    refused(
        function()
            output:row()
        end,
        "complete the current row"
    )
    refused(
        function()
            output:write()
        end,
        "complete the current row"
    )
    assert(written() == "", "incomplete rows write no bytes")
    assert(output:cell("binary") == output)
    refused(
        function()
            output:cell("overflow")
        end,
        "current row is full"
    )
    refused(
        function()
            output:column("late")
        end,
        "define columns before rows"
    )
    local first = output:tostring()
    assert(first:find("very long name", 1, true))
    assert(output:tostring() == first, "rendering twice does not append stale parts")
    assert(output:clear() == output)
    assert(output:tostring() == "", "clear removes rows and their old output")
    output:headings(false):indent("  "):gap(" | "):row():cell("x"):cell("y")
    assert(output:tostring() == "  x | y\n", "clear resets measured widths and retains columns")
    output:write()
    assert(written() == "  x | y\n", "write uses the bound stream")
    file:close()
    os.remove(path)
    terminal.setcolormode("auto")
end

function M.tableBuilderReusesCellStorageAfterWarmup()
    local output = terminal.table():column("value")

    local function fill()
        for index = 1, 4096 do
            output:row():cell("value")
        end
    end

    fill()
    output:clear()
    fill()
    output:clear()
    collectgarbage("collect")
    collectgarbage("stop")
    local before = collectgarbage("count")
    fill()
    local allocated = collectgarbage("count") - before
    collectgarbage("restart")
    assert(allocated < 32, "refilling retained capacity allocated " .. allocated .. " KiB")
    output:clear()
end

-- This test defines automatic colour as a plain pipe, whatever the shell
-- that launched the suite put in its environment.
local PLAIN = {NO_COLOR = "", CLICOLOR_FORCE = ""}

local function run(directory, argv)
    return incli.run(incli.words(argv), {cwd = directory, env = PLAIN})
end

function M.projectCommandsFindTheNearestManifestAndKeepFileArgumentsRelative()
    local fs = require("nupp.compiler.fs")
    local temp = scratchdir.make()
    local repository = fs.join(temp, "repository")
    local member = fs.join(repository, "member")
    local source = fs.join(member, "src")

    local function manifest(root, name)
        assert(fs.mkdir(root))
        assert(
            fs.writeFile(
                fs.join(root, "nupp.lua"),
                (
                    [=[return {
    include = {"src"}, build = {outDir = "build"}, tasks = {["%s"] = {argv = {"unused"}}}
}]=]
                ):format(name)
            )
        )
    end

    local ok, problem = pcall(function()
        manifest(repository, "outer")
        manifest(member, "inner")
        assert(fs.mkdir(source))
        assert(fs.writeFile(fs.join(source, "sample.nupp"), "module sample\nexport const value = 1\n"))
        local status, stdout, stderr = run(source, "task --list --json inner")
        assert(status == 0 and json.decode(stdout).name == "inner", stdout .. stderr)
        assert(stderr == "", stderr)
        status, stdout, stderr = run(source, "task --root ../.. --list --json outer")
        assert(status == 0 and json.decode(stdout).name == "outer", stdout .. stderr)
        status, stdout, stderr = run(source, "check --json sample.nupp")
        assert(status == 0 and json.decode(stdout).ok, stdout .. stderr)
    end)
    scratchdir.remove(temp)
    assert(ok, problem)
end

local function capture(argv)
    local _, _, _, both = run(nil, argv)
    return both
end

-- `--json` promises a clean stdout, so a JSON capture must not fold stderr into
-- it. The launcher writes "building the compiler" there when the cache is cold,
-- which is invisible in a warm single-suite run and lands in front of the
-- payload under a full parallel one.
local function captureJson(argv)
    local _, out = run(nil, argv)
    return out
end

local function captureAt(directory, argv)
    local code, _, _, both = run(directory, argv)
    return both, code == 0
end

local function captureJsonAt(directory, argv)
    local code, out = run(directory, argv)
    return out, code == 0
end

local function captureStatusAt(directory, argv)
    local code, _, _, both = run(directory, argv)
    return both, code
end

function M.everyPublicCommandHelpHasExamples()
    local root = require("nupp.tools.cli.root").Root
    local grammar = ansi.application(root, {name = "nupp"})

    local function requireExamples(argv, label)
        local help = capture(argv)
        assert(help:find("\nExamples:\n\n    nupp ", 1, true), label .. " help has no command example:\n" .. help)
        local found = 0
        local inExamples = false
        for line in (help .. "\n"):gmatch("(.-)\n") do
            if line == "Examples:" then
                inExamples = true
            elseif inExamples and line:match("^    nupp%s") then
                local example = assert(line:match("^    nupp%s+(.+)$"))
                local arguments = {}
                for word in example:gmatch("%S+") do
                    arguments[#arguments + 1] = word
                end
                if arguments[1] == "--version" then
                    arguments[1] = "version"
                end
                local invocation, problem = grammar:resolve(arguments)
                assert(
                    invocation ~= nil,
                    label .. " has an invalid example: " .. line .. "\n" .. tostring(problem and problem.message)
                )
                found = found + 1
            elseif inExamples and line ~= "" then
                break
            end
        end
        assert(found > 0, label .. " help has an empty Examples section")
    end

    requireExamples("--help", "nupp")

    local function visit(subject, prefix)
        for _, child in ipairs(subject.subcommands and subject.subcommands() or {}) do
            local path = prefix == "" and child.cliname() or prefix .. " " .. child.cliname()
            requireExamples(path .. " --help", "nupp " .. path)
            visit(child, path)
        end
    end

    visit(root, "")
end

function M.migrateChecksThenAtomicallyRenamesAnnotatedLua()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local path = dir .. "/legacy.lua"
    local source = assert(io.open(path, "wb"))
    source:write(
        "---@param value integer\n---@return integer\n" .. "local function keep(value) return value end\nreturn keep\n"
    )
    source:close()

    local function exists(name)
        local file = io.open(name, "rb")
        if not file then
            return false
        end
        file:close()

        return true
    end

    local preview, previewed = captureAt(dir, "migrate --dry-run legacy.lua")
    assert(previewed, "migration preview succeeds: " .. preview)
    assert(exists(path) and not exists(dir .. "/legacy.nupp"), "--dry-run changes neither source nor destination")
    local planned = captureJsonAt(dir, "migrate --dry-run --json legacy.lua")
    assert(planned:find('"dryRun":true', 1, true), "the JSON report says the run was a preview: " .. planned)
    local _, refused = captureStatusAt(dir, "migrate --check legacy.lua")
    assert(refused == 2, "--check is not a migrate option")

    local output, migrated = captureAt(dir, "migrate legacy.lua")
    assert(migrated, "migration succeeds: " .. output)
    assert(not exists(path) and exists(dir .. "/legacy.nupp"), "the checked destination replaces the source")
    local result = assert(io.open(dir .. "/legacy.nupp", "rb")):read("*a")
    assert(
        result:find("local function keep(value: integer): integer", 1, true),
        "the written destination carries imported types"
    )
    require("helpers.scratchdir").remove(dir)
end

function M.serializationMigrationChecksBeforeReplacingTheSource()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local path = dir .. "/legacy.nupp"

    local function write(source)
        local file = assert(io.open(path, "wb"))
        file:write(source)
        file:close()
    end

    local function read()
        local file = assert(io.open(path, "rb"))
        local source = file:read("*a")
        file:close()
        return source
    end

    local source = [[
local serde = require("serde")
@derive(nupp.derive.Serde)
local record Value
    count: integer
end
return serde.of(Value)
]]
    write('local invalid: integer = "wrong"\n' .. source)
    local original = read()
    local report = json.decode(captureJsonAt(dir, "migrate --json legacy.nupp"))
    assert(not report.ok and not report.migrations[1].written)
    assert(read() == original, "a failed check replaced the input")
    write(source)
    local output, migrated = captureAt(dir, "migrate legacy.nupp")
    assert(migrated, output)
    local result = read()
    assert(result:find(".binding(Value)", 1, true) and not result:find("derive.Serde", 1, true), result)
    require("helpers.scratchdir").remove(dir)
end

function M.migrateDoesNotClaimFilesItNeverTouched()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local annotated = "---@param value integer\n---@return integer\n"
        .. "local function keep(value) return value end\nreturn keep\n"
    for _, name in ipairs({"blocked.lua", "waiting.lua"}) do
        local source = assert(io.open(dir .. "/" .. name, "wb"))
        source:write(annotated)
        source:close()
    end
    local occupied = assert(io.open(dir .. "/blocked.nupp", "wb"))
    occupied:write("return false\n")
    occupied:close()

    local output, code = captureStatusAt(dir, "migrate blocked.lua waiting.lua")
    assert(code ~= 0, "an occupied destination refuses the batch")
    assert(output:find("blocked.nupp already exists", 1, true), "the planning failure is reported: " .. output)
    assert(
        not output:find("waiting.lua -> waiting.nupp", 1, true),
        "an untouched later plan is not printed as a success: " .. output
    )
    local untouched = io.open(dir .. "/waiting.lua", "rb")
    assert(untouched, "the later source remains where it was")
    untouched:close()
    require("helpers.scratchdir").remove(dir)
end

function M.migrateJsonListsEveryPlanAfterAFailure()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local bad = assert(io.open(dir .. "/bad.lua", "wb"))
    bad:write(
        "---@param value integer\n---@return string\n" .. "local function bad(value) return value end\nreturn bad\n"
    )
    bad:close()
    local waiting = assert(io.open(dir .. "/waiting.lua", "wb"))
    waiting:write(
        "---@param value integer\n---@return integer\n" .. "local function keep(value) return value end\nreturn keep\n"
    )
    waiting:close()
    local report = json.decode(captureJsonAt(dir, "migrate --json bad.lua waiting.lua"))
    assert(
        not report.ok and #report.diagnostics == 1,
        "the first migration fails its check: " .. json.encode(report.diagnostics)
    )
    local failure = report.diagnostics[1]
    assert(
        failure.code:match("^NUPP2") and failure.file:match("bad%.g?%.?nupp$") and failure.range,
        "and the failure is the checker's own diagnostic, with its code and position: " .. json.encode(failure)
    )
    assert(#report.migrations == 2, "every plan is listed, the one that stopped the batch and the one it never reached")
    assert(
        report.migrations[2].source == "waiting.lua" and report.migrations[2].written == false,
        "the untouched plan is reported as not written"
    )
    require("helpers.scratchdir").remove(dir)
end

local function exportProject(source)
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir .. "/src"))
    local manifest = assert(io.open(dir .. "/nupp.lua", "wb"))
    manifest:write([[return {
   include = {"src"},
   build = {entries = {"game"}},
}
]])
    manifest:close()
    local handle = assert(io.open(dir .. "/src/game.nupp", "wb"))
    handle:write(source)
    handle:close()

    return dir
end

function M.exportCRefusesAStructItCannotLayOut()
    -- The layout model gives every field its own storage, so a bitfield would be
    -- published, and statically asserted, at an offset C does not give it.
    local dir = exportProject(
        [[
local game = {}
struct game.Packed
   ready: boolean : 1
   mode: uint32 : 3
   count: uint16
end
struct game.Grid
   cells: float[3][2]
end
return game
]]
    )
    local output, code = captureStatusAt(dir, "export-c -o game.h src/game.nupp game.Packed")
    assert(code ~= 0, "a bitfield struct is refused: " .. output)
    assert(
        output:find("game.nupp:3:", 1, true)
        and output:find("NUPP2203", 1, true)
        and output:find('field "ready" is a bitfield', 1, true),
        output
    )
    assert(not io.open(dir .. "/game.h", "rb"), "no header is written")
    local nested, nestedCode = captureStatusAt(dir, "export-c -o game.h src/game.nupp game.Grid")
    assert(nestedCode ~= 0 and nested:find('field "cells" is a nested array', 1, true), nested)
    require("helpers.scratchdir").remove(dir)
end

function M.exportCDerivesAValidGuardFromAnyPath()
    local dir = exportProject([[
local game = {}
struct game.Position
   x: float
   y: float
end
return game
]])
    local output, code = captureStatusAt(dir, "export-c -o 3d-game.h src/game.nupp game.Position")
    assert(code == 0, output)
    local header = assert(io.open(dir .. "/3d-game.h", "rb")):read("*a")
    assert(header:find("#ifndef NUPP_3D_GAME_H\n", 1, true), header:sub(1, 200))
    assert(
        os.execute(("cd '%s' && cc -std=c11 -fsyntax-only 3d-game.h"):format(dir)) == 0,
        "the guard is a C identifier"
    )
    require("helpers.scratchdir").remove(dir)
end

function M.exportCEmitsTheCanonicalTypedHeader()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir .. "/src"))
    local manifest = assert(io.open(dir .. "/nupp.lua", "wb"))
    manifest:write(
        [[return {
   include = {"src"},
   build = {entries = {"game"}, layoutTarget = "x86_64-unknown-linux-gnu"},
}
]]
    )
    manifest:close()
    local source = assert(io.open(dir .. "/src/game.nupp", "wb"))
    source:write(
        [[
local game = {}
struct game.Position
   x: float32
   y: float32
end
cdef function integrate(exclusive position: game.Position*?, dt: float32, enabled: boolean)
function game.run(): float32
   local positions = carray(game.Position, 1)
   positions[0].x = 1
   integrate(positions, 2, true)
   return positions[0].x
end
return game
]]
    )
    source:close()

    local output, ok = captureAt(dir, "export-c -o game.h src/game.nupp game.Position game.integrate")
    assert(ok, "export-c succeeds: " .. output)
    assert(output == "game.h\n", "the written path is reported: " .. output)
    local header = assert(io.open(dir .. "/game.h", "rb")):read("*a")
    assert(
        header:find("typedef struct nupp_4_game_8_Position_tag", 1, true),
        "the canonical ordinary-struct identity is emitted"
    )
    assert(
        header:find("void integrate(nupp_4_game_8_Position *position, float dt, bool enabled);", 1, true),
        "the public prototype remains typed"
    )
    assert(
        header:find("GAME_H_STATIC_ASSERT(offsetof(nupp_4_game_8_Position, y) == 4", 1, true),
        "every field offset is asserted"
    )

    assert(
        os.execute(("cd '%s' && cc -std=c11 -fsyntax-only game.h"):format(dir)) == 0,
        "an independent C compiler accepts the exported header"
    )
    assert(
        os.execute(("cd '%s' && c++ -x c++ -std=c++11 -pedantic-errors -fsyntax-only game.h"):format(dir)) == 0,
        "an independent C++ compiler accepts the exported header"
    )

    require("helpers.scratchdir").remove(dir)
end

function M.theBinaryHonoursColourFlagsOnRealDiagnostics()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local manifest = assert(io.open(dir .. "/nupp.lua", "wb"))
    manifest:write('return {include = {"."}}\n')
    manifest:close()
    local source = assert(io.open(dir .. "/bad.nupp", "wb"))
    source:write("local x: number = \"text\"\nreturn x\n")
    source:close()

    local forced = capture(("check --color=always '%s/bad.nupp'"):format(dir))
    assert(forced:find("\27[", 1, true), "--color=always colours even down a pipe: " .. forced)

    local refused = capture(("check --no-color '%s/bad.nupp'"):format(dir))
    assert(not refused:find("\27[", 1, true), "--no-color leaves no escapes: " .. refused)

    -- A pipe is not a terminal, so the default already writes plain text, and it
    -- must be exactly what --no-color wrote.
    local automatic = capture(("check '%s/bad.nupp'"):format(dir))
    assert(automatic == refused, "the default down a pipe is byte-identical to --no-color")
    assert(refused:find("NUPP", 1, true), "and it is still a diagnostic: " .. refused)

    local both = capture(("check --color=always --no-color '%s/bad.nupp'"):format(dir))
    assert(
        both:find("both asked for and refused", 1, true),
        "asking for colour and refusing it is a contradiction: " .. both
    )

    require("helpers.scratchdir").remove(dir)
end

-- A name checked against a set compiled into the binary, or against the argument
-- alone, is decidable from argv and so a usage error.
function M.namesDecidableFromTheArgumentsAreUsageErrors()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local file = assert(io.open(dir .. "/main.nupp", "wb"))
    file:write("local first = 1\nreturn first\n")
    file:close()
    local template, templateCode = captureStatusAt(dir, "init nosuchtemplate")
    assert(templateCode == 2, "an unknown built-in template is a usage error: " .. template)
    assert(template:find("the built-ins are app", 1, true), "and names the built-ins: " .. template)
    assert(template:find("Try 'nupp help init'", 1, true), "and points at the usage: " .. template)
    for _, name in ipairs({"1st", "end", "two words"}) do
        local rename, renameCode = captureStatusAt(dir, "lsp rename main.nupp 1 7 '" .. name .. "'")
        assert(renameCode == 2, name .. " is not an identifier, which argv decides: " .. rename)
    end
    local _, validCode = captureStatusAt(dir, "lsp rename main.nupp 1 7 second")
    assert(validCode == 0, "a valid identifier previews the rename")
    require("helpers.scratchdir").remove(dir)
end

-- `--version` is a spelling of the command rather than a second answer beside
-- it, so the two cannot disagree, and what they print is one line: an install
-- script and a packaging recipe both read it as one.
function M.theVersionFlagAndTheCommandPrintOneAgreedLine()
    local version = require("nupp.tools.version")
    local expected = "nupp " .. version.VERSION .. "\n"
    assert(capture("version") == expected, "the command prints the version: " .. capture("version"))
    assert(capture("--version") == expected, "and the flag prints the same: " .. capture("--version"))

    local decoded = json.decode(captureJson("--version --json"))
    assert(decoded.version == version.VERSION, "the flag reaches the command's own JSON, not a second rendering")
    assert(decoded.runtime and decoded.runtime ~= "", "which names the interpreter underneath")
end

function M.schemaStopsAtTheProgramBoundary()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local manifest = assert(io.open(dir .. "/nupp.lua", "wb"))
    manifest:write('return {include = {"."}}\n')
    manifest:close()
    local source = assert(io.open(dir .. "/main.nupp", "wb"))
    source:write("print((...))\n")
    source:close()

    local output, ok = captureAt(dir, "run main.nupp --schema")
    assert(ok and output == "--schema\n", "a program argument named --schema is preserved: " .. output)
    require("helpers.scratchdir").remove(dir)
end

-- A diagnostic may quote a byte that is not UTF-8, and JSON text is Unicode. The
-- report replaces it rather than raising, which lost every diagnostic in the run,
-- including the one about that byte.
function M.jsonReportsSurviveASourceByteThatIsNotUtf8()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local file = assert(io.open(dir .. "/bad.nupp", "wb"))
    file:write("local s = 1 \255\n")
    file:close()
    local output = captureJsonAt(dir, "check --json bad.nupp")
    require("helpers.scratchdir").remove(dir)
    local decoded = json.decode(output)
    assert(decoded and decoded.ok == false, "the report is JSON: " .. output)
    assert(#decoded.diagnostics > 0, "and carries the diagnostic: " .. output)
    assert(not output:find("\255", 1, true), "with the byte replaced")

    local report = require("nupp.tools.cli.report")
    local encoded = report.encode("a\255b\237\160\128c\240\159\152\128")
    assert(
        encoded == '"a\239\191\189b\239\191\189\239\191\189\239\191\189c\240\159\152\128"',
        "a stray byte and an encoded surrogate are each replaced, and a valid character kept: " .. encoded
    )
end

-- A program reads its arguments from `arg` as well as from its varargs, the way a
-- Lua script run by `luajit` does: `arg[0]` is the program and `arg[1]` its first
-- argument, not the compiler's own command line. A module the program requires is
-- still compiled while it runs, and that compile, comptime worker included, keeps
-- seeing the compiler's.
function M.runGivesTheProgramItsOwnArgTable()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local files = {
        ["nupp.lua"] = 'return {include = {"."}}\n',
        [
            "s.lua"
        ] = 'assert(require("io.cli").args == arg)\n' .. 'print(arg[0], arg[1], arg[2], #arg, select("#", ...))\n',
        [
            "v.nupp"
        ] = 'local args = io.cli.args\n'
        .. 'local library = require("io.cli")\n'
        .. 'assert(library.args == args and library ~= args)\n'
        .. 'local later = require("later")\n'
        .. 'assert(require("io.cli").args == args)\n'
        .. 'print(args[0], args[1], args[2], #args, later)\n',
        ["later.nupp"] = "local answer = comptime do\n    return 6 * 7\nend\n\nreturn answer\n",
    }
    for name, text in pairs(files) do
        local file = assert(io.open(dir .. "/" .. name, "wb"))
        file:write(text)
        file:close()
    end

    local output, ok = captureAt(dir, "run s.lua input.txt -v")
    assert(ok and output == "s.lua\tinput.txt\t-v\t2\t2\n", "a Lua program's arg: " .. output)
    output, ok = captureAt(dir, "run v.nupp input.txt -v")
    assert(ok and output == "v.nupp\tinput.txt\t-v\t2\t42\n", "a Nupp program's arg: " .. output)
    require("helpers.scratchdir").remove(dir)
end

-- A library error already names the tool, raised bare as `nupp: ...` or with a position
-- as `file:line: nupp: ...`; run puts `nupp:` only in front of a message that lacks it.
function M.runPrefixesAnErrorOnlyWhenItDoesNotNameNupp()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local files = {
        ["bare.lua"] = 'error("nupp: already named", 0)\n',
        ["placed.lua"] = 'error("nupp: already named")\n',
        ["plain.lua"] = 'error("plain failure", 0)\n',
    }
    for name, text in pairs(files) do
        local file = assert(io.open(dir .. "/" .. name, "wb"))
        file:write(text)
        file:close()
    end

    local output, code = captureStatusAt(dir, "run bare.lua")
    assert(code == 1 and output == "nupp: already named\n", output)
    output, code = captureStatusAt(dir, "run placed.lua")
    assert(code == 1 and output == "placed.lua:1: nupp: already named\n", output)
    output, code = captureStatusAt(dir, "run plain.lua")
    assert(code == 1 and output == "nupp: plain failure\n", output)
    require("helpers.scratchdir").remove(dir)
end

function M.lintsUsesDefaultsOutsideAConfiguredProject()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local output, ok = captureAt(dir, "lints")
    assert(ok, "the default lint catalogue needs no nupp.lua: " .. output)
    assert(output:find("unused-binding", 1, true), "the default catalogue is printed: " .. output)
    require("helpers.scratchdir").remove(dir)
end

-- A probe run as a program in a child process, with every compiler module the
-- launcher itself loaded forgotten first, so what the probe requires is all that
-- is loaded. The runtime's own native providers stay: they are not the
-- launcher's, and their bindings read them from `package.loaded` directly.
local function probeOutput(probe)
    local script = os.tmpname() .. ".lua"
    local file = assert(io.open(script, "wb"))
    -- Only Lua children inherit the generated module path of the test harness.
    file:write(
        "for name in pairs(package.loaded) do\n"
        .. "   if name:match('^nupp%.') and not name:match('^nupp%.runtime%.provider%.native') then\n"
        .. "      package.loaded[name] = nil\n"
        .. "   end\n"
        .. "end\n"
        .. (
            "if not rawget(_G, \"__nupp_load_image\") then\n" .. "   package.path = %q\n" .. "end\n"
        ):format(package.path) .. probe
    )
    file:close()
    local out = captureAt(HERE .. "/..", "run '" .. script .. "'")
    os.remove(script)

    return out
end

-- The registry's contract is that naming a command loads its grammar and nothing
-- heavier; the compiler it needs is required inside `run`. Checked in a fresh
-- process, since this one has long since loaded everything.
function M.aCommandModuleDoesNotLoadTheCompilerItRuns()
    local probe = [[
for _, name in ipairs({"lsp", "bc", "ast"}) do
   require("nupp.tools.cli." .. name)
end
for _, heavy in ipairs({"nupp.compiler.vm.programgraph", "nupp.tools.lsp",
      "nupp.compiler.syntax.lexer",
      "nupp.compiler.check", "nupp.compiler.syntax.parser"}) do
   if package.loaded[heavy] then print("loaded " .. heavy) end
end
print("done")
]]
    local out = probeOutput(probe)
    assert(out == "done\n", "requiring a command module loads its grammar, not the compiler:\n" .. out)
end

-- `nupp bc`: the core instructions a file lowers to, beside its source.

local BC_SOURCE = table.concat(
    {
        "local function scale(values: {number}, by: number): number",
        "    local total = 0",
        "    for _, value in ipairs(values) do",
        "        total = total + value * by",
        "    end",
        "",
        "    return total",
        "end",
        "",
        "return scale",
    },
    "\n"
) .. "\n"

local function bcProject(files)
    files["nupp.lua"] = 'return {include = {"."}}\n'
    return scratchdir.holding(files)
end

function M.bcListsTheInstructionsBesideTheSourceLines()
    local dir = bcProject({["sample.nupp"] = BC_SOURCE})
    local output, code = captureStatusAt(dir, "bc --width 120 sample.nupp")
    scratchdir.remove(dir)
    assert(code == 0, "a file that lowers is listed:\n" .. output)
    local body = output:match("\n( *4 | [^\n]*)\n")
    assert(body, "the fourth line is a row:\n" .. output)
    assert(body:find("total = total + value * by", 1, true), "holding its source: " .. body)
    assert(body:match(" | %d%d%d%d %u%a+ "), "beside an instruction: " .. body)
    assert(
        output:find("\n +| +| %d%d%d%d Mul ") or body:find(" Mul ", 1, true),
        "the multiplication is on it:\n" .. output
    )
    assert(output:match("\n *6 |\n"), "a blank line compiled to nothing:\n" .. output)
end

function M.bcJsonReportsTheCoreBackendByFunction()
    local dir = bcProject({["sample.nupp"] = BC_SOURCE})
    local output, ok = captureJsonAt(dir, "bc --json sample.nupp")
    scratchdir.remove(dir)
    assert(ok, "the listing succeeds:\n" .. output)
    local report = json.decode(output)
    assert(report.ok == true and report.file == "sample.nupp", output)
    assert(report.backend == "core", "the core lowered it: " .. tostring(report.backend))
    assert(#report.diagnostics == 0, output)
    local scale = nil
    for _, fn in ipairs(report.functions) do
        if fn.name == "scale" then
            scale = fn
        end
    end
    assert(report.functions[1].what == "chunk", "the chunk is listed first")
    assert(scale and scale.what == "function", "and the function by name")
    assert(scale.firstLine == 1 and scale.lastLine == 8, "with where it is defined")
    local onBody = false
    for index, ins in ipairs(scale.instructions) do
        assert(ins.pc == index - 1, "an instruction is numbered by its place")
        assert(ins.text:match("^%d%d%d%d (%S+)") == ins.op, "its text opens with its opcode: " .. ins.text)
        onBody = onBody or (ins.op == "Mul" and ins.line == 4)
    end
    assert(onBody, "the multiplication is on the loop body's line")
end

function M.bcRefusesAFileThatDoesNotCheck()
    local dir = bcProject({["broken.nupp"] = "local value: integer = \n"})
    local text, code = captureStatusAt(dir, "bc broken.nupp")
    local output, ok = captureJsonAt(dir, "bc --json broken.nupp")
    local _, missing = captureStatusAt(dir, "bc absent.nupp")
    scratchdir.remove(dir)
    assert(code == 1, "a file that does not lower is a failed attempt:\n" .. text)
    assert(text:find("broken.nupp:", 1, true), "said with where it stopped:\n" .. text)
    assert(not ok, "and under --json too")
    local report = json.decode(output)
    assert(report.ok == false and #report.functions == 0, output)
    assert(report.diagnostics[1].message:find("broken.nupp:", 1, true), "whose diagnostic says the same:\n" .. output)
    assert(missing == 1, "a file that is not there is a failed attempt")
end

function M.bcPublishesItsSchema()
    local schema = json.decode(captureJson("bc --schema"))
    assert(schema.properties.backend.enum[1] == "core", "the backend it reports is the core")
    local fn = schema.properties.functions.items.properties
    assert(fn.name and fn.what and fn.instructions.items.properties.line, "a function names itself and its lines")
end

function M.projectLoadingDoesNotLoadCodeGeneration()
    local probe = [[
require("nupp.tools.build.project")
for _, name in ipairs({"nupp.tools.hotsession", "nupp.tools.doc", "nupp.tools.build.package"}) do
    assert(not package.loaded[name], "loaded " .. name)
end
print("done")
]]
    local out = probeOutput(probe)
    assert(out == "done\n", "project checking loads code generation:\n" .. out)
end

function M.textAndJsonResolveByteOffsetsInEachSource()
    local report = require("nupp.tools.cli.report")
    local diagnostics = require("nupp.compiler.diagnostics")
    local dir = scratchdir.holding({["first.nupp"] = "one\r\nπ = x\r\n", ["other.nupp"] = "a\n\tdef"})
    local first, other = dir .. "/first.nupp", dir .. "/other.nupp"
    local note = {
        filename = first,
        offset = 11,
        length = 1,
        code = "NUPP2107",
        lint = "exhaustiveness",
        msg = "missing branch",
        severity = "note",
        related = {{filename = other, offset = 4, length = 3, message = "defined here"}}
    }
    local text, failed
    terminal.withcolormode("never", function()
        text, failed = diagnostics.render({note}, terminal.style(io.stderr))
    end)
    local jsonNote = report.diagnosticValues({note})[1]
    scratchdir.remove(dir)
    assert(not failed and jsonNote.severity == "note")
    assert(jsonNote.range.start.line == 2 and jsonNote.range.start.column == 6)
    local related = jsonNote.related[1].range.start
    assert(related.line == 2 and related.column == 2)
    local expected = first
        .. ":2:6: note: NUPP2107 exhaustiveness: missing branch\n"
        .. " 2 | π = x\n   |      ^\n"
        .. other
        .. ":2:2: note: defined here\n 2 | \tdef\n   | \t^~~\n"
    assert(text == expected, text)
    assert(note.line == nil and note.related[1].line == nil)
end

function M.rangelessDiagnosticsKeepTheErrorWithoutInventingALocation()
    local report = require("nupp.tools.cli.report")
    local diagnostics = require("nupp.compiler.diagnostics")
    local errors = {{offset = 0, msg = "no input"}}
    local text, failed
    terminal.withcolormode("never", function()
        text, failed = diagnostics.render(errors, terminal.style(io.stderr))
    end)
    assert(failed and text == "?:0:0: error: no input\n", text)
    assert(report.diagnosticValues(errors)[1].range == nil)
end

-- `--json` positions come from an index of where each line starts; a diagnostic
-- on the last line of a file, and one on the first, both have to land where the
-- text form would put them.
function M.jsonPositionsAreResolvedThroughALineIndex()
    local report = require("nupp.tools.cli.report")
    local path = os.tmpname()
    local file = assert(io.open(path, "wb"))
    file:write("first\nsecond line\n\nfourth\n")
    file:close()

    local function at(offset, length)
        local values = report.diagnosticValues({
            {filename = path, offset = offset, length = length, code = "NUPP0001", msg = "x", severity = "error"}
        })
        return values[1].range
    end

    local first = at(1, 5)
    assert(first.start.line == 1 and first.start.column == 1, "the first byte is 1:1")
    assert(first["end"].line == 1 and first["end"].column == 6, "and its end is on the same line")
    local second = at(7, 6)
    assert(second.start.line == 2 and second.start.column == 1, "the byte after a newline starts the next line")
    local blank = at(19, 0)
    assert(blank.start.line == 3 and blank.start.column == 1, "an empty line is a line")
    local last = at(25, 1)
    assert(
        last.start.line == 4 and last.start.column == 6,
        ("the last line resolves: got %d:%d"):format(last.start.line, last.start.column)
    )
    local past = at(27, 3)
    assert(
        past["end"].line == 5 and past["end"].column == 1,
        "a range running past the end stops at the byte after the text"
    )
    os.remove(path)
end

-- Every `.nupp` file is checked strictly, so an unknown name is reported whether
-- the file is named or found through the manifest; a `.lua` file is plain Lua
-- and is not. There is no flag that changes either.
function M.checkHoldsNuppFilesButNotLuaToTheStrictRules()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))

    local function write(name, text)
        local file = assert(io.open(dir .. "/" .. name, "wb"))
        file:write(text)
        file:close()
    end

    local function unknown(command, expected)
        local output = captureJsonAt(dir, command)
        local report = json.decode(output)
        assert(report.timing and report.timing.totalMs >= 0, "every check form reports timing: " .. output)
        assert(type(report.timing.compiledModules) == "number", "every check reports work count")
        local found = false
        for _, diagnostic in ipairs(report.diagnostics) do
            found = found or diagnostic.code == "NUPP2105"
        end
        assert(found == expected, command .. " reports the unknown name only in .nupp: " .. output)
        assert(report.ok == not expected, command .. ": " .. output)
    end

    for _, manifest in ipairs({false, true}) do
        if manifest then
            write("nupp.lua", 'return {include = {"."}}')
        end
        for _, extension in ipairs({".nupp", ".lua"}) do
            local name = "probe" .. extension
            write(name, "return missingForStrictCheck\n")
            unknown("check --json " .. name, extension == ".nupp")
            if manifest and extension ~= ".lua" then
                unknown("check --json", true)
            end
            os.remove(dir .. "/" .. name)
        end
    end
    write("probe.nupp", "return 1\n")
    local output, code = captureStatusAt(dir, "check --strict probe.nupp")
    assert(code == 2, "--strict is gone: " .. output)
    assert(output:find("unknown option --strict", 1, true), output)
    require("helpers.scratchdir").remove(dir)
end

function M.checkRefusesAManifestItCannotLoad()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local manifest = assert(io.open(dir .. "/nupp.lua", "wb"))
    manifest:write("return {\n")
    manifest:close()
    local file = assert(io.open(dir .. "/m.nupp", "wb"))
    file:write("module m\nexport = {}\n")
    file:close()
    local output, code = captureStatusAt(dir, "check m.nupp")
    assert(code == 1, "a broken manifest fails the check rather than " .. "checking the file standalone: " .. output)
    assert(output:find("cannot load nupp.lua", 1, true), "the load error is what is reported: " .. output)
    local report = json.decode(captureJsonAt(dir, "check --json m.nupp"))
    assert(
        report.ok == false and report.diagnostics[1].file == "nupp.lua",
        "--json carries the same failure as a diagnostic about the manifest"
    )
    os.remove(dir .. "/nupp.lua")
    local _, standalone = captureStatusAt(dir, "check m.nupp")
    assert(standalone == 0, "and without a manifest the file is checked on its own")
    require("helpers.scratchdir").remove(dir)
end

-- `--deny` refuses a lint for one run without moving the project's level, so one
-- project passes an ordinary check and fails a denying one, whether the project or
-- a file is asked about. A name that is no lint is a usage error, not a no-op.
function M.checkDenyRaisesALintForOneRun()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir .. "/src"))

    local function write(name, text)
        local file = assert(io.open(dir .. "/" .. name, "wb"))
        file:write(text)
        file:close()
    end

    write("nupp.lua", 'return {include = {"src"}}\n')
    write(
        "src/main.nupp",
        "local function pick(first: boolean, second: boolean): string\n"
        .. "    if first then\n        return \"first\"\n    else\n"
        .. "        if second then\n            return \"second\"\n        end\n    end\n"
        .. "    return \"neither\"\nend\n\nreturn pick\n"
    )
    for _, named in ipairs({"", " src/main.nupp"}) do
        local output, code = captureStatusAt(dir, "check" .. named)
        assert(code == 0, "a lint at its default level passes: " .. output)
        assert(output:find("warning: NUPP2510 else-if", 1, true), output)
        local denied, deniedCode = captureStatusAt(dir, "check --deny else-if" .. named)
        assert(deniedCode == 1, "a denied lint fails the run: " .. denied)
        assert(denied:find("error: NUPP2510 else-if", 1, true), denied)
        local report = json.decode((captureJsonAt(dir, "check --json --deny style" .. named)))
        assert(report.ok == false, "a category denies its lints")
        assert(report.diagnostics[1].code == "NUPP2510" and report.diagnostics[1].severity == "error")
        local again, againCode = captureStatusAt(dir, "check" .. named)
        assert(againCode == 0 and again:find("warning: NUPP2510", 1, true), "and the next run is unmoved: " .. again)
    end
    local unknown, code = captureStatusAt(dir, "check --deny no-such-lint")
    assert(code == 2, "an unknown lint is a usage error: " .. unknown)
    assert(unknown:find("no-such-lint names no lint or category", 1, true), unknown)
    require("helpers.scratchdir").remove(dir)
end

function M.initListsItsTemplatesAsJson()
    local output, ok = captureJsonAt(HERE, "init --list --json")
    assert(ok, "--list --json succeeds: " .. output)
    local report = json.decode(output)
    assert(report.ok and #report.templates >= 2, "every built-in is listed: " .. output)
    assert(report.templates[1].name and report.templates[1].kind == "builtin", "with its name and kind")
end

-- base-passes: this verifies the native launcher's existing doc JSON contract.
function M.docJsonNamesTheGeneratedMarkdown()
    local dir = scratchdir.holding({
        ["sample.nupp"] = "module sample\n--- A documented answer.\nexport const answer = 42\n",
    })
    local output, ok = captureJsonAt(dir, "doc --kind markdown -o api.md --json sample.nupp")
    local api = require("nupp.compiler.fs").readFile(dir .. "/api.md")
    scratchdir.remove(dir)

    assert(ok, "documenting a source file succeeds: " .. output)
    local report = json.decode(output)
    assert(report.ok and #report.diagnostics == 0, output)
    assert(report.kind == "markdown" and report.output == "api.md", output)
    assert(#report.files == 1 and report.files[1] == "api.md", output)
    assert(api and api:find("A documented answer.", 1, true), "the report names the generated API page")
end

function M.docJsonReportsEarlyConfigurationFailures()
    local output, code = captureStatusAt(HERE .. "/..", "doc --json --target definitely-missing")
    assert(code == 1, "an unknown documentation target must fail: " .. output)
    local report = json.decode(assert(output:match("({[^\n]+})"), "the JSON report is missing: " .. output))
    assert(report.ok == false, "the JSON report records the failure: " .. output)
    assert(report.output == "" and report.kind == "" and #report.files == 0, "the failed report has no outputs")
    assert(report.diagnostics[1].code == "NUPP0003", "and says which name the project does not define: " .. output)
    assert(not output:find("nupp: unknown", 1, true), "with nothing said twice on stderr: " .. output)
end

function M.ownershipAuditEnumeratesForeignContractsAndUnsafeSites()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local source = assert(io.open(dir .. "/surface.nupp", "wb"))
    source:write(
        table.concat(
            {
                "cdef function lookup(borrows key: const char*,",
                "   out value: voidptr* borrows (key)): int32",
                "cdef function visit(borrows values: const int32* countedBy(count), count: uint64)",
                "@unsafe do",
                "   local _, raw = lookup('key')",
                "   print(raw)",
                "   local text = 'key'",
                "   local bytes = ffi.cast<const uint8[?]>(text)",
                "   print(bytes[0])",
                "end",
                "local record Split left: integer right: integer end",
                "local sealed interface Splitter",
                "   @partition(left, right)",
                "   split: function(self: Splitter): Split",
                "end",
                "local record Resource name: string end",
                "local function close_resource(value: Resource) end",
                "local function open_resource(): affine(Resource, close_resource)",
                "   return Resource(name = 'audit')",
                "end",
                "local function use_resource()",
                "   local value = open_resource()",
                "   print(value.name)",
                "end",
                "",
            },
            "\n"
        )
    )
    source:close()

    local report = json.decode(captureJson(("ownership-audit --json '%s/surface.nupp'"):format(dir)))
    assert(#report.foreign == 2, "both foreign declarations are reported")
    assert(report.foreign[1].name == "lookup", "the trusted function is named")
    assert(report.foreign[1].parameters[1].contract == "borrows", "the pointer parameter contract survives checking")
    assert(#report.foreign[1].results == 1, "the derived pointer result is included")
    assert(
        report.foreign[2].countedBy[1].pointer == "values"
        and report.foreign[2].countedBy[1].count == "count"
        and report.foreign[2].countedBy[1].access == "read",
        "counted pointer relationships survive checking"
    )
    assert(report.foreign[2].zeroCount:find("calls once", 1, true), "the audit reports the foreign zero-count promise")
    assert(
        #report.unsafe == 3 and report.unsafe[1].line == 4,
        "the explicit unsafe boundary, operation, and contract are enumerable"
    )
    assert(report.unsafe[2].kind == "unchecked C memory indexing", "the report names the trusted raw operation")
    assert(
        report.unsafe[3].kind == "ownership contract: partitioned result fields",
        "the report names a trusted partition contract"
    )
    assert(report.regions == nil, "automatic regions remain opt-in")

    local regions = json.decode(captureJson(("ownership-audit --json --regions '%s/surface.nupp'"):format(dir))).regions
    assert(#regions == 1 and regions[1].owners[1].name == "value", "automatic cleanup sites are enumerable")
    assert(
        regions[1].id:find("function:", 1, true)
        and regions[1].activationOrder[1] == "value"
        and regions[1].cleanupOrder[1] == "value",
        "region identity and ordering are semantic and deterministic"
    )
    assert(regions[1].lowering == "general", "the audit reports the selected protected lowering")

    local schema = json.decode(captureJson("ownership-audit --schema"))
    assert(
        schema.properties.foreign and schema.properties.unsafe and schema.properties.regions,
        "the machine report has a discoverable schema"
    )
    require("helpers.scratchdir").remove(dir)
end

function M.ownershipAuditFindsInlineAssertionsAndAffineCResults()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local source = assert(io.open(dir .. "/inline.nupp", "wb"))
    source:write(
        table.concat(
            {
                "cdef function free(takes value: voidptr)",
                "cdef function acquire(size: uint64): affine(voidptr, free)",
                "local raw: voidptr",
                "local owner = @unsafe own.adopt<affine(voidptr, free)>(raw)",
                "local released = @unsafe own.release(owner)",
                "local read = @unsafe (nil as int32*)[0]",
                "return released",
                "",
            },
            "\n"
        )
    )
    source:close()

    local report = json.decode(captureJson(("ownership-audit --json '%s/inline.nupp'"):format(dir)))
    assert(
        #report.foreign == 2 and report.foreign[2].name == "acquire",
        "an affine C result is a trusted ownership contract"
    )
    assert(
        #report.foreign[2].results == 1 and report.foreign[2].results[1].type:find("affine(voidptr", 1, true),
        "the affine result is described"
    )
    assert(
        #report.unsafe == 4
        and report.unsafe[1].kind == "ownership assertion: adopt"
        and report.unsafe[2].kind == "ownership assertion: release",
        "inline ownership assertions are listed outside unsafe-do regions"
    )
    assert(report.unsafe[3].kind == "unchecked C memory indexing", "expression permission includes the read")
    assert(report.unsafe[4].kind == "unsafe assertion expression", "expression markers are enumerable")
    require("helpers.scratchdir").remove(dir)
end

function M.ownershipAuditReportsFilesItCannotAnalyze()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local broken = assert(io.open(dir .. "/broken.nupp", "wb"))
    broken:write("local =\n")
    broken:close()

    local syntax, syntaxCode = captureStatusAt(dir, "ownership-audit broken.nupp")
    assert(syntaxCode ~= 0, "unparseable input fails the audit")
    assert(syntax:find("broken.nupp:1", 1, true), "the parse failure names its source: " .. syntax)

    local missing, missingCode = captureStatusAt(dir, "ownership-audit absent.nupp")
    assert(missingCode ~= 0, "unreadable input fails the audit")
    assert(missing:find("cannot read absent.nupp", 1, true), "the read failure is reported: " .. missing)
    require("helpers.scratchdir").remove(dir)
end

-- The cli module's header example, checked from a directory outside the repository.
-- There io.cli comes from the sources the compiler carries rather than from
-- src/, and one module it imports was not carried, so loading it failed, every export
-- was dropped, and `@derive(cli.Arguments)` named no provider (ER-010).
function M.theCliHeaderExampleChecksOutsideTheRepository()
    local header = assert(io.open(HERE .. "/../src/io/cli.nupp", "rb")):read("*a")
    local example = assert(header:match("```nupp\n(.-)```"), "the module header carries an example")
    assert(example:find("@derive(cli.arguments)", 1, true), "the example derives through its direct CLI alias")
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local file = assert(io.open(dir .. "/main.nupp", "wb"))
    file:write(example)
    file:close()
    local output, code = captureStatusAt(dir, "check main.nupp")
    require("helpers.scratchdir").remove(dir)
    assert(code == 0, "the example checks outside the repository:\n" .. output)
end

-- The task-scopes guide's "fork inside a spawned child" and "first result wins"
-- patterns, checked cold in a project whose entry requires the module holding them.
-- A child body may borrow the scope that starts it (D-16), and the module is read
-- twice -- once as the entry's dependency, once as itself -- which must not carry
-- the first reading's captures into the second.
function M.aChildForkingOnItsOwnScopeChecksInAProject()
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir .. "/src"))

    local function write(name, text)
        local file = assert(io.open(dir .. "/" .. name, "wb"))
        file:write(text)
        file:close()
    end

    write("nupp.lua", 'return {include = {"src"}}\n')
    write(
        "src/jobs.nupp",
        table.concat(
            {
                "module jobs",
                "",
                "export function compress(name: string, path: string): integer",
                "    return #name + #path",
                "end",
                "",
                "export function probe(mirror: string): string?",
                "    return mirror ~= '' and mirror or nil",
                "end",
                "",
            },
            "\n"
        )
    )
    write(
        "src/scopes.nupp",
        table.concat(
            {
                "module scopes",
                "",
                "local jobs = require(\"jobs\")",
                "",
                "export function total(paths: {[string]: string}): integer",
                "    local sum: integer = 0",
                "    do local scope = coroutine.scope(limit = 4) ;",
                "        for name, path in pairs(paths) do",
                "            scope:spawn(function(): nil",
                "                const size = scope:work(name, path, jobs.compress):await()",
                "                sum = sum + size",
                "            end)",
                "        end",
                "    end",
                "    return sum",
                "end",
                "",
                "export function first(mirrors: {string}): string?",
                "    local winner: string? = nil",
                "    do local scope = coroutine.scope(limit = 4) ;",
                "        for _, mirror in ipairs(mirrors) do",
                "            if winner ~= nil then break end",
                "            scope:spawn(function(): nil",
                "                const answer = scope:work(mirror, jobs.probe):await()",
                "                if answer ~= nil and winner == nil then",
                "                    winner = answer",
                "                    scope:cancel(\"a mirror answered\")",
                "                end",
                "            end)",
                "        end",
                "    end",
                "    return winner",
                "end",
                "",
            },
            "\n"
        )
    )
    write(
        "src/main.nupp",
        table.concat(
            {
                "local scopes = require(\"scopes\")",
                "print(scopes.total({a = \"b\"}), scopes.first({\"m\"}))",
                "do local scope = coroutine.scope() ;",
                "    scope:spawn(function(): nil scope:cancel(\"done\") end)",
                "end",
                "",
            },
            "\n"
        )
    )
    local output, code = captureStatusAt(dir, "check")
    require("helpers.scratchdir").remove(dir)
    assert(code == 0, "both patterns check in a project:\n" .. output)
end

return M
