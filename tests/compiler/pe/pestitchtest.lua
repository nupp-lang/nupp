-- Baseline stitching: per-opcode code templates, lowered through the owned
-- backend from the handlers the step function derives, are copied and patched
-- into one handler-ABI function per program. The stitched function runs
-- through the bridge's bundle loader and agrees with the shipped interpreter's
-- handlers, run as generated C, on every generated program.
local test = require("assert")
local paths = require("helpers.paths")
local arm = require("nupp.compiler.s0.arm64")
local codetemplate = require("nupp.compiler.pe.codetemplate")
local loader = require("nupp.compiler.pe.templateloader")
local stitcher = require("nupp.compiler.pe.stitch")
local harness = dofile(paths.tests .. "/compiler/pe/stitchharness.lua")
local M = {}

local DERIVED, CALLEES, FIELDS, HALT = harness.DERIVED, harness.CALLEES, harness.FIELDS, harness.HALT
local built, opcode, encode, quote = harness.built, harness.opcode, harness.encode, harness.quote

function M.templatesHaveTheirHoles()
    local s = built()
    for _, name in ipairs(DERIVED) do
        local t = s.templates[opcode(name)]
        test(#t.words > 0, name)
        local used = {}
        for _, site in ipairs(t.sites) do
            used[site.operand] = true
        end
        for k in ipairs(t.operands) do
            test(used[k], name .. " operand " .. k .. " has a hole")
        end
    end
    test.eq(#s.templates[opcode("Move")].continuations, 1)
    -- Its fallthrough, its branch, and the header tier-up enters, which in
    -- stitched code continues there; the charge, and tier-up's counter.
    test.eq(#s.templates[opcode("JmpIf")].continuations, 3)
    test.eq(#s.templates[opcode("JmpIf")].calls, 2)
    test.eq(#s.templates[opcode("GetCell")].calls, 2)
end

local function copy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[k] = copy(v)
    end

    return out
end

local function refused(t, expect, reason)
    local ok, err = pcall(loader.loadCode, t, expect)
    test(not ok, reason .. ": the template loaded")
    test(tostring(err):find(reason, 1, true) ~= nil, "refused for " .. tostring(err) .. ", not " .. reason)
end

function M.theLoaderRefusesTemplatesTheStitcherCouldNotFill()
    local s = built()
    local code = opcode("JmpIf")
    local expect = {opcode = code, callees = CALLEES}
    local t = s.templates[code]
    refused(t, {opcode = opcode("Move"), callees = CALLEES}, "code template of another opcode")
    refused(t, {opcode = code, callees = {}}, "a call of a function the loader does not bind")
    local site = copy(t)
    site.words[site.sites[1].word + 2] = site.words[site.sites[1].word + 2] ~ (1 << 5)
    refused(site, expect, "a site that is not its operand's hole")
    local moved = copy(t)
    moved.sites[1].operand = #moved.operands + 1
    refused(moved, expect, "a site of no operand")
    local wide = copy(t)
    wide.operands[1].offset = 16
    refused(wide, expect, "operand outside its instruction")
    local continuation = copy(t)
    continuation.words[continuation.continuations[1].word] = arm.ret(30)
    refused(continuation, expect, "a continuation that is not its branch")
    local away = copy(t)
    away.words[#away.words + 1] = arm.b(-4 * (#away.words + 1))
    refused(away, expect, "a branch out of the template")
    local indirect = copy(t)
    indirect.words[#indirect.words + 1] = arm.br(9)
    refused(indirect, expect, "an indirect branch that is not a hole")
    local relative = copy(t)
    relative.words[#relative.words + 1] = arm.adr(9, 0)
    refused(relative, expect, "a read relative to the code")
    local stray = copy(t)
    stray.words[#stray.words + 1] = arm.movk(64, 9, codetemplate.OPERAND[4], 3)
    refused(stray, expect, "an operand marker outside its hole")
    local ok = pcall(stitcher.stitch, {[code] = t}, string.rep("\0", 16), 0, 0, s.dispatch)
    test(not ok, "the stitcher takes only published templates")
end

function M.stitchedCodeLeavesOnlyThroughItsExits()
    local s = built()
    local program = encode({
        {op = opcode("Not"), a = 1, b = 0},
        {op = opcode("JmpIfNot"), a = 1, d = -2},
        {op = opcode("Move"), a = 2, b = 1},
        {op = HALT}
    })
    local stitched = stitcher.stitch(s.handles, program, 0, 3, s.dispatch)
    test.eq(stitched.entry, 0)
    test.eq(#stitched.exits, 1, "the one instruction no template covers")
    test.eq(stitched.exits[1].index, 3)
    local branches = 0
    for at, word in ipairs(stitched.words) do
        if word == codetemplate.BR_X16 then
            branches = branches + 1
            test(at == stitched.exits[1].word + 5, "an indirect branch outside the exit")
        end
    end
    test.eq(branches, 1)
end

function M.stitchedProgramsAgreeWithInterpretation()
    if not harness.arm64() or package.config:sub(1, 1) == "\\" then
        return
    end
    local s = built()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. quote(dir)))
    local programs = harness.generate(7, 120)
    local interpreted = harness.runInterpreted(s, programs, dir)
    local stitched = harness.runStitched(s, programs, dir)
    test.eq(#interpreted, #programs)
    for p = 1, #programs do
        test.eq(#stitched[p], 1, "one run")
        test.eq(#interpreted[p], 1, "one run")
        for f, field in ipairs(FIELDS) do
            test.eq(stitched[p][1][f], interpreted[p][1][f], ("program %d %s"):format(p, field))
        end
    end
    os.execute("rm -rf " .. quote(dir))
end

return M
