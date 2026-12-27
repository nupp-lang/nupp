local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local program = require("nupp.compiler.vm.programgraph")
local recordfactory = require("tests.helpers.recordfactory")

-- A program of `sources` ({name, text}), each checked in one environment that
-- holds those before it, its last the entry.
return function(sources, order, directory)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local declared = env.ensureProjectIndex(env).declaredModules
    local modules = {}
    for index, source in ipairs(sources) do
        local file = source.name .. ".nupp"
        local path = directory and directory .. "/" .. file or "=" .. file
        local parsed = parser.parse(source.text, path)
        test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].message)
        local diagnostics, moduleType = checker.check(parsed, path, env, {
            moduleName = source.name,
            strict = false,
            lints = {["unused-binding"] = "off"}
        })
        for _, diagnostic in ipairs(diagnostics) do
            assert(diagnostic.severity ~= "error", diagnostic.message)
        end
        declared[source.name] = true
        env.loaded[source.name] = {type = moduleType, exports = parsed.moduleExports}
        modules[
            index
        ] = {
            name = source.name,
            path = path,
            chunkname = directory and "@" .. file,
            parsed = parsed,
            diagnostics = diagnostics
        }
    end

    local described = modules
    if order then
        described = {}
        for index, at in ipairs(order) do
            described[index] = modules[at]
        end
    end

    local entry = sources[#sources].name

    -- Keep dependency indexes stable and the entry initializer last.

    return program.describe(recordfactory.inputs(described, entry), entry)
end
