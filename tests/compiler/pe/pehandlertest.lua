-- Interpreter handlers derived from the bytecode step function
-- (nupp.runtime.core.gueststep): each derived opcode's graph is the step
-- function evaluated with the opcode known and the six handler arguments
-- unknown. It verifies, it is the graph the checked lowering makes of the
-- shipped handler (nupp.runtime.core.guesthandlers) up to value numbering,
-- and its generated C does what the shipped handler's does on the same frames.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("helpers.fragment")
local environment = require("nupp.compiler.project.env")
local paths = require("helpers.paths")
local graph = require("nupp.compiler.vm.graph")
local nativegraph = require("nupp.compiler.vm.nativegraph")
local opcodes = require("nupp.compiler.vm.opcodes")
local coreform = require("nupp.compiler.pe.coreform")
local handlers = require("nupp.compiler.pe.handlers")
local handlergraph = require("nupp.compiler.cemit.handlergraph")
local M = {}

local windows = package.config:sub(1, 1) == "\\"
local SOURCE = paths.root .. "/src/"
local DERIVED = {"Move", "Nil", "Not"}
local env = environment.new(paths.root, {cache = false, config = {include = {"src"}}})

local function source(path)
    local file = assert(io.open(path, "rb"))
    local text = file:read("a")
    file:close()
    return text
end

local function modulePath(name)
    return SOURCE .. name:gsub("%.", "/") .. ".nupp"
end

local function checked(name)
    local path = modulePath(name)
    local parsed = parser.parse(source(path), path)
    test.eq(#parsed.errors, 0, name .. " syntax")
    for _, diagnostic in ipairs(checker.check(parsed, path, env)) do
        test(diagnostic.severity ~= "error", name .. ": " .. diagnostic.code .. ": " .. diagnostic.msg)
    end

    return parsed
end

local cached

-- The step function's core form and the constants of the modules it requires.
local function step()
    if cached == nil then
        local parsed = checked(handlers.STEP_MODULE)
        local m = coreform.desugar(parsed.root, modulePath(handlers.STEP_MODULE))
        local constants = {}
        for _, name in ipairs(m.requires) do
            local path = modulePath(name)
            local file = io.open(path, "rb")
            if file then
                file:close()
                constants[name] = coreform.exportedConstants(parser.parse(source(path), path).root)
            end
        end
        cached = {m = m, constants = constants, parsed = parsed}
    end

    return cached
end

local function opcode(name)
    for index, candidate in ipairs(opcodes.names()) do
        if candidate == name then
            return index - 1
        end
    end
    error("no opcode " .. name)
end

local function derive(name)
    local s = step()
    return handlers.derive(s.m, opcode(name), s.constants).graph
end

local shippedCache

-- The shipped handlers lowered with the handler ABI, as the native lowering
-- lowers them, given the exported constants of the modules they read.
local function shipped(name)
    if shippedCache == nil then
        shippedCache = {}
        local moduleName = "nupp.runtime.core.guesthandlers"
        local parsed = checked(moduleName)
        -- Under a test module name: graphs of the runtime's own guest
        -- module are issued only through the closed native construction,
        -- which this comparison of one handler's lowering does not need.
        local scope = {
            name = "pehandlertest.guesthandlers",
            path = modulePath(moduleName),
            functions = {},
            exports = {}
        }
        for _, block in ipairs(parsed.root.blocks) do
            for _, stat in ipairs(block.stats) do
                local node = stat.kind == "exportStmt" and stat.stat or stat
                if node and node.kind == "funcStmt" then
                    local body = node.body
                    local kinds = {}
                    for index, parameter in ipairs(body.params) do
                        kinds[index] = parameter.type.resolvedType.tag
                    end
                    local result = body.signatureType.rets[1] and body.signatureType.rets[1].tag
                    local fn = {
                        name = node.name.base.text,
                        node = node,
                        body = body,
                        scope = scope,
                        paramKinds = kinds,
                        resultKind = result
                    }
                    scope.functions[fn.name] = fn
                    scope.exports[fn.name] = fn
                end
            end
        end
        local modules = {[moduleName] = scope}
        for module, constants in pairs(step().constants) do
            local texts = {}
            for constant, known in pairs(constants) do
                texts[constant] = string.format(known.value < 0 and "0x%x" or "%d", known.value)
            end
            modules[module] = {exportedConstants = texts}
        end
        shippedCache.scope, shippedCache.options = scope, {modules = modules}
    end
    if shippedCache[name] == nil then
        local fn = assert(shippedCache.scope.functions[name], "no shipped handler " .. name)
        fn.nativeABI = "handler"
        shippedCache[name] = nativegraph.compile(fn, shippedCache.options)
    end

    return shippedCache[name]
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

function M.stepOpcodesAreTheTablesNumbers()
    local s = step()
    local exported = coreform.exportedConstants(s.parsed.root)
    test.eq(exported.MOVE.value, opcode("Move"))
    test.eq(exported.NIL.value, opcode("Nil"))
    test.eq(exported.NOT.value, opcode("Not"))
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

-- Move is the shipped handler's graph exactly, block parameters included.
function M.derivedMoveIsTheShippedMove()
    local derived, original = derive("Move"), shipped("Move")
    graph.verify(original)
    test.eq(canonical(derived, true), canonical(original, true))
end

-- Every derived handler makes the shipped handler's operations in the
-- shipped handler's blocks. The builder threads only the values a block
-- reads, so a derived handler carries no more block parameters, and fewer
-- where the lowering threads every live binding (Not's branch).
function M.derivedGraphsAreTheShippedHandlersGraphs()
    for _, name in ipairs(DERIVED) do
        local derived, original = derive(name), shipped(name)
        graph.verify(derived)
        graph.verify(original)
        local mine, mineCarried = canonical(derived, false)
        local theirs, theirsCarried = canonical(original, false)
        test.eq(mine, theirs, name)
        test(mineCarried <= theirsCarried, name .. " carries more block parameters")
    end
end

function M.anOpcodeWithoutAnArmFails()
    local g = derive("Add")
    graph.verify(g)
    test.eq(#g.blocks, 1)
    test.eq(g.blocks[1].term.kind, "nativeFail")
end

-- The harness: each handler runs on frames with known registers and an
-- instruction stream, with a dispatch table whose every entry records where
-- the handler went. Derived and shipped handlers must leave the same window
-- and dispatch the same way.
local HARNESS = [[
#include <stdio.h>
#include <string.h>
#include "nuppcore.h"

static void *seen[6];
static int dispatched;

static NUPP_HANDLER uint64_t recorder (void *pc, void *regs, void *ints, void *floats, void *ctx, void *frame) {
  seen[0] = pc; seen[1] = regs; seen[2] = ints; seen[3] = floats; seen[4] = ctx; seen[5] = frame;
  dispatched = 1;
  return 7;
}

typedef uint64_t (NUPP_HANDLER *handler) (void *, void *, void *, void *, void *, void *);

static uint64_t words[] = {
  0x7ff9000000000000ULL, 0x7ffa000000000000ULL, 0x7ffb000000000000ULL, 0, 1, 0xffffffffffffffffULL,
  0x7ff8000000000000ULL, 0x123456789abcdef0ULL
};

static void run (handler h, int op, int a, int b, uint64_t *regs, uint64_t *result, void **where) {
  static uint8_t code[64];
  static nupp_handler table[256];
  static uint8_t context[64];
  static uint64_t frame[16];
  memset(code, 0, sizeof code);
  code[0] = (uint8_t)op; code[1] = (uint8_t)a; code[2] = (uint8_t)b; code[16] = 0;
  for (int i = 0; i < 256; i++) {
    table[i] = recorder;
  }
  nupp_handler *pointer = table;
  memcpy(context + NUPP_DISPATCH_TABLE, &pointer, sizeof pointer);
  dispatched = 0;
  memset(seen, 0, sizeof seen);
  *result = h(code, regs, (void *)0x10, (void *)0x20, context, frame);
  for (int i = 0; i < 6; i++) {
    where[i] = dispatched ? seen[i] : 0;
  }
  if (dispatched) {
    where[0] = (void *)((uint8_t *)seen[0] - code);
    where[1] = (void *)(uintptr_t)(seen[1] == (void *)regs);
  }
}

int main (void) {
  handler derived[] = {DERIVED};
  handler shipped[] = {SHIPPED};
  int codes[] = {CODES};
  int failures = 0;
  for (unsigned k = 0; k < sizeof codes / sizeof codes[0]; k++) {
    for (int a = 0; a < 8; a++) {
      for (int b = 0; b < 8; b++) {
        uint64_t x[8], y[8], rx, ry;
        void *wx[6], *wy[6];
        for (int i = 0; i < 8; i++) {
          x[i] = y[i] = words[(i + a * 3 + b) % 8];
        }
        run(derived[k], codes[k], a, b, x, &rx, wx);
        run(shipped[k], codes[k], a, b, y, &ry, wy);
        if (rx != ry || memcmp(x, y, sizeof x) != 0 || memcmp(wx, wy, sizeof wx) != 0) {
          printf("opcode %d differs on %d %d\n", codes[k], a, b);
          failures++;
        }
      }
    }
  }
  printf("failures %d\n", failures);
  return failures != 0;
}
]]

function M.derivedHandlersRunThroughGeneratedCAsTheShippedOnesDo()
    if windows then
        return
    end
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p '" .. dir .. "'"))
    local parts, derived, shippedNames, codes = {'#include "nuppcore.h"'}, {}, {}, {}
    for _, name in ipairs(DERIVED) do
        parts[#parts + 1] = handlergraph.emit(derive(name), "derived_" .. name)
        parts[#parts + 1] = handlergraph.emit(shipped(name), "shipped_" .. name)
        derived[#derived + 1] = "derived_" .. name
        shippedNames[#shippedNames + 1] = "shipped_" .. name
        codes[#codes + 1] = tostring(opcode(name))
    end
    local file = assert(io.open(dir .. "/handlers.c", "wb"))
    file:write(table.concat(parts, "\n"))
    file:close()
    local declarations = {}
    for _, name in ipairs(derived) do
        declarations[
            #declarations + 1
        ] = "NUPP_HANDLER uint64_t " .. name .. " (void *, void *, void *, void *, void *, void *);"
    end
    for _, name in ipairs(shippedNames) do
        declarations[
            #declarations + 1
        ] = "NUPP_HANDLER uint64_t " .. name .. " (void *, void *, void *, void *, void *, void *);"
    end
    local main = HARNESS:gsub("DERIVED", table.concat(derived, ", "))
        :gsub("SHIPPED", table.concat(shippedNames, ", "))
        :gsub("CODES", table.concat(codes, ", "))
    main = main:gsub(
        '#include "nuppcore.h"\n',
        '#include "nuppcore.h"\n' .. table.concat(declarations, "\n") .. "\n",
        1
    )
    file = assert(io.open(dir .. "/main.c", "wb"))
    file:write(main)
    file:close()
    local include = paths.root .. "/native/corec"
    local built = os.execute(
        (
            "clang -std=c11 -O2 -Wall -Werror -Wno-unused-label -Wno-unused-but-set-variable -I'%s' '%s/handlers.c' '%s/main.c' -o '%s/run' > '%s/build.log' 2>&1"
        ):format(include, dir, dir, dir, dir)
    )
    test(built == true or built == 0, "derived handler C builds: " .. source(dir .. "/build.log"))
    local pipe = assert(io.popen("'" .. dir .. "/run'"))
    local output = pipe:read("a")
    local ok = pipe:close()
    test(ok, output)
    test(output:find("failures 0", 1, true), output)
    os.execute("rm -rf '" .. dir .. "'")
end

return M
