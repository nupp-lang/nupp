-- Publishing compiled code at run time (partial-evaluation compiler, Decision
-- 12): a running program, built as a runtime unit
-- (publish/nupp/core/publishunits.nupp), installs compiled code through the
-- bridge's code-publication export, runs it, and frees it, while the
-- collector traces the code's owner. The code is a program the graph stage
-- compiled, with the interpreter it leaves to. It agrees with the shipped
-- interpreter's handlers, and without NUPP_CORE_JIT=1 the bridge's no-JIT
-- gate refuses to publish it.
local test = require("assert")
local paths = require("helpers.paths")
local runner = require("nupp.core.unitrunner")
local sharedcache = require("nupp.core.sharedcache")
local process = require("nupp.compiler.process")
local targetlayout = require("nupp.compiler.targetlayout")
local harness = dofile(paths.tests .. "/compiler/pe/codeharness.lua")
local M = {}

local FIELDS, quote = harness.FIELDS, harness.quote
-- publishunits.nupp's answer when the bridge refuses the code.
local REFUSED = 1000000

local function unit(dir)
    local fixtures = {
        {
            moduleName = "nupp.core.publishunits",
            path = paths.root .. "/tests/compiler/pe/publish/nupp/core/publishunits.nupp",
            include = "tests/compiler/pe/publish"
        },
        {
            moduleName = "nupp.core.unitentry",
            path = paths.root .. "/tests/core/units/nupp/core/unitentry.nupp",
            include = "tests/core/units"
        }
    }
    local built = runner.build(
        fixtures,
        {{"nupp.core.publishunits", "run", 1, "input"}},
        "normal",
        sharedcache.directory("kernels")
    )
    local path = dir .. "/publish.bundle"
    harness.write(path, built.bundle)

    return path
end

-- The unit's input for `program`: its compiled code, what it runs on, and
-- the interpreter's answer for it. Answers whether the program has
-- compiled code as its second result.
local function inputFor(s, program, expected)
    local compiled = harness.compiled(s, program)
    local code = harness.image(s, compiled and {code = compiled, entry = 0}, program.code)
    code = code .. string.rep("\0", -#code % 8)
    local head = {0, #code, harness.SCRATCH}
    for _, value in ipairs(harness.inputOf(program)) do
        head[#head + 1] = value
    end
    for f = 1, #FIELDS do
        head[#head + 1] = expected[f]
    end

    return harness.words(head) .. code, compiled ~= nil
end

local function answer(tool, bundle, input, jit)
    harness.write(bundle .. ".in", input)
    local status, text = harness.shellRun(
        (
            "%s %s %s %s %s"
        ):format(
            jit and "NUPP_CORE_JIT=1" or "env -u NUPP_CORE_JIT",
            quote(tool),
            quote(bundle),
            quote(bundle .. ".in"),
            quote(bundle .. ".out")
        )
    )
    test(status == 0, "the unit on the bridge: " .. text)
    local out = harness.unwords(harness.source(bundle .. ".out"))
    test.eq(out[2], 0, "the unit raised")

    return out[1]
end

function M.aRunningProgramInstallsRunsAndFreesCompiledCode()
    if not harness.arm64() or package.config:sub(1, 1) == "\\" then
        return
    end
    local s = harness.built()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. quote(dir)))
    local programs = harness.generate(11, 24)
    local interpreted = harness.runInterpreted(s, programs, dir)
    local bundle, tool = unit(dir), harness.bridge()
    local compiled = 0
    for p, program in ipairs(programs) do
        local input, has = inputFor(s, program, interpreted[p][1])
        compiled = compiled + (has and 1 or 0)
        test.eq(answer(tool, bundle, input, true), 0, ("program %d"):format(p))
        if p == 1 then
            test.eq(answer(tool, bundle, input, false), REFUSED, "the no-JIT gate is the default")
            local wrong = table.move(interpreted[p][1], 1, #FIELDS, 1, {})
            wrong[9] = wrong[9] ~ 1
            test.eq(answer(tool, bundle, inputFor(s, program, wrong), true), 1, "the unit compares what the code left")
        end
    end
    test(compiled > #programs // 2, "most programs start in compiled code, not " .. compiled)
    os.execute("rm -rf " .. quote(dir))
end

-- base-passes: this case runs in the dedicated Linux x64 CI job.
function M.anX64TierUpRequestPublishesItsCode()
    local target = targetlayout.hostKey()
    if target ~= "x86_64-unknown-linux-gnu" and target ~= "x86_64-pc-windows-msvc" then
        return
    end
    -- Index only the fixture when compiling the probe. It loads the
    -- checked runtime sources through NUPP_COMPILER_ROOT.
    local directory = paths.absoluteTests .. "/compiler/pe/publish"
    local script = "nupp/core/x64publication.nupp"
    local status, output = process.captureIsolated({paths.root .. "/bin/nupp", "run", script}, {
        cwd = directory,
        env = {NUPP_CORE_JIT = "1", NUPP_COMPILER_ROOT = paths.root},
        timeoutMs = 600000
    })
    test.eq(status, 0, output)
    test.contains(output, "published x86-64 graph bytes")
end

-- base-passes: this bridge case runs on x86-64.
function M.anX64GuestRunsACheckedProgram()
    local target = targetlayout.hostKey()
    if target ~= "x86_64-unknown-linux-gnu" and target ~= "x86_64-pc-windows-msvc" then
        return
    end
    local build = dofile(paths.tests .. "/compiler/pe/x64guestharness.lua")
    local fixture = build(paths.root, target)
    local bundle = os.tmpname()
    local input, output = bundle .. ".in", bundle .. ".out"
    harness.write(bundle, (fixture.emit()))
    harness.write(input, "")
    local status, text = process.captureIsolated({harness.bridge(), bundle, input, output}, {
        cwd = paths.root,
        timeoutMs = 600000
    })
    local answer = status == 0 and harness.source(output)
    os.remove(output)
    os.remove(input)
    os.remove(bundle)
    test.eq(status, 0, text)
    test.eq(answer, harness.words({0x7ffb000000000000}), "the checked guest returns true")
end

return M
