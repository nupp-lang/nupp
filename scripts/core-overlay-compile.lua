-- Validate the boundary around a checker factory and compile changed callbacks.
-- The base compiler parses both revisions and lowers the replacement itself.
local compiler = require("nupp.compiler.vm.corechunk")
local guestbuild = require("nupp.core.guestbuild")
local checker = require("nupp.compiler.check")
local cst = require("nupp.compiler.syntax.cst")
local parser = require("nupp.compiler.syntax.parser")
local fs = require("nupp.compiler.fs")
local scratch = assert(os.getenv("NUPP_CORE_OVERLAY_WORK"))

local function shape(text, path, name)
    local parsed = parser.parse(text, path)
    assert(#parsed.errors == 0 and cst.declaredModule(parsed.root) == name, "invalid checker module")
    local spans = {}

    local function standalone(node)
        if cst.isToken(node) then
            local text = node.text
            return text ~= "require" and text ~= "comptime" and text ~= "ffi" and text ~= "@"
        end
        for _, child in ipairs(node) do
            if not standalone(child) then
                return false
            end
        end

        return true
    end

    local function visit(node)
        if cst.isToken(node) then
            return
        end
        if node.kind == "funcbody" then
            local first, last = cst.firstToken(node.body), cst.lastToken(node.body)
            if first and last then
                local finish = last.offset + #last.text
                if standalone(node.body) then
                    spans[#spans + 1] = {first.offset, finish}
                    return
                end
            end
        end
        for _, child in ipairs(node) do
            visit(child)
        end
    end

    for _, block in ipairs(parsed.root.blocks) do
        for _, stat in ipairs(block.stats) do
            if stat.kind == "exportStmt" then
                local item = assert(stat.stat)
                if item.kind == "funcStmt" then
                    assert(item.name.base.text == "install", "additional exported function")
                    visit(item.body.body)
                else
                    assert(item.kind == "typeAlias")
                end
            elseif stat.kind == "localStmt" then
                -- Fresh instances may share their imports. Module-local mutable state
                -- or eager calls could be captured by an already initialized caller.
                local expression = assert(stat.exprs and stat.exprs[1])
                assert(#stat.exprs == 1)
                local first, last = cst.firstToken(expression), cst.lastToken(expression)
                local value = text:sub(first.offset, last.offset + #last.text - 1)
                assert(
                    value:match('^require%s*%(%s*"[%w._]+"%s*%)$') or tonumber(value),
                    "module initializer: " .. value
                )
            else
                assert(stat.kind == "moduleStmt" or stat.kind == "typeAlias")
            end
        end
    end
    assert(#spans > 0, "no replaceable checker callbacks")
    local parts, from = {}, 1
    for _, span in ipairs(spans) do
        parts[#parts + 1] = text:sub(from, span[1] - 1)
        from = span[2]
    end
    parts[#parts + 1] = text:sub(from)

    -- Use the self-build's own dependency discovery, including qualified module
    -- paths and source directives. A chunk cannot extend the base catalog.
    local root = assert(os.getenv("NUPP_COMPILER_ROOT"))
    local syntax = guestbuild.syntaxRequests(root, 8, parsed)
    local diagnostics = checker.check(parsed, path, assert(compiler.environmentInUse()), {
        moduleName = name,
        strict = true,
        lints = {["unused-binding"] = "off"}
    })
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", diagnostic.msg)
    end
    local seen = {}
    local requests = guestbuild.retainedRequests(root, {parsed = parsed}, path, true, false, syntax, {})
    for _, request in ipairs(requests) do
        seen[request] = true
    end
    local dependencies = {}
    for request in pairs(seen) do
        dependencies[#dependencies + 1] = request
    end
    table.sort(dependencies)

    return table.concat(parts, "\0") .. "\0" .. table.concat(dependencies, "\0")
end

local list = assert(io.open(scratch .. "/todo", "rb"))
for leaf in list:lines() do
    assert(leaf:match("^[a-z]+$"))
    local path = "src/nupp/compiler/check/" .. leaf .. ".nupp"
    local name = "nupp.compiler.check." .. leaf
    local baseline = assert(fs.readFile(scratch .. "/" .. leaf .. ".old"))
    local current = assert(fs.readFile(scratch .. "/" .. leaf .. ".new"))
    assert(shape(baseline, path, name) == shape(current, path, name), "checker interface or initialization changed")
    local chunk = assert(compiler.compileProgram(current, path, "@" .. path, name, false))
    local out = assert(io.open(scratch .. "/" .. leaf .. ".chunk", "wb"))
    assert(out:write(chunk))
    assert(out:close())
end
list:close()
