-- Entering compiled code at an address (partial-evaluation compiler,
-- `baseline-enter`): a handler's `native.enter(address, pc, regs, ints,
-- floats, ctx, frame)` tail-calls the handler-ABI code at `address` with the
-- six handler arguments, so no native frame is nested per entry (runtime
-- contracts 5.1, 6.1). The handler is derived as the step function's are, from
-- a fixture beside it in the runtime's unit session (enter/nupp/core/
-- peenter.nupp), and enters through the owned backend, where stitched code
-- runs and exits to the interpreter at a pc, and through generated C, where
-- the code at the address follows the generated runtime's handler convention.
local test = require("assert")
local paths = require("helpers.paths")
local graph = require("nupp.compiler.vm.graph")
local service = require("nupp.compiler.vm.nativeservice")
local lower = require("nupp.compiler.vm.lower")
local nativegraph = require("nupp.compiler.vm.nativegraph")
local coreform = require("nupp.compiler.pe.coreform")
local handlers = require("nupp.compiler.pe.handlers")
local handlergraph = require("nupp.compiler.cemit.handlergraph")
local sink = require("nupp.compiler.s0.nativegraph")
local allocate = require("nupp.compiler.s0.allocate")
local selector = require("nupp.compiler.s0.select")
local harness = dofile(paths.tests .. "/compiler/pe/stitchharness.lua")
local M = {}

local FIXTURE = "nupp.core.peenter"
local FIXTURE_PATH = paths.root .. "/tests/compiler/pe/enter/nupp/core/peenter.nupp"
local FIELDS, quote = harness.FIELDS, harness.quote
-- `blr xN` and `br xN`, their register cleared.
local BLR, BR = 0xd63f0000, 0xd61f0000

local cached

-- The harness's runtime build with the fixture in it, and the fixture's
-- handler derived from that build.
local function entering()
    if cached then
        return cached
    end
    local s = harness.built({moduleName = FIXTURE, path = FIXTURE_PATH, include = "tests/compiler/pe/enter"})
    local m = coreform.desugar(s.build.session.tree(FIXTURE).root, FIXTURE_PATH)
    cached = {s = s, build = s.build, graph = handlers.derive(m, 0, s.build).graph}

    return cached
end

function M.theHandlerEndsInAnEntry()
    local g = entering().graph
    graph.verify(g)
    local entries = 0
    for _, block in ipairs(g.blocks) do
        test(block.term.kind ~= "dispatch", "an entry, not a dispatch")
        if block.term.kind == "enter" then
            entries = entries + 1
            test.eq(#block.term.args, 7, "the address and the six handler arguments")
            for i = 2, 7 do
                test.eq(block.term.args[i], i - 1, "handler argument " .. (i - 1) .. " passed through")
            end
        end
    end
    test.eq(entries, 1)
end

-- The native lowering of the checked fixture ends in the same entry.
function M.checkedSourceLowersToAnEntry()
    local e = entering()
    local owner = e.build.session.module(FIXTURE).exports.step
    local g = lower.functionGraph(owner, service.options(e.build.catalog, owner), nativegraph)
    graph.verify(g)
    local kinds = {}
    for _, block in ipairs(g.blocks) do
        kinds[#kinds + 1] = block.term.kind
        if block.term.kind == "enter" then
            test.eq(#block.term.args, 7)
        end
    end
    test.eq(table.concat(kinds, " "), "enter")
end

-- The handler's machine code from the owned backend.
local function machine()
    local e = entering()
    local stepOwner = e.build.session.module(handlers.STEP_MODULE).exports.step
    local context = e.build.session.module("nupp.runtime.core.context")
    local result = sink.compilerGraph(e.graph, "enter", stepOwner, nil, context)
    local target = selector.target()

    return selector.run(result.machine, allocate.run(result.machine, target))
end

function M.aHandlerEntersStitchedCodeThatExitsToTheInterpreterAtAPc()
    if not harness.arm64() or package.config:sub(1, 1) == "\\" then
        return
    end
    local code = machine()
    test.eq(#code.fixupName, 0, "the entry calls nothing")
    local branches = 0
    for _, word in ipairs(code.words) do
        test(word & 0xfffffc1f ~= BLR, "the entry calls through no register")
        branches = branches + (word & 0xfffffc1f == BR and 1 or 0)
    end
    test.eq(branches, 1, "the entry branches to the code")
    local s = entering().s
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. quote(dir)))
    local programs = harness.generate(5, 40)
    local interpreted = harness.runInterpreted(s, programs, dir)
    local entered = harness.runStitched(s, programs, dir, code.words)
    local exits = 0
    for p = 1, #programs do
        local row = entered[p][1]
        for f, field in ipairs(FIELDS) do
            test.eq(row[f], interpreted[p][1][f], ("program %d %s"):format(p, field))
        end
        if row[6] ~= 0 then
            exits = exits + 1
            test.eq(row[#FIELDS + 3], 0, ("program %d: the exit runs on the entry's stack"):format(p))
        end
    end
    test(exits > 0, "some program exits to the interpreter")
    os.execute("rm -rf " .. quote(dir))
end

local MAIN = [==[
#include <stdio.h>
#include "nuppcore.h"

NUPP_HANDLER uint64_t entering (void *, void *, void *, void *, void *, void *);

static void *seen[6];

NUPP_HANDLER static uint64_t entered (void *pc, void *regs, void *ints,
                                      void *floats, void *ctx, void *frame) {
  seen[0] = pc, seen[1] = regs, seen[2] = ints;
  seen[3] = floats, seen[4] = ctx, seen[5] = frame;
  return 42;
}

int main (void) {
  char words[6][16];
  void *ints[2] = {(void *)entered, 0};
  uint64_t result = entering(words[0], words[1], ints, words[3], words[4],
                             words[5]);
  int failures = result != 42 || seen[0] != words[0] || seen[1] != words[1]
                 || seen[2] != ints || seen[3] != words[3]
                 || seen[4] != words[4] || seen[5] != words[5];
  printf("failures %d\n", failures);
  return failures;
}
]==]

function M.generatedCEntersThroughTheRuntimesHandlerConvention()
    if package.config:sub(1, 1) == "\\" then
        return
    end
    local c = handlergraph.emit(entering().graph, "entering")
    test(c:find("NUPP_MUSTTAIL return NUPP_ENTER(", 1, true), c)
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. quote(dir)))
    harness.write(dir .. "/handler.c", '#include "nuppcore.h"\n' .. c)
    harness.write(dir .. "/main.c", MAIN)
    local status, text = harness.shellRun(
        (
            "clang -std=c11 -O2 -Wall -Werror -Wno-unused-label -Wno-unused-parameter -I%s %s %s -o %s"
        ):format(
            quote(paths.root .. "/native/corec"),
            quote(dir .. "/handler.c"),
            quote(dir .. "/main.c"),
            quote(dir .. "/run")
        )
    )
    test(status == 0, "the entering handler's C builds: " .. text)
    local ran, output = harness.shellRun(quote(dir .. "/run"))
    test(ran == 0 and output:find("failures 0", 1, true), output)
    os.execute("rm -rf " .. quote(dir))
end

return M
