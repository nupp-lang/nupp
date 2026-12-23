-- A checked fragment as a running program: compiled to a core chunk by the
-- chunk compiler the core compiler carries, which is how `nupp run` and
-- `nupp test` execute Nupp.
local regex = require("regex")
local LINEPATTERN = regex.compile([[[^\n]+]])
local KINDPATTERN = regex.compile([=[(?s)^  const [0-9]+ ([^[:space:]]+) ?(.*)$]=])

local program = {}

local function hasModuleSyntax(result)
    for _, block in ipairs(result.root.blocks) do
        for _, stat in ipairs(block.stats) do
            if stat.kind == "moduleStmt" or stat.kind == "exportStmt" then
                return true
            end
        end
    end

    return false
end

-- What a fragment body holds outside every function body: its `return`
-- statements, whether it reads `...`, and whether it declares an `@aot`
-- function.
local function chunkLevel(root)
    local returns, varargs, aot = {}, false, false

    local function visit(node)
        if type(node) ~= "table" or node.trivia ~= nil or node.kind == "funcbody" then
            return
        end
        if node.kind == "returnStmt" then
            returns[#returns + 1] = node
        elseif node.kind == "vararg" then
            varargs = true
        elseif (node.kind == "pragmaStmt" or node.kind == "annotationApply")
            and node.name
            and node.name.text == "aot"
        then
            aot = true
        end
        for _, child in ipairs(node) do
            visit(child)
        end
    end

    visit(root)

    return returns, varargs, aot
end

local PACK = "__nupp_fragment_results"

-- `source` with each of `returns` publishing its results as one packed
-- table, or nil where a return has no tokens to rewrite around.
local function packedReturns(source, returns)
    local cst = require("nupp.compiler.syntax.cst")
    local edits = {}
    for _, stat in ipairs(returns) do
        local keyword = cst.firstToken(stat)
        local last = #stat.exprs > 0 and cst.lastToken(stat.exprs[#stat.exprs]) or keyword
        if keyword == nil or keyword.text ~= "return" or last == nil then
            return nil
        end
        edits[#edits + 1] = {at = keyword.offset + #keyword.text, text = " " .. PACK .. "("}
        edits[#edits + 1] = {at = last.offset + #last.text, text = ")"}
    end
    table.sort(edits, function(a, b)
        return a.at > b.at
    end)
    for _, edit in ipairs(edits) do
        source = source:sub(1, edit.at - 1) .. edit.text .. source:sub(edit.at)
    end

    -- On the first line, so every line keeps its number.
    local prelude = "local function " .. PACK .. "(...: any): any return {n = select('#', ...), ...} end "

    return prelude .. source
end

-- Whether environment `env` is rooted somewhere other than the checkout.
local function ownProject(env)
    local fs = require("nupp.compiler.fs")
    local checkout = fs.canonical(require("helpers.paths").tests .. "/..")

    return type(env.rootDir) == "string" and fs.canonical(env.rootDir) ~= checkout
end

-- The source the chunk compiler is given for a checked fragment: the source,
-- its display name, how the chunk's value is the fragment's results
-- ("packed", "body" or "module") and the module it is checked as.
local function coreSource(result, name, path)
    local display = path or (name or "main") .. ".nupp"
    local shape = "module"
    local source = result.source
    if not hasModuleSyntax(result) then
        local returns, varargs, aot = chunkLevel(result.root)
        local rewritten = aot and not varargs and packedReturns(source, returns)
        if rewritten then
            -- An `@aot` function is refused inside another function, so a
            -- body declaring one stays the module initializer, and each of
            -- its returns publishes every result, nils included, as one table.
            source, shape = rewritten, "packed"
        else
            -- A module initializer publishes one value. A fragment body runs
            -- as a function so the caller receives every result, including
            -- nils.
            source, shape = "return function(...: any): ...any " .. source .. "\nend\n", "body"
        end
    end

    -- Checked as the module the fragment was checked as, which is what
    -- decides the modules it may import.

    return source, display, shape, result.moduleName or name or "main"
end

-- Calls `compile` of the chunk compiler with the fragment's source, display
-- name, Lua source name and module, in the environment the fragment needs.
local function compiledOnCore(result, name, path, compile)
    local carried, corechunk = pcall(require, "nupp.compiler.vm.corechunk")
    if not carried or type(result.source) ~= "string" then
        return nil, "fragments run on the native core"
    end
    local source, display, shape, module = coreSource(result, name, path)
    -- A fragment checked for a declared layout target is checked again for
    -- it, in the environment that names it, as comptime layout queries need;
    -- so is one checked in a project of its own, whose modules the
    -- checkout's environment does not hold.
    local env = result.fragmentEnv
    local previous = corechunk.environmentInUse()
    local switched = env ~= nil and env ~= previous and (env.layoutTarget ~= nil or ownProject(env))
    if switched then
        corechunk.useEnvironment(env)
    end
    local compiled, made, problem = pcall(corechunk[compile], source, display, "@" .. display, module)
    if switched then
        corechunk.useEnvironment(previous)
    end
    if not compiled then
        return nil, tostring(made)
    elseif not made then
        return nil, problem
    end

    return made, display, shape
end

-- The chunk compiler the core compiler carries compiles the fragment's
-- source as a module instance, as `nupp run` compiles a program, and loading
-- that chunk runs it. Answers the chunk's bytes, its display name and how its
-- value is the fragment's results; or nil and a reason.
local function coreBytes(result, name, path)
    return compiledOnCore(result, name, path, "compileProgram")
end

local function coreLoad(result, name, path)
    local bytes, display, shape = coreBytes(result, name, path)
    if not bytes then
        return nil, display
    end

    return function(...)
        local value, failure = load(bytes, "@" .. display, "b")
        if failure ~= nil then
            error(failure, 0)
        end
        if shape == "packed" then
            assert(select("#", ...) == 0, "a fragment declaring an @aot function takes no arguments on the core")
            if value == nil then
                return
            end
            return (table.unpack or unpack)(value, 1, value.n)
        elseif shape == "body" then
            return value(...)
        end

        return value
    end
end

--- The core chunk the checked tree of `result` lowers to as module `name`,
--- alone: no source is read and nothing is checked again, so the bytes hold
--- what the checker left on the tree. Raises where the tree needs a module
--- it does not carry; `program.image` then compiles the source instead.
function program.checkedImage(result, name, path, diagnostics)
    local catalog = require(
        "helpers.recordfactory"
    ).describe({{name = name, path = path, parsed = result, diagnostics = diagnostics or {},}}, name)
    local version = 8
    local lowered = require(
        "nupp.compiler.vm.programgraph"
    ).compile(catalog, require("nupp.compiler.pe.route").profile())
    local executable = require("nupp.compiler.vm.coregraphexecutable").fromChecked(lowered, version)

    return require("nupp.compiler.vm.coreartifact").chunk(executable)
end

local function checkedCoreImage(result, name, path)
    local checked = assert(result.fragmentCheck, "checked fragment diagnostics are unavailable")
    assert(checked.root == result.root and checked.symbols == result.symbols, "fragment was checked again")
    assert(checked.moduleName == name and result.moduleName == name, "checked fragment module identity differs")
    assert(result.declaredModuleName == name, "a checked fragment function entry is not yet available on the core")
    assert(path == checked.path, "checked fragment path differs")

    return program.checkedImage(result, name, path, checked.diagnostics)
end

local function coreModule(result, name, path)
    local bytes = checkedCoreImage(result, name, path)

    -- Loading a module chunk starts its initializer. Defer that work until
    -- the caller runs the fragment.
    return function(...)
        assert(select("#", ...) == 0, "checked module fragments do not accept arguments on the core")
        local value, problem = load(bytes, "@" .. path, "b")
        if problem ~= nil then
            error(problem, 0)
        end

        return value
    end
end

-- Whether a checked parse lowers alone as the module it declares. One that
-- reads another module's value (a bare bundled root, `serde`) does not, and
-- compiles as a module instance, whose requires the running program answers.
local function unresolved(problem)
    return tostring(problem):has("unresolved executable reference")
end

--- Loads a checked parse as a function that runs the fragment's body and
--- answers what it returns. Answers nil and a reason when it cannot load.
function program.load(result, name, path)
    local checked = result.fragmentCheck
    local module = name or "main"
    if checked and result.declaredModuleName == module then
        local ok, chunk = pcall(coreModule, result, module, path or checked.path)
        if ok or not unresolved(chunk) then
            return ok and chunk or nil, not ok and tostring(chunk) or nil
        end
    end

    return coreLoad(result, name, path)
end

--- The core chunk a checked parse compiles to: the bytes `program.load`
--- loads. Raises when it does not compile. `listing` is accepted and left
--- alone; `program.listing` is the core's.
function program.image(result, name, path, listing)
    local checked = result.fragmentCheck
    local module = name or "main"
    if checked and result.declaredModuleName == module then
        local ok, bytes = pcall(checkedCoreImage, result, module, path or checked.path)
        if ok then
            return bytes
        elseif not unresolved(bytes) then
            error(bytes, 0)
        end
    end
    local bytes, problem = coreBytes(result, name, path)
    if not bytes then
        error(problem, 0)
    end

    return bytes
end

-- The little-endian word at byte offset `at` of `bytes`: its low 48 bits and
-- its high 16, apart, so neither needs a 64-bit integer.
local function word(bytes, at)
    local b1, b2, b3, b4, b5, b6, b7, b8 = bytes:byte(at + 1, at + 8)
    assert(b8, "a word inside the chunk")

    return b1 + b2 * 2 ^ 8 + b3 * 2 ^ 16 + b4 * 2 ^ 24 + b5 * 2 ^ 32 + b6 * 2 ^ 40, b7 + b8 * 2 ^ 8
end

-- A chunk is three header words and then its artifact, which opens with its
-- descriptor: word 2 counts the function records and word 4 is their offset.
-- A record is fifteen words, of which word 8 is the offset of the function's
-- constant words and word 9 their count. A string constant's word is this
-- tag over the offset of its payload: a length word and then the bytes
-- (nupp.compiler.vm.coreartifact).
local CHUNK_HEADER = 24
local RECORD_WORDS = 15
local STRING_TAG = 0x7ffe

--- The string constants the functions of a core chunk hold, as a set. Chunk
--- names and the names diagnostics cite are payloads too but no function's
--- constants, so they are not in it.
function program.constants(image)
    local artifact = image:sub(CHUNK_HEADER + 1)
    local count, records = word(artifact, 2 * 8), word(artifact, 4 * 8)
    local found = {}
    for index = 0, count - 1 do
        local record = records + index * RECORD_WORDS * 8
        local first, total = word(artifact, record + 8 * 8), word(artifact, record + 9 * 8)
        for constant = 0, total - 1 do
            local payload, tag = word(artifact, first + constant * 8)
            if tag == STRING_TAG then
                local length = word(artifact, payload)
                found[artifact:sub(payload + 9, payload + 8 + length)] = true
            end
        end
    end

    return found
end

--- The core listing of the source `program.load` compiles for a checked
--- parse (`nupp.compiler.vm.coreinspect`): its functions by name, each with
--- its instructions and `constants` (`kind` and `text`, as the image writes
--- them), and `image`, the same code as text. A fragment body is
--- the function the module's chunk returns. Raises when it does not lower.
function program.listing(result, name, path)
    local catalog, display = compiledOnCore(result, name, path, "describeModule")
    if not catalog then
        error(display, 0)
    end
    local listed, refused = require("nupp.compiler.vm.coreinspect").list(catalog, display)
    if not listed then
        error(refused.message, 0)
    end
    -- The image writes each function in order: a `function` row, then its
    -- constants as `const INDEX KIND TEXT`.
    local byName, constants, at = {}, nil, 0
    for rowmatch in LINEPATTERN:each(listed.image) do
        local row = rowmatch.text
        if row:sub(1, 9) == "function " then
            at = at + 1
            constants = {}
            listed.functions[at].constants = constants
            byName[listed.functions[at].name] = listed.functions[at]
        else
            local kindmatch = KINDPATTERN:find(row)
            local kind, text = kindmatch?.:get(1), kindmatch?.:get(2)
            if kind then
                constants[#constants + 1] = {kind = kind, text = text}
            end
        end
    end
    assert(at == #listed.functions, "the image has a row for every function")

    return {functions = listed.functions, byName = byName, image = listed.image}
end

--- Whether listed function `fn` holds a constant of `kind` written `text`.
function program.holds(fn, kind, text)
    for _, constant in ipairs(fn.constants) do
        if constant.kind == kind and constant.text == text then
            return true
        end
    end

    return false
end

--- How many instructions of listed function `fn` have each opcode.
function program.opcodes(fn)
    local counts = {}
    for _, instruction in ipairs(fn.instructions) do
        counts[instruction.op] = (counts[instruction.op] or 0) + 1
    end

    return counts
end

--- Whether a chunk holds the string constant `s`.
function program.names(image, s)
    return program.constants(image)[s] == true
end

--- Loads and runs a checked parse, raising when it does not load.
function program.run(result, name, path, ...)
    local chunk, problem = program.load(result, name, path)
    assert(chunk, problem)

    return chunk(...)
end

return program
