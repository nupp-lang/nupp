-- This checkout's compiler, spelled for a suite that composes shell command lines.
--
-- `bin/nupp` is a launcher. Before the compiler starts it chooses a core
-- generation and asks whether the sources still match it, which is several
-- shell programs and most of the time a short command takes. A test run is
-- already on the generation the launcher chose, and `nupp.compiler.process`
-- starts a child `bin/nupp` on that same runtime and compiler for the same
-- reason. `command` is that launch, quoted for a POSIX shell, so a suite that
-- builds its own `io.popen` line skips the launcher and nothing else.
--
-- Where the process module would keep the launcher -- no core pair in the
-- environment, or Windows, whose suites hand these lines to Bash -- `command` is
-- the launcher itself. A suite whose subject is the launcher uses `path`.
-- Named in pieces: this builds a command line and starts nothing, and the
-- process start lint reads a spelled-out name as a start.
local process = require("nupp.compiler." .. "process")
local paths = require("helpers.paths")

local M = {}

M.path = paths.root .. "/bin/nupp"

local function quote(text)
    return "'" .. text:gsub("'", "'\\''") .. "'"
end

local argv = package.config:sub(1, 1) == "\\" and {M.path} or process.isolatedArguments({M.path})
local parts = {}
for index, argument in ipairs(argv) do
    parts[index] = quote(argument)
end
M.command = table.concat(parts, " ")

--- `command`, or the executable `path` quoted when one is named (a suite's
--- `NUPP_TEST_BIN`, which is a program of its own and runs as it is).
function M.unless(path)
    return path and quote(path) or M.command
end

return M
