-- Runs the program a project fixture builds, apart from the fixture itself: this
-- starts the built binary, which is the one start the project suites that only
-- build and inspect do not need.
local fixture = require("helpers.projectfixture")
local process = require("nupp.compiler.process")

-- Loads an output tree in a fresh interpreter and reports what its entry module
-- answered. The tree is named absolutely and the working directory is somewhere
-- else, so no part of the answer can come from where the process was started.
local function answerFrom(dir)
    local manifest = fixture.read(dir .. "/nupp.lua")
    local program, replaced = manifest:gsub(
        'entries%s*=%s*{%s*"main"%s*}',
        'kind = "binary", stub = "nupp", entries = {"answer"}',
        1
    )
    assert(replaced == 1, "the manifest builds main: " .. manifest)
    fixture.write(dir .. "/nupp.lua", program)
    fixture.write(dir .. "/src/answer.nupp", "print(\"VALUE \" .. tostring(require(\"main\")))\n")
    local diagnostics = {}
    local built = fixture.project.build(dir, {diagnostics = diagnostics})
    fixture.write(dir .. "/nupp.lua", manifest)
    os.remove(dir .. "/src/answer.nupp")
    if built ~= 0 then
        return "the program did not build: " .. tostring(diagnostics[1] and diagnostics[1].message)
    end
    local code, out = process.capture({dir .. "/out/" .. fixture.executableName("binary")}, {cwd = dir})
    if code ~= 0 then
        return out or ""
    end

    return out:match("VALUE ([^\r\n]+)") or out
end

return {answerFrom = answerFrom}
