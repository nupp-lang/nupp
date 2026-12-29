-- Interpreter handlers derived from the bytecode step function
-- (nupp.runtime.core.gueststep): each derived opcode's graph is the step
-- function evaluated with the opcode known and the six handler arguments
-- unknown, calling the runtime's own guest-value operations under the
-- runtime's service closure. It verifies; for the handlers that call nothing
-- it is the graph the native build made of the shipped handler it replaced
-- (shippedhandlers.lua) up to value numbering; and its generated C leaves the
-- frame window, the context, the calls it makes, its result and its dispatch
-- as the shipped handler's C did, on the same frames.
local test = require("assert")
local paths = require("tests.helpers.paths")
local graph = require("nupp.compiler.vm.graph")
local service = require("nupp.compiler.vm.nativeservice")
local guestbuild = require("nupp.core.guestbuild")
local guestlayout = require("nupp.core.guestlayout")
local corebytecode = require("nupp.compiler.vm.corebytecode")
local coreform = require("nupp.compiler.pe.coreform")
local handlers = require("nupp.compiler.pe.handlers")
local handlergraph = require("nupp.compiler.cemit.handlergraph")
local fs = require("nupp.compiler.fs")
local sink = require("nupp.compiler.backend.nativegraph")
local allocate = require("nupp.compiler.backend.allocate")
local selector = require("nupp.compiler.backend.arm64.select")
local units = require("nupp.compiler.pe.units")
local basegraph = require("nupp.compiler.vm.nativegraph")
local cleanup = require("nupp.compiler.vm.nativecleanup")
local M = {}

local windows = package.config:sub(1, 1) == "\\"
local SOURCE = paths.root .. "/src/"
local DERIVED = {"Move", "Nil", "Not", "JmpIf", "JmpIfNot", "GetCell"}
-- The handlers that call no runtime function, whose graphs match exactly.
local STRAIGHT = {"Move", "Nil", "Not"}
-- The shipped handlers of DERIVED, as the native build lowered them before
-- the derived ones replaced them.
local SHIPPED = dofile(paths.tests .. "/compiler/pe/shippedhandlers.lua")
-- The handlers whose back edges will count toward tier-up, and what they
-- call there (nupp.runtime.core.tiering), which counts nothing until the
-- graph stage compiles. Their counter is exempt from the size
-- gate the shipped handlers set (Decision 13), and is measured instead.
local COUNTED = {Jmp = true, JmpIf = true, JmpIfNot = true}
local COUNTER = "nupp.runtime.core.tiering.backEdge"
local REPORT = paths.root .. "/build/pe-tierup-measure.md"

-- A uint64 constant `name` of runtime module `module`, from its source.
local function constant(module, name)
    local file = assert(io.open(SOURCE .. module:gsub("%.", "/") .. ".nupp", "rb"))
    local text = file:read("a")
    file:close()

    return tonumber((assert(text:match("export const " .. name .. ": uint64 = (%d+)ULL"), name)))
end

-- A value's text with tables by sorted key, functions and cycles left out:
-- how shippedhandlers.lua records a call's service declaration.
local function serialize(value, seen)
    local kind = type(value)
    if kind == "string" then
        return string.format("%q", value)
    elseif kind ~= "table" then
        return kind == "function" and "fn" or tostring(value)
    end
    seen = seen or {}
    if seen[value] then
        return "cycle"
    end
    seen[value] = true
    local keys = {}
    for key in pairs(value) do
        keys[#keys + 1] = key
    end
    table.sort(keys, function(a, b)
        return tostring(a) < tostring(b)
    end)
    local parts = {}
    for _, key in ipairs(keys) do
        parts[#parts + 1] = tostring(key) .. "=" .. serialize(value[key], seen)
    end
    seen[value] = nil

    return "{" .. table.concat(parts, ",") .. "}"
end

local function source(path)
    local file = assert(io.open(path, "rb"))
    local text = file:read("a")
    file:close()
    return text
end

local function modulePath(name)
    return SOURCE .. name:gsub("%.", "/") .. ".nupp"
end

local runtimeCache

-- The runtime's service closure as the native core build makes it: the step
-- function a root with the handler ABI.
local function runtime()
    if runtimeCache == nil then
        local fixtures, roots, handlerRoots = guestbuild.runtimeUnits(paths.root, false)
        runtimeCache = service.buildUnits(fixtures, roots, handlerRoots)
    end

    return runtimeCache
end

local cached

-- The step function's core form, from the tree the runtime's session checked.
local function step()
    if cached == nil then
        local tree = runtime().session.tree(handlers.STEP_MODULE)
        local m = coreform.desugar(tree.root, modulePath(handlers.STEP_MODULE))
        local constants = {}
        for _, name in ipairs(m.requires) do
            local ok, required = pcall(runtime().session.tree, name)
            if ok then
                constants[name] = coreform.exportedConstants(required.root)
            end
        end
        cached = {m = m, constants = constants, parsed = tree}
    end

    return cached
end

local function opcode(name)
    return corebytecode.describe(name).id
end

-- A handler's derived graph, by its opcode's name or its opcode byte.
local function derive(name)
    local s = step()
    local byte = type(name) == "number" and name or opcode(name)
    return handlers.derive(s.m, byte, runtime()).graph
end

-- A graph's text up to the numbering of its values and blocks: blocks in the
-- order the entry reaches them, values numbered as they are first defined,
-- constants by value and kind, contracts by what they declare. Without
-- `params`, block parameters and edge arguments are left out, and their count
-- is answered beside the text.
local function canonical(g, params)
    local carried = 0
    local names, blocks, order = {}, {}, {}
    for i = 1, #g.native.params do
        names[i] = "p" .. i
    end
    local count = 0

    local function name(id)
        if names[id] == nil then
            count = count + 1
            names[id] = "v" .. count
        end

        return names[id]
    end

    local function visit(id)
        if blocks[id] then
            return
        end
        blocks[id] = #order + 1
        order[#order + 1] = id
        for _, e in ipairs(g.blocks[id].term.edges or {}) do
            visit(e.target)
        end
    end

    visit(1)
    local lines = {}
    for _, id in ipairs(order) do
        local b = g.blocks[id]
        local list = {}
        for i, p in ipairs(b.params) do
            list[i] = params and name(p) .. ":" .. g.exactTypes[p] or g.exactTypes[p]
        end
        carried = carried + #b.params
        lines[#lines + 1] = "block " .. blocks[id] .. (params and "(" .. table.concat(list, ", ") .. ")" or "")
        for at, op in ipairs(b.op) do
            local args = {}
            for i, a in ipairs(b.args[at]) do
                if op == "NativeConstant" then
                    args[i] = tostring(math.tointeger(tonumber(a)) or a)
                elseif type(a) == "table" then
                    args[i] = "{" .. tostring(a.kind or a.class) .. "," .. tostring(a.class or a.result) .. "}"
                elseif type(a) == "number" and op ~= "NativeBoolean" then
                    args[i] = name(a)
                else
                    args[i] = tostring(a)
                end
            end
            local dst = b.dst[at] ~= 0 and name(b.dst[at]) .. ":" .. g.exactTypes[b.dst[at]] .. " = " or ""
            lines[#lines + 1] = "  " .. dst .. op .. "(" .. table.concat(args, ", ") .. ")"
        end
        local term = b.term
        local parts = {term.kind}
        if term.value then
            parts[#parts + 1] = name(term.value)
        end
        for _, a in ipairs(term.args or {}) do
            parts[#parts + 1] = name(a)
        end
        for _, e in ipairs(term.edges or {}) do
            local args = {}
            for i, a in ipairs(e.args) do
                args[i] = name(a)
            end
            parts[#parts + 1] = "->" .. blocks[e.target] .. (params and "(" .. table.concat(args, ", ") .. ")" or "")
        end
        lines[#lines + 1] = "  " .. table.concat(parts, " ")
    end

    return table.concat(lines, "\n"), carried
end

function M.printGraphs()
    if os.getenv("PEHANDLER_PRINT") then
        local out = {}
        for _, name in ipairs(DERIVED) do
            out[#out + 1] = name .. " derived\n" .. canonical(derive(name), true)
        end
        error(table.concat(out, "\n"))
    end
end

function M.stepOpcodesAreTheTablesNumbers()
    local s = step()
    local exported = coreform.exportedConstants(s.parsed.root)
    test.eq(exported.MOVE.value, opcode("Move"))
    test.eq(exported.NIL.value, opcode("Nil"))
    test.eq(exported.NOT.value, opcode("Not"))
    test.eq(exported.JMP_IF.value, opcode("JmpIf"))
    test.eq(exported.JMP_IF_NOT.value, opcode("JmpIfNot"))
    test.eq(exported.GET_CELL.value, opcode("GetCell"))
    test.eq(exported.K.value, opcode("K"))
    test.eq(exported.ADD.value, opcode("Add"))
    test.eq(exported.SUB.value, opcode("Sub"))
    test.eq(exported.LT.value, opcode("Lt"))
    test.eq(exported.LE.value, opcode("Le"))
    test.eq(exported.JMP.value, opcode("Jmp"))
    test.eq(exported.RET.value, opcode("Ret"))
end

function M.moveDecodesWritesAdvancesAndDispatches()
    local g = derive("Move")
    graph.verify(g)
    test.eq(g.native.abi, "handler")
    test.eq(#g.native.params, 6)
    test.eq(#g.blocks, 1, "Move is straight-line")
    local ops = {}
    for _, op in ipairs(g.blocks[1].op) do
        ops[op] = (ops[op] or 0) + 1
    end
    test.eq(ops.ProgramLoad, 2, "dst and src decoded")
    test.eq(ops.FrameSlotRead, 1)
    test.eq(ops.FrameSlotWrite, 1)
    test.eq(ops.IAdd, 1, "pc advanced")
    test.eq(g.blocks[1].term.kind, "dispatch")
end

-- The evaluator's frames and safepoints name values the graph stage renumbers,
-- so a handler graph that a compiler keeps or is sent carries none.
function M.derivedGraphsKeepNoneOfTheEvaluatorsRecords()
    for _, name in ipairs({"CallK", "Add", "Jmp"}) do
        local g = derive(name)
        test.eq(g.safepoints, nil, name)
        test.eq(g.frames, nil, name)
        for _, block in ipairs(g.blocks) do
            assert(block.frame == nil and block.region == nil and block.term.frame == nil, name)
        end
    end
end

-- Move is the shipped handler's graph exactly, block parameters included.
function M.derivedMoveIsTheShippedMove()
    test.eq(canonical(derive("Move"), true), SHIPPED.Move.exact)
end

-- Every derived handler that calls nothing makes the shipped handler's operations in
-- the shipped handler's blocks. The builder threads only the values a block reads, so a
-- derived handler carries no more block parameters, and fewer where the lowering
-- threads every live binding (Not's branch).
function M.straightHandlersAreTheShippedHandlersGraphs()
    for _, name in ipairs(STRAIGHT) do
        local derived = derive(name)
        graph.verify(derived)
        local mine, mineCarried = canonical(derived, false)
        test.eq(mine, SHIPPED[name].shape, name)
        test(mineCarried <= SHIPPED[name].carried, name .. " carries more block parameters")
    end
end

-- The runtime functions a graph calls, by qualified name, sorted.
local function callees(g)
    local found, seen = {}, {}
    for _, block in ipairs(g.blocks) do
        for at, op in ipairs(block.op) do
            if op == "NativeLeafCall" then
                local declaration = block.args[at][1]
                local name = declaration.moduleName .. "." .. declaration.name
                if not seen[name] then
                    seen[name] = true
                    found[#found + 1] = name
                end
            end
        end
    end
    table.sort(found)

    return table.concat(found, " ")
end

-- The dispatched handlers, by name: every handler a runtime dispatches.
local function dispatched()
    local names = guestbuild.dispatchedHandlers()
    table.sort(names)

    return names
end

-- A byte no opcode names and no arm takes, as Invalid is derived for.
local function unnamed()
    local covered = {}
    for _, byte in ipairs(handlers.covered(step().parsed)) do
        covered[byte] = true
    end
    local named = corebytecode.dispatchNames()
    for byte = 0, 255 do
        if not named[byte] and not covered[byte] then
            return byte
        end
    end
    error("every byte is an opcode")
end

-- An opcode the step function has no arm for records the invalid
-- instruction and fails, as the Invalid handler does.
function M.anOpcodeWithoutAnArmFails()
    local g = derive(unnamed())
    graph.verify(g)
    for _, block in ipairs(g.blocks) do
        test(block.term.kind == "nativeFail" or block.term.kind == "branch", block.term.kind)
    end
    test.eq(callees(g), "nupp.runtime.core.guestops.fail")
end

-- Every dispatched handler but Invalid has an arm, and each derives and
-- verifies as a graph the native service issued.
function M.everyDispatchedHandlerDerives()
    local covered = {}
    for _, byte in ipairs(handlers.covered(step().parsed)) do
        covered[byte] = true
    end
    local failed = {}
    for _, name in ipairs(dispatched()) do
        if name ~= "Invalid" then
            test(covered[opcode(name)], name .. " has no arm in the step function")
            local ok, problem = pcall(function()
                local g = derive(name)
                graph.verify(g)
                test.eq(g.native.abi, "handler", name)
                -- Only the counted handlers count and enter compiled code.
                if not COUNTED[name] then
                    test(not callees(g):find(COUNTER, 1, true), name .. " counts back edges")
                    for _, block in ipairs(g.blocks) do
                        test(block.term.kind ~= "enter", name .. " enters compiled code")
                    end
                end
            end)
            if not ok then
                failed[#failed + 1] = name .. ": " .. tostring(problem)
            end
        end
    end
    test(#failed == 0, table.concat(failed, "\n"))
end

-- Each runtime takes a dispatched handler by name: the step function derived
-- for that name's opcode, a core-only opcode's own id, and Invalid for a byte
-- no arm takes. A name with no arm is refused.
function M.everyDispatchedHandlerIsDerivedByName()
    for _, name in ipairs(dispatched()) do
        local byte = name == "Invalid" and unnamed() or opcode(name)
        local g = handlers.dispatched(runtime(), name)
        test.eq(canonical(g, true), canonical(derive(byte), true), name)
        -- The native backends select a failure exit only as the service
        -- issued it, with no evaluator metadata on it.
        for _, block in ipairs(g.blocks) do
            if block.term.kind == "nativeFail" then
                local ok, problem = pcall(service.isFailure, g, block.term)
                test(ok, name .. ": " .. tostring(problem))
            end
        end
    end
    local ok, problem = pcall(handlers.dispatched, runtime(), "NoSuchHandler")
    test(not ok and tostring(problem):find("no arm for NoSuchHandler", 1, true), tostring(problem))
end

-- A derived handler verifies and calls the runtime operations the shipped one
-- called, with the service declarations the shipped one's calls carried.
function M.derivedHandlersCallTheRuntimesOperations()
    for _, name in ipairs(DERIVED) do
        local derived = derive(name)
        graph.verify(derived)
        test.eq(derived.native.abi, "handler", name)
        local names, signatures = {}, {}
        for _, call in ipairs(SHIPPED[name].calls) do
            names[#names + 1] = call[1]
            signatures[call[1]] = call[2]
        end
        -- The counted handlers call the counter beside what the shipped
        -- ones called.
        if COUNTED[name] then
            names[#names + 1] = COUNTER
            table.sort(names)
        end
        test.eq(callees(derived), table.concat(names, " "), name)
        for _, block in ipairs(derived.blocks) do
            for at, op in ipairs(block.op) do
                if op == "NativeLeafCall" then
                    local declaration = block.args[at][1]
                    local qualified = declaration.moduleName .. "." .. declaration.name
                    test(declaration.service ~= nil, name)
                    if qualified ~= COUNTER then
                        test.eq(serialize(declaration.service), signatures[qualified], name .. " " .. qualified)
                    end
                end
            end
        end
    end
    test.eq(callees(derive("JmpIf")), "nupp.runtime.core.guestops.charge " .. COUNTER)
    test.eq(callees(derive("JmpIfNot")), "nupp.runtime.core.guestops.charge " .. COUNTER)
    test.eq(callees(derive("GetCell")), "nupp.runtime.core.guestops.cellHeader nupp.runtime.core.guestops.fail")
end

-- The harness: each handler runs on frames, contexts and instruction streams
-- over every case below, with a dispatch table whose every entry records where
-- the handler went and stand-ins for the runtime operations that record their
-- calls. Derived and shipped handlers must leave the same window, context,
-- service scope and calls, return the same word and dispatch the same way.
local HARNESS = [[
#include <stdio.h>
#include <string.h>
#include "nuppcore.h"

typedef uint64_t (NUPP_HANDLER *handler) (void *, void *, void *, void *, void *, void *);

static void *seen[6];
static int dispatched;
static char trace[4096];
static uint64_t chargeAnswer;
static int callFails;
static uint64_t cellHeaderBytes[4];
static uint64_t cellBody[1] = {0x1234ULL};
static uint8_t context[256];
static uint64_t scope[16];

#define CELL 0xfffc000000004000ULL
/* The instruction sits where both branch targets stay inside the stream. */
#define PC_AT 64

static void note (const char *text) {
  strncat(trace, text, sizeof trace - strlen(trace) - 1);
}

uint64_t guestops_charge (void *ctx, void *frame, void *pc, void *s) {
  char line[128];
  snprintf(line, sizeof line, "charge %d %d %d %d;", ctx == context, s == scope, (int)(*(uint8_t *)pc), frame != 0);
  note(line);
  if (callFails) {
    scope[ERROR_WORD] = 9;
  }
  return chargeAnswer;
}

void guestops_fail (void *ctx, void *frame, void *pc, uint64_t status, void *s) {
  char line[128];
  snprintf(line, sizeof line, "fail %d %llu %d %d %d;", ctx == context, (unsigned long long)status, s == scope,
           (int)(*(uint8_t *)pc), frame != 0);
  note(line);
  if (callFails) {
    scope[ERROR_WORD] = status;
  }
}

/* Tier-up's counter, which a context with no templates never calls. */
uint64_t tiering_backEdge (void *ctx, void *frame, void *pc, void *s) {
  char line[64];
  snprintf(line, sizeof line, "backEdge %d %d %d;", ctx == context, s == scope, frame != 0);
  note(line);
  (void)pc;
  return 0;
}

uint64_t guestops_cellHeader (uint64_t value) {
  char line[64];
  snprintf(line, sizeof line, "cell %llx;", (unsigned long long)value);
  note(line);
  return value == CELL ? (uint64_t)(uintptr_t)cellHeaderBytes : 0;
}

static NUPP_HANDLER uint64_t recorder (void *pc, void *regs, void *ints, void *floats, void *ctx, void *frame) {
  seen[0] = pc; seen[1] = regs; seen[2] = ints; seen[3] = floats; seen[4] = ctx; seen[5] = frame;
  dispatched = 1;
  return 7;
}

static const uint64_t words[] = {
  0x7ff9000000000000ULL, 0x7ffa000000000000ULL, 0x7ffb000000000000ULL, 0, 1, CELL,
  0x7ff8000000000000ULL, 0x123456789abcdef0ULL
};

/* One run's case: operands, branch displacement, budget and service state. */
typedef struct {
  int op, a, b;
  int32_t displacement;
  uint64_t remaining, status, cancelled;
} Case;

typedef struct {
  uint64_t regs[8], result, remaining, status, cancelled, error;
  intptr_t where[6];
  char trace[4096];
} Outcome;

static void run (handler h, const Case *c, Outcome *o) {
  static uint8_t code[128];
  static nupp_handler table[256];
  static uint64_t frame[16];
  uint8_t *at = code + PC_AT;
  memset(code, 0, sizeof code);
  at[0] = (uint8_t)c->op; at[1] = (uint8_t)c->a; at[2] = (uint8_t)c->b;
  memcpy(at + 4, &c->displacement, 4);
  for (int i = 0; i < 256; i++) {
    table[i] = recorder;
  }
  memset(context, 0, sizeof context);
  memset(scope, 0, sizeof scope);
  nupp_handler *pointer = table;
  void *service = scope;
  memcpy(context + NUPP_DISPATCH_TABLE, &pointer, sizeof pointer);
  memcpy(context + SERVICE_SCOPE, &service, sizeof service);
  memcpy(context + 0, &c->remaining, 8);
  memcpy(context + 8, &c->cancelled, 8);
  memcpy(context + 16, &c->status, 8);
  cellHeaderBytes[2] = (uint64_t)(uintptr_t)cellBody;
  for (int i = 0; i < 8; i++) {
    o->regs[i] = words[(i + c->a * 3 + c->b) % 8];
  }
  dispatched = 0;
  trace[0] = 0;
  memset(seen, 0, sizeof seen);
  o->result = h(at, o->regs, (void *)0x10, (void *)0x20, context, frame);
  memcpy(&o->remaining, context + 0, 8);
  memcpy(&o->cancelled, context + 8, 8);
  memcpy(&o->status, context + 16, 8);
  o->error = scope[ERROR_WORD];
  for (int i = 0; i < 6; i++) {
    o->where[i] = 0;
  }
  if (dispatched) {
    o->where[0] = (intptr_t)((uint8_t *)seen[0] - at) + 1000;
    o->where[1] = seen[1] == (void *)o->regs;
    o->where[2] = (intptr_t)seen[2];
    o->where[3] = (intptr_t)seen[3];
    o->where[4] = seen[4] == context;
    o->where[5] = seen[5] == frame;
  }
  memcpy(o->trace, trace, sizeof trace);
}

int main (void) {
  handler derived[] = {DERIVED};
  handler shipped[] = {SHIPPED};
  int codes[] = {CODES};
  static const int32_t displacements[] = {2, -3};
  static const uint64_t remainders[] = {0, 5, 0xffffffffffffffffULL};
  int failures = 0, runs = 0;
  for (unsigned k = 0; k < sizeof codes / sizeof codes[0]; k++) {
    for (int a = 0; a < 8; a++) {
      for (int b = 0; b < 8; b++) {
        for (int d = 0; d < 2; d++) {
          for (int r = 0; r < 3; r++) {
            for (int flags = 0; flags < 16; flags++) {
              Case c = {codes[k], a, b, displacements[d], remainders[r], (uint64_t)(flags & 1), (uint64_t)((flags >> 1) & 1)};
              static Outcome x, y;
              chargeAnswer = (flags >> 2) & 1;
              callFails = (flags >> 3) & 1;
              run(derived[k], &c, &x);
              run(shipped[k], &c, &y);
              runs++;
              if (memcmp(x.regs, y.regs, sizeof x.regs) != 0 || x.result != y.result || x.remaining != y.remaining
                  || x.status != y.status || x.cancelled != y.cancelled || x.error != y.error
                  || memcmp(x.where, y.where, sizeof x.where) != 0 || strcmp(x.trace, y.trace) != 0) {
                if (failures < 10) {
                  printf("opcode %d differs: a %d b %d d %d r %d flags %d: [%s] [%s]\n", codes[k], a, b, d, r, flags,
                         x.trace, y.trace);
                }
                failures++;
              }
            }
          }
        }
      }
    }
  }
  printf("runs %d failures %d\n", runs, failures);
  return failures != 0;
}
]]

local function write(path, text)
    local file = assert(io.open(path, "wb"))
    file:write(text)
    file:close()
end

function M.derivedHandlersRunThroughGeneratedCAsTheShippedOnesDo()
    if windows then
        return
    end
    local dir = os.tmpname()
    os.remove(dir)
    assert(require("nupp.compiler.fs").mkdir(dir))
    local parts, derived, shippedNames, codes, declarations = {'#include "nuppcore.h"'}, {}, {}, {}, {}
    for _, name in ipairs(DERIVED) do
        parts[#parts + 1] = handlergraph.emit(derive(name), "derived_" .. name)
        parts[#parts + 1] = SHIPPED[name].c
        derived[#derived + 1] = "derived_" .. name
        shippedNames[#shippedNames + 1] = "shipped_" .. name
        codes[#codes + 1] = tostring(opcode(name))
    end
    write(dir .. "/handlers.c", table.concat(parts, "\n"))
    for _, list in ipairs({derived, shippedNames}) do
        for _, name in ipairs(list) do
            declarations[
                #declarations + 1
            ] = "NUPP_HANDLER uint64_t " .. name .. " (void *, void *, void *, void *, void *, void *);"
        end
    end
    local layout = service.closure(runtime().catalog).layout
    local main = HARNESS:gsub("DERIVED", table.concat(derived, ", "))
        :gsub("SHIPPED", table.concat(shippedNames, ", "))
        :gsub("CODES", table.concat(codes, ", "))
    main = main:gsub(
        '#include "nuppcore.h"\n',
        function()
            return '#include "nuppcore.h"\n' .. table.concat(
                declarations,
                "\n"
            ) .. "\n#define SERVICE_SCOPE " .. tostring(
                step().constants["nupp.runtime.core.context"].SERVICE_SCOPE.value
            ) .. "\n#define ERROR_WORD " .. tostring(layout.offsets.error // 8) .. "\n"
        end,
        1
    )
    write(dir .. "/main.c", main)
    local include = paths.root .. "/native/corec"
    local built = os.execute(
        (
            "clang -std=c11 -O2 -Wall -Werror -Wno-unused-label -Wno-unused-but-set-variable -Wno-unused-parameter"
            .. " -I'%s' '%s/handlers.c' '%s/main.c' -o '%s/run' > '%s/build.log' 2>&1"
        ):format(include, dir, dir, dir, dir)
    )
    test(built == true or built == 0, "derived handler C builds: " .. source(dir .. "/build.log"))
    local pipe = assert(io.popen("'" .. dir .. "/run'"))
    local output = pipe:read("a")
    local ok = pipe:close()
    test(ok, output)
    test(output:find("failures 0", 1, true), output)
    require("tests.helpers.scratchdir").remove(dir)
end

-- The arms baseline stitching added derive, verify as issued, and dispatch
-- on more than one path: a metamethod call, a finalizer or a return resumes
-- another frame.
function M.theBaselineArmsDerive()
    graph.verify(derive("K"))
    for _, name in ipairs({"Add", "Sub", "Lt", "Le", "Jmp", "Ret"}) do
        local g = derive(name)
        graph.verify(g)
        local dispatches = 0
        for _, block in ipairs(g.blocks) do
            if block.term.kind == "dispatch" then
                dispatches = dispatches + 1
            end
        end
        test(dispatches > 1, name .. " dispatches on its paths")
    end
end

-- The states tier-up spells out are the service scope's.
function M.tieringsStatesAreTheServiceScopes()
    test.eq(constant("nupp.runtime.core.tiering", "UNASKED"), constant("nupp.runtime.core.guestscope", "JIT_UNASKED"))
    test.eq(constant("nupp.runtime.core.tiering", "OFF"), constant("nupp.runtime.core.guestscope", "JIT_OFF"))
end

-- The guards immediately around the step function's tier-up calls.
local function counterLines()
    local lines, n, previous = {}, 0, ""
    for line in (source(modulePath(handlers.STEP_MODULE)) .. "\n"):gmatch("([^\n]*)\n") do
        n = n + 1
        if line:match("^%s*local code = tiering%.backEdge%(") then
            assert(previous:match("^%s*if .- then$"), "tier-up call lacks a guard")
            lines[n - 1] = true
        end
        previous = line
    end

    return lines
end

-- Drops the `if` statements at `lines` from every statement list under
-- `node`, a core form: how many it dropped.
local function strip(node, lines, seen)
    if seen[node] then
        return 0
    end
    seen[node] = true
    local dropped = 0
    if #node > 0 then
        local kept = {}
        for _, item in ipairs(node) do
            if type(item) == "table" and item.kind == "if" and lines[item.line] then
                dropped = dropped + 1
            else
                kept[#kept + 1] = item
            end
        end
        for i = #node, 1, -1 do
            node[i] = nil
        end
        table.move(kept, 1, #kept, 1, node)
    end
    for _, item in ipairs(node) do
        if type(item) == "table" then
            dropped = dropped + strip(item, lines, seen)
        end
    end
    -- The fields that hold statements: a function's and a loop's body, an
    -- `if`'s arms and a loop's step.
    for _, key in ipairs({"body", "yes", "no", "step"}) do
        if type(node[key]) == "table" then
            dropped = dropped + strip(node[key], lines, seen)
        end
    end

    return dropped
end

-- A handler's ARM64 code from the owned backend, its callees lowered as
-- the unit runner lowers them (nupp.core.unitrunner): its instruction count.
local function instructions(g, name)
    local build = runtime()
    local owners, resolved = {}, {}
    for _, owner in ipairs(service.owners(build.catalog)) do
        owners[owner.scope.name .. "." .. owner.name] = owner
    end
    local scoped = cleanup.profile(basegraph)
    for _, block in ipairs(g.blocks) do
        for at, op in ipairs(block.op) do
            local declaration = op == "NativeLeafCall" and block.args[at][1]
            local callee = declaration and declaration.moduleName .. "." .. declaration.name
            if callee and not resolved[callee] then
                local owner = assert(owners[callee], callee)
                owner.nativeABI = owner.nativeABI or "leaf"
                local options = service.options(build.catalog, owner)
                local profile = service.needsCleanup(service.signature(owner, options)) and scoped or basegraph
                resolved[callee] = {graph = units.graph(owner, options, profile), owner = owner}
            end
        end
    end
    local f = sink.compilerGraph(
        g,
        name,
        build.session.module(handlers.STEP_MODULE).exports.step,
        resolved,
        build.session.module("nupp.runtime.core.context")
    ).machine

    return #selector.run(f, allocate.run(f, selector.target())).words
end

-- What the counter costs (Decision 13): each counted handler derived from
-- the step function as it is and with the counter's guarded statements
-- dropped, both lowered through the owned backend. The counter costs each
-- some instructions, and the report says how many.
function M.theCountersCostIsMeasured()
    local lines = counterLines()
    local s = step()
    local without = coreform.desugar(s.parsed.root, modulePath(handlers.STEP_MODULE))
    local guards = 0
    for _ in pairs(lines) do
        guards = guards + 1
    end
    test.eq(guards, 2, "Jmp's guard, and the one JmpIf and JmpIfNot share")
    test.eq(strip(without.functions, lines, {}), guards, "each guard dropped once")
    local rows = {
        "# Tier-up counter cost",
        "",
        "ARM64 instructions of each derived handler from the owned backend, with",
        "and without tier-up's counter (`pehandlertest`, theCountersCostIsMeasured).",
        "",
        "| handler | without the counter | with it | the counter |",
        "| --- | ---: | ---: | ---: |"
    }
    for _, name in ipairs({"Jmp", "JmpIf", "JmpIfNot"}) do
        local before = instructions(handlers.derive(without, opcode(name), runtime()).graph, name)
        local after = instructions(derive(name), name)
        test(after > before, name .. " counts its back edges")
        rows[#rows + 1] = ("| %s | %d | %d | %d |"):format(name, before, after, after - before)
    end
    assert(fs.mkdir(paths.root .. "/build") or fs.exists(paths.root .. "/build"))
    local file = assert(io.open(REPORT, "wb"))
    file:write(table.concat(rows, "\n") .. "\n")
    file:close()
end

-- `session` with some of its functions replaced, for a runtime that differs from a built
-- one in those alone.
local function sessionWith(session, changes)
    local changed = {}
    for name, value in pairs(session) do
        changed[name] = value
    end
    for name, value in pairs(changes) do
        changed[name] = value
    end

    return changed
end

-- `text` with `from` replaced, which it holds once.
local function swapped(text, from, to)
    local at, stop = text:find(from, 1, true)
    assert(at and not text:find(from, stop + 1, true), from)

    return text:sub(1, at - 1) .. to .. text:sub(stop + 1)
end

-- The typed step function takes over an instruction by having an arm of its number, once
-- the step function has none. Here LISTLEN takes the number Len leaves.
function M.aTypedHandlerTakesANumberTheStepFunctionLeaves()
    local fixtures, roots, handlerRoots = guestbuild.runtimeUnits(paths.root, false)
    -- The edited modules go under a source root of their own, each where its name says, so
    -- the project finds them by their names. It takes no source from its `build`.
    local scratch = require("tests.helpers.scratchdir")
    local include = fs.normalize(scratch.make())
    local len, listlen = opcode("Len"), opcode("LISTLEN")
    for _, fixture in ipairs(fixtures) do
        local text
        if fixture.moduleName == handlers.STEP_MODULE then
            text = swapped(source(fixture.path), "export const LEN = " .. len, "")
            text = swapped(text, "elseif opcode == LEN then", "elseif opcode == 256 then")
        elseif fixture.moduleName == handlers.TYPED_STEP_MODULE then
            text = swapped(source(fixture.path), " LISTLEN=" .. listlen .. " ", " LISTLEN=" .. len .. " ")
            text = swapped(text, "opcode == " .. listlen .. " then", "opcode == " .. len .. " then")
        end
        if text ~= nil then
            fixture.include = include
            fixture.path = ("%s/%s.nupp"):format(include, (fixture.moduleName:gsub("%.", "/")))
            assert(fs.mkdir(fs.dirname(fixture.path)) or fs.exists(fs.dirname(fixture.path)))
            local file = assert(io.open(fixture.path, "wb"))
            file:write(text)
            file:close()
        end
    end
    local moved = service.buildUnits(fixtures, roots, handlerRoots)

    local names, held = guestbuild.dispatchedHandlers(moved), {}
    for _, name in ipairs(names) do
        held[name] = true
    end
    test(not held.Len and held.Invalid, "the step function no longer handles Len")
    test.eq(#names, #guestbuild.dispatchedHandlers() - 1, "it handles every other instruction")
    local dispatch = guestlayout.dispatchNames(held, handlers.typedDispatch(moved))
    test.eq(dispatch[len + 1], "LISTLEN")
    test.eq(dispatch[listlen + 1], "Invalid")
    local g = handlers.dispatched(moved, "LISTLEN")
    graph.verify(g)
    test.eq(canonical(g, true), canonical(handlers.dispatched(runtime(), "LISTLEN"), true))
    local ok, problem = pcall(handlers.dispatched, moved, "Len")
    test(not ok and tostring(problem):find("no arm for Len", 1, true), tostring(problem))

    -- A number both have an arm for is refused.
    local both = sessionWith(moved.session, {
        tree = function(name)
            return (name == handlers.STEP_MODULE and runtime() or moved).session.tree(name)
        end
    })
    ok, problem = pcall(handlers.typedDispatch, {catalog = moved.catalog, session = both})
    test(not ok and tostring(problem):find("an id the step function handles", 1, true), tostring(problem))

    -- Without the step function, the typed one derives Invalid too.
    local alone = {
        catalog = moved.catalog,
        session = sessionWith(moved.session, {
            has = function(name)
                return name ~= handlers.STEP_MODULE and moved.session.has(name)
            end
        })
    }
    test.eq(table.concat(guestbuild.dispatchedHandlers(alone), " "), "Invalid")
    test.eq(handlers.moduleOf("Invalid", alone), handlers.TYPED_STEP_MODULE)
    test.eq(callees(handlers.dispatched(alone, "Invalid")), "nupp.runtime.core.guestops.fail")
    scratch.remove(include)
end

-- A guest's entry installs the typed handlers beside the others: its program is typed
-- wherever the compiler that built it is.
function M.aGuestDispatchesTypedOpcodes()
    local typed = handlers.typedDispatch(runtime())
    local names = guestbuild.dispatchedHandlers(runtime())
    for name in pairs(typed) do
        names[#names + 1] = name
    end
    local byName = {}
    for index, name in ipairs(names) do
        byName[name] = index * 4
    end
    local dispatch = guestlayout.dispatch(byName, typed)
    test.eq(#dispatch, 256)
    test(next(typed) ~= nil, "the typed step function has opcodes")
    for name, id in pairs(typed) do
        test.eq(dispatch[id + 1], byName[name], name)
        test(dispatch[id + 1] ~= byName.Invalid, name .. " is refused")
    end
    byName[next(typed)] = nil
    local ok, problem = pcall(guestlayout.dispatch, byName, typed)
    test(not ok and tostring(problem):find("has no handler", 1, true), tostring(problem))
    -- A program with an instruction the runtime lacks is refused before it runs.
    local program = {}
    for name, id in pairs(typed) do
        program[#program + 1] = {code = string.char(id) .. ("\0"):rep(15)}
    end
    guestlayout.requireHandlers(program, names, typed)
    ok, problem = pcall(guestlayout.requireHandlers, program, guestbuild.dispatchedHandlers(runtime()))
    test(not ok and tostring(problem):find("no handler for opcode", 1, true), tostring(problem))
end

return M
