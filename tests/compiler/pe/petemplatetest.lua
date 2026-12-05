-- Residual templates and their loader: templates the evaluator builds for
-- scalar constructs load and keep their recovery descriptors, and the loader
-- refuses a template whose operands, provenance, layouts or recovery
-- descriptors are wrong before it publishes anything.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("helpers.fragment")
local environment = require("nupp.compiler.project.env")
local paths = require("helpers.paths")
local graph = require("nupp.compiler.vm.graph")
local coreform = require("nupp.compiler.pe.coreform")
local evaluate = require("nupp.compiler.pe.evaluate")
local template = require("nupp.compiler.pe.template")
local loader = require("nupp.compiler.pe.templateloader")
local graphrun = dofile(paths.tests .. "/compiler/pe/graphrun.lua")
local M = {}

local CORPUS = paths.tests .. "/compiler/pe/corpus/template.nupp"
local OPTIONS = {module = "petemplate", path = "petemplate.nupp"}
local CONSTRUCTS = {"addInt", "halvedBelow", "lessInt", "countDown", "quad"}
local env = environment.new(paths.root)

local function source()
    local file = assert(io.open(CORPUS, "rb"))
    local text = file:read("a")
    file:close()
    return text
end

-- The corpus parsed, checked and desugared afresh: one build's input.
local function load(text)
    local parsed = parser.parse(text or source(), OPTIONS.path)
    test.eq(#parsed.errors, 0, "template corpus syntax")
    for _, diagnostic in ipairs(checker.check(parsed, OPTIONS.path, env)) do
        test(diagnostic.severity ~= "error", diagnostic.code .. ": " .. diagnostic.msg)
    end

    return coreform.desugar(parsed.root, OPTIONS.path)
end

-- The build's input, and the loader's own load of the same source.
local built = load()
local loaded = load()

-- What the loader holds for a construct independently of its template: the
-- function, its source identity and every frame layout.
local function expectation(core, name)
    local layouts = {}
    for _, fn in ipairs(core.functions) do
        layouts[fn.index] = evaluate.layout(core, fn)
    end

    return {fn = core.byName[name].index, key = template.key(core, name, OPTIONS), layouts = layouts}
end

local function build(name)
    return template.build(built, name, OPTIONS)
end

local function expect(name)
    return expectation(loaded, name)
end

local function refused(t, e, reason, label)
    local ok, err = pcall(loader.load, t, e)
    test(not ok, label .. ": the template loaded")
    test(
        tostring(err):find("templateloader: ", 1, true) == 1 and tostring(err):find(reason, 1, true) ~= nil,
        label .. ": refused for " .. tostring(err) .. ", not " .. reason
    )
end

M["templates of scalar constructs load"] = function()
    for _, name in ipairs(CONSTRUCTS) do
        local t = build(name)
        graph.verify(t.graph)
        local published = loader.inspect(loader.load(t, expect(name)))
        test.eq(published.provenance.digest, t.provenance.digest, name)
        test.eq(published.construct, name)
    end
    test.eq(loader.inspect({}), nil, "only a loaded template has a handle")
end

M["published templates compute their constructs"] = function()
    local function run(name, args)
        local t = loader.inspect(loader.load(build(name), expect(name)))
        return (graphrun.run(t.graph, args, {}))
    end

    test.eq(run("addInt", {math.maxinteger, 1}), math.mininteger, "addition wraps")
    test.eq(run("halvedBelow", {5, 3}), true)
    test.eq(run("halvedBelow", {7, 3}), false)
    test.eq(run("lessInt", {-1, 0}), true)
    test.eq(run("countDown", {3}), 6)
    test.eq(run("quad", {5}), 21)
end

M["recovery descriptors keep the evaluator's safepoints"] = function()
    local loop = build("countDown")
    test.eq(#loop.recovery, 1, "the loop's back edge")
    local r = loop.recovery[1]
    test.eq(r.kind, "backedge")
    test.eq(r.removed, false)
    test.eq(#r.frames, 1)
    local filled = 0
    for _, item in pairs(r.frames[1].slots) do
        test.eq(type(item.value), "number", "a back edge's slots hold graph values")
        filled = filled + 1
    end
    test.eq(filled, 2, "n and k")

    local inlined = build("quad")
    test.eq(#inlined.recovery, 2, "each inlined call keeps its charge")
    for _, call in ipairs(inlined.recovery) do
        test.eq(call.kind, "call")
        test.eq(call.removed, true)
        test.eq(#call.frames, 2, "the caller's frame and the inlined callee's")
        test.eq(call.frames[1].fn, built.byName.quad.index)
        test.eq(call.frames[2].fn, built.byName.twice.index)
        test(inlined.layouts[call.frames[2].fn] ~= nil, "the callee's layout travels")
    end
end

M["two builds are byte-identical"] = function()
    local again = load()
    for _, name in ipairs(CONSTRUCTS) do
        local a = build(name)
        local b = template.build(again, name, OPTIONS)
        test.eq(a.provenance.digest, b.provenance.digest, name)
    end
end

M["a published template is detached from its input"] = function()
    local t = build("addInt")
    local handle = loader.load(t, expect("addInt"))
    t.operands.params[1] = 99
    t.graph.blocks[1].op[1] = "ISub"
    local published = loader.inspect(handle)
    test.eq(published.operands.params[1], 1)
    test.eq(published.graph.blocks[1].op[1], "IAdd")
    published.graph.blocks[1].op[1] = "ISub"
    test.eq(loader.inspect(handle).graph.blocks[1].op[1], "IAdd", "inspection cannot change the authority")
end

M["tampered operands are refused"] = function()
    local t = build("addInt")
    t.operands.params[1], t.operands.params[2] = t.operands.params[2], t.operands.params[1]
    refused(t, expect("addInt"), "provenance digest differs from content", "unsealed swap")
    refused(template.seal(t), expect("addInt"), "operand differs from the frame's parameter", "swapped operands")

    t = build("addInt")
    t.operands.params[2] = 99
    refused(template.seal(t), expect("addInt"), "operand names no slot", "operand past the frame")

    t = build("addInt")
    t.operands.params[2] = t.operands.params[1]
    refused(template.seal(t), expect("addInt"), "two operands read one slot", "one slot twice")

    t = build("addInt")
    t.operands.params[3] = 2
    refused(template.seal(t), expect("addInt"), "operand count", "an extra operand")

    t = build("lessInt")
    t.operands.result = "int64"
    refused(template.seal(t), expect("lessInt"), "result kind differs", "result kind")

    t = build("addInt")
    t.graph.blocks[1].args[1][2] = 7
    refused(template.seal(t), expect("addInt"), "graph does not verify", "an instruction reading no value")
end

M["wrong provenance is refused"] = function()
    local t = build("addInt")
    t.provenance.digest = string.rep("0", 64)
    refused(t, expect("addInt"), "provenance digest differs from content", "wrong digest")

    t = build("addInt")
    t.provenance.evaluator = "nupp.compiler.pe.evaluate/0"
    refused(template.seal(t), expect("addInt"), "another evaluator", "older evaluator")

    t = build("addInt")
    t.provenance.profile = "jit"
    refused(template.seal(t), expect("addInt"), "another profile", "run-time profile")

    -- The loader's source has another body: the template is stale.
    local changed = load((source():gsub("return a %+ b", "return a - b")))
    refused(build("addInt"), expectation(changed, "addInt"), "another source identity", "changed body")
    -- A changed callee changes its caller's identity.
    changed = load((source():gsub("return x %+ x", "return x * 2")))
    refused(build("quad"), expectation(changed, "quad"), "another source identity", "changed callee")
    -- One construct's template offered as another's.
    refused(build("addInt"), expect("halvedBelow"), "another source identity", "another construct")
end

M["mismatched layouts are refused"] = function()
    local name = "countDown"
    local e = expect(name)
    e.layouts[e.fn].slots[2].kind = "float64"
    refused(build(name), e, "layout differs from the frame's", "a slot of another kind")

    e = expect(name)
    table.remove(e.layouts[e.fn].slots)
    refused(build(name), e, "layout differs from the frame's", "a frame with fewer slots")

    e = expect(name)
    e.layouts[e.fn].slots[1].nullable = true
    refused(build(name), e, "layout differs from the frame's", "a slot that may be nil")

    e = expect("quad")
    e.layouts[built.byName.twice.index] = nil
    refused(build("quad"), e, "layout of a frame the loader does not know", "an inlined frame unknown")

    local t = build(name)
    t.layouts[expect(name).fn] = nil
    refused(template.seal(t), expect(name), "own frame missing", "no own layout")

    t = build("halvedBelow")
    t.layouts[expect("halvedBelow").fn].slots[1].kind = "float64"
    refused(template.seal(t), expect("halvedBelow"), "layout differs from the frame's", "a tampered layout")
end

M["recovery descriptors naming what is missing are refused"] = function()
    local function tamper(name, change, reason, label)
        local t = build(name)
        change(t.recovery, t)
        refused(template.seal(t), expect(name), reason, label)
    end

    local function eachSlot(r, f)
        for _, item in pairs(r[1].frames[1].slots) do
            f(item)
        end
    end

    tamper(
        "quad",
        function(r)
            r[1].frames[2].slots[5] = {value = 1}
        end,
        "recovery names a missing slot",
        "a slot past the callee's frame"
    )
    tamper(
        "quad",
        function(r)
            r[1].frames[2].fn = 99
        end,
        "recovery names a frame with no layout",
        "a frame the template has no layout for"
    )
    tamper(
        "quad",
        function(r)
            r[2].frames[1].fn = built.byName.twice.index
        end,
        "outermost frame is not the template's",
        "an outermost frame of another function"
    )
    tamper(
        "quad",
        function(r)
            r[1].frames = {}
        end,
        "recovery rebuilds no frame",
        "no frames"
    )
    tamper(
        "countDown",
        function(r)
            r[1].block = 9
        end,
        "recovery names a missing block",
        "a missing block"
    )
    tamper(
        "countDown",
        function(r)
            r[1].after = 9
        end,
        "recovery names a missing instruction",
        "an instruction past the block"
    )
    tamper(
        "countDown",
        function(r)
            r[1].after, r[1].edge = nil, 4
        end,
        "recovery names a missing edge",
        "a missing edge"
    )
    tamper(
        "countDown",
        function(r)
            r[1].kind = "park"
        end,
        "recovery of an unknown kind",
        "an unknown kind"
    )
    tamper(
        "countDown",
        function(r)
            r[1].after = 1
        end,
        "unavailable at its point",
        "a value defined after the point"
    )
    tamper(
        "countDown",
        function(r, t)
            eachSlot(r, function(item)
                item.value = #t.graph.exactTypes + 1
            end)
        end,
        "unavailable at its point",
        "a value the graph does not have"
    )
    tamper(
        "countDown",
        function(r, t)
            -- The loop test's boolean, which dominates the back edge.
            local cond = t.graph.blocks[2].dst[2]
            test.eq(t.graph.exactTypes[cond], "boolean")
            eachSlot(r, function(item)
                item.value = cond
            end)
        end,
        "recovery value differs from its slot's kind",
        "a value of another kind"
    )
    tamper(
        "countDown",
        function(r)
            eachSlot(r, function(item)
                item.value = {known = 1.5}
            end)
        end,
        "recovery constant differs from its slot's kind",
        "a constant of another kind"
    )
    tamper(
        "countDown",
        function(r)
            eachSlot(r, function(item)
                item.presence = {known = true}
            end)
        end,
        "presence on a slot that is never nil",
        "presence where nil is impossible"
    )
    tamper(
        "countDown",
        function(r)
            eachSlot(r, function(item)
                item.object = 1
            end)
        end,
        "recovery item of an unknown form",
        "an item form the loader does not know"
    )
end

return M
