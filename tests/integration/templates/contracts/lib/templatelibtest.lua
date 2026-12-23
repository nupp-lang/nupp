local fixture = require("helpers.templatefixture")
local fs = require("nupp.compiler.fs")
local text = require("nupp.tools.lsp.text")
local doc = require("nupp.tools.doc")

local regex = require("regex")
local EDITEDPATTERN = regex.compile([[(?s)return .*?\n]])
local test = fixture.testAssert

local M = {}

function M.theLibTemplateChecksBuildsAndTests()
    fixture.scaffoldAndVerify("lib", "sample-lib", nil, function(dir)
        assert(fixture.exists(dir .. "/src/samplelib.nupp"))
        assert(not fixture.exists(dir .. "/nupp/samplelib.d.nupp"))
    end)
end

function M.theSourceDefinesTheLibraryInterface()
    local template = fixture.template
    local dir = fixture.tempDirectory()
    local plan = assert(template.plan(assert(template.resolve("lib")), dir, {name = "sample"}))
    for _, file in ipairs(plan.files) do
        assert(not file.output:endswith(".d.nupp"), file.output)
    end
    assert(template.write(plan))

    local library = dir .. "/src/sample.nupp"
    local consumer = dir .. "/src/consumer.nupp"
    local source = assert(fs.readFile(library))
    assert(fs.writeFile(consumer, 'local lib = require("sample")\nlocal s: string = lib.greet("Ada")\nreturn s\n'))
    local shared = require("helpers.sharedclient")
    local at = {
        textDocument = {uri = text.pathToUri(consumer)},
        position = {line = 1, character = #"local s: string = lib."}
    }
    local location, diagnostics = shared.oneShot(dir, consumer, "textDocument/definition", at)
    test.eq(#diagnostics, 0)
    test.eq(location.uri, text.pathToUri(library))
    local items = shared.oneShot(dir, consumer, "textDocument/completion", at)
    local found = false
    for _, item in ipairs(items) do
        found = found or item.label == "greet"
    end
    assert(found, "completion includes greet")

    local graph = require("nupp.compiler.project.incremental").new(dir)
    test.eq(#graph.checkFile(consumer).diags, 0)

    local function signature(body)
        local module = assert(doc.extract(body, library, "sample"))
        test.eq(#module.items, 1)
        return module.items[1].signature
    end

    test.eq(signature(source), "function greet(name: string): string")
    local edited = EDITEDPATTERN:replace(source:replace("): string", "): integer"), "return #name\n")
    graph.changeDocument(library, edited)
    test.eq(signature(edited), "function greet(name: string): integer")
    test.eq(graph.checkFile(consumer).diags[1].code, "NUPP2001")
    require("helpers.scratchdir").remove(dir)
end

return M
