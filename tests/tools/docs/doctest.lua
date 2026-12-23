local doc = require("nupp.tools.doc")
local highlight = require("nupp.tools.doc.highlight")
local urls = require("nupp.tools.doc.urls")

local HERE = require("helpers.paths").absoluteTests

local regex = require("regex")
local SUBPATTERN = regex.compile([[(?s)^(.*)/[^/]+$]])
local CODEPATTERN = regex.compile([=[rc=([0-9]+)[[:space:]]*$]=])
local OUTPUTPATTERN = regex.compile([=[rc=[0-9]+[[:space:]]*$]=])
local OVERVIEWPATTERN = regex.compile([[(?s)#### Members\n\n(::: api-overview.*?\n:::)]])
local TYPEMEMBEROVERVIEWSSHAREMODULECOLUMNSANDGROUPKINDSPATTERN = regex.compile([=[<hr[[:space:]]*/?>]=])
local STATICPATTERN = regex.compile([[(?s)\*\*static methods\*\*\n\n(.*?)\n\n\*\*instance methods\*\*]])
local INSTANCEPATTERN = regex.compile([[(?s)\*\*instance methods\*\*\n\n(.*?)\n\n\*\*types\*\*]])
local CODEPATTERN2 = regex.compile([[(?s)```nupp\n(.*?)\n```]])
local IDPATTERN = regex.compile([[id="([^"]+)"]])
local IDPATTERN2 = regex.compile([[[ ]id="([^"]+)"]])
local OVERVIEWPATTERN2 = regex.compile([[(?s)## Overview\n\n(::: api-overview.*?\n:::)]])
local TERMPATTERN = regex.compile([[(?s)<dt>(.*?)</dt>]])
local CONVERTPATTERN = regex.compile([[(?s)id="model.convert"(.*?)</section>]])
local TEXTPATTERN = regex.compile([[<[^>]+>]])
local OVERLOADPATTERN = regex.compile([[([^A-Za-z0-9])]])
local SHAPEPATTERN = regex.compile([[(?s)id="model.shape"(.*?)</section>]])
local CODEPATTERN3 = regex.compile([[(?s)<pre>(.*?)</pre>]])
local COMPUTEDPATTERN = regex.compile([[(?s)id="model.computed"(.*?)</section>]])
local SHADOWEDPATTERN = regex.compile([[(?s)id="model.shadowed"(.*?)</section>]])
local FIELDPATTERN = regex.compile([[(?s)id="model.Box.value"(.*?):::]])
local GENERICPATTERN = regex.compile([[(?s)id="model.Box.generic"(.*?):::]])
local LABELPATTERN = regex.compile([[(?s)id="model.Box.label"(.*?):::]])
local COUNTPATTERN = regex.compile([[(?s)href="../../modules/models/index.html#models.Widget"]])
local HTMLPATTERN = regex.compile([[(?s)<dl class="nuppdoc-api-details">(.*?)</dl>]])
local FREEPATTERN = regex.compile([[(?s)<a id="example.free"></a>(.*?)\n## ]])
local EXAMPLEFREEPATTERN = regex.compile([[(?s)<a id="example.free"></a>(.*)]])
local MAKEPATTERN = regex.compile([[(?s)<section class="nuppdoc-api-item" id="facade\.make">(.*?)</section>]])
local NAMEPATTERN = regex.compile([[(?s)src/(.+)\.nupp]])
local TYPESSHAPEPATTERN = regex.compile([[(?s)types.shape\(\{]])
local RETURNTYPESPATTERN = regex.compile([[(?s)return types.shape]])
local SIDEBARPATTERN = regex.compile([[(?s)<aside class="nuppdoc-sidebar".*?</aside>]])
local NESTEDPATTERN = regex.compile([[(?s)<summary>Guides</summary>.*]])
local OUTLINEPATTERN = regex.compile([[(?s)<aside class="nuppdoc-outline"(.*?)</aside>]])
local COMPACTPATTERN = regex.compile([=[[[:space:]]*([(),:;{}])[[:space:]]*]=])
local DECLARATIONSPATTERN = regex.compile([[\.nuppdoc-content\{([^}]*)\}]])
local SCROLLMARGINPATTERN = regex.compile([[scroll-margin-top:calc\(var\(--nuppdoc-header-height\) ?\+ ?1\.4rem\)]])
local NUPPPATTERN = regex.compile([[\n#### NUPP[0-9]+\n]])
local CODEPATTERN4 = regex.compile([[### (NUPP[0-9]+)]])
local TARGETPATTERN = regex.compile([[\]\((#nupp[0-9]+)\)]])
local FUNCTIONSPATTERN = regex.compile([[(?s)\n## Functions\n(.*?)\n## Globals\n]])
local GLOBALSSECTIONPATTERN = regex.compile([[(?s)\n## Globals\n(.*?)\n## ]])
local OVERVIEWPATTERN3 = regex.compile([[(?s)\*\*functions\*\*(.*?)\*\*modules\*\*]])
local INTERFACEPATTERN = regex.compile([=[^interface[[:space:]]+[A-Za-z0-9._]+$]=])
local DOFILEPATTERN = regex.compile([[(?s)<section class="nuppdoc-api-item" id="dofile">(.*?)</section>]])
local IPAIRSPATTERN = regex.compile([[(?s)<section class="nuppdoc-api-item" id="ipairs">(.*?)</section>]])
local FORMATPATTERN = regex.compile([[(?s)<section class="nuppdoc-api-item" id="string\.format">(.*?)</section>]])
local BINDINGPATTERN = regex.compile([[([^.]+)$]])
local APIPATTERN = regex.compile([[(?s)>API reference</a></summary>(.*)]])
local ANCHORPATTERN = regex.compile([[href="[^"]*#([^"]+)"]])
local TABLENODEPATTERN = regex.compile([[(?s)<li data-module="table">(.*?)</li>]])
local OUTLINEPATTERN2 = regex.compile([[(?s)<aside class="nuppdoc-outline".*?</aside>]])
local ANCHORPATTERN2 = regex.compile([[href="\.\./\.\./\.\./reference/lua/index\.html#([^"]+)"]])
local PRINTLUAPATTERN = regex.compile([[`print` _[^_]+_ _Lua_]])
local IMPLEMENTATIONPATTERN = regex.compile([=[implementation\.[A-Za-z0-9]]=])
local SECTIONPATTERN = regex.compile([[(?s)\n## Versions\n(.*?)\n## ]])
local FORMATPATTERN2 = regex.compile([[\n\| ([^|]*?) \| ([0-9]+) \| [^\n]*]])
local SPACESPATTERN = regex.compile([=[[[:space:]]+]=])
local NUPP = os.getenv("NUPP_TEST_BIN") or HERE .. "/../bin/nupp"

local function readFile(path)
    local f = assert(io.open(path, "rb"))
    local text = f:read("*a")
    f:close()
    return text
end

local function tempProject(files)
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p '" .. dir .. "'") == 0)
    for name, text in pairs(files) do
        local sub = SUBPATTERN:find(name)?.:get(1)
        if sub then
            assert(os.execute("mkdir -p '" .. dir .. "/" .. sub .. "'") == 0)
        end
        local f = assert(io.open(dir .. "/" .. name, "wb"))
        f:write(text)
        f:close()
    end

    return dir
end

local function capture(command)
    local pipe = assert(io.popen(command .. " 2>&1"))
    local output = pipe:read("*a")
    pipe:close()
    return output
end

local incli = require("helpers.incli")

-- `nupp LINE` from `dir`: both streams, and with `status` the exit status
-- appended as `rc=N`, as `2>&1; echo rc=$?` did. In this process, unless the
-- run names its own executable in NUPP_TEST_BIN, which runs as a process.
local function nupp(dir, line, status, env)
    local argv = incli.words(line)
    local code, output
    if os.getenv("NUPP_TEST_BIN") then
        local prefix = ""
        for name, value in pairs(env or {}) do
            prefix = prefix .. name .. "='" .. value .. "' "
        end
        output = capture(("cd '%s' && %s'%s' %s; echo rc=$?"):format(dir, prefix, NUPP, line))
        code = tonumber(CODEPATTERN:find(output)?.:get(1))
        output = OUTPUTPATTERN:replace(output, "")
    else
        code, _, _, output = incli.run(argv, {cwd = dir, env = env})
    end
    if status then
        output = output .. "rc=" .. code .. "\n"
    end

    return output
end

local SOURCE = table.concat(
    {
        "--- Arithmetic helpers.",
        "--- See the [guide](../guide.html).",
        "--- @module",
        "--- Adds two values.",
        "--- @param left First",
        "---     value.",
        "--- @param right Second value.",
        "--- @return Their sum.",
        "function add(left: number, right: number): number",
        "   return left + right",
        "end",
        "",
        "--- A point in two dimensions.",
        "--- @typearg T Coordinate representation.",
        "record Point<T>",
        "   --- Horizontal coordinate.",
        "   x: number",
        "   --- Vertical coordinate.",
        "   y: number",
        "end",
    },
    "\n"
) .. "\n"

local M = {}

function M.checkoutMarkdownCopiesTheExactBytes()
    local render = require("nupp.tools.doc.markdownhost").render
    assert(render("Term\n: definition\n\na\0b") == "<dl>\n<dt>Term</dt>\n<dd>definition</dd>\n</dl>\n<p>a\0b</p>\n")
end

local function renderMarkdownItem(out, item)
    out[#out + 1] = require("nupp.tools.doc.html").markdownHtml(
        require("nupp.tools.doc.markdown").items({
            item
        }),
        nil,
        0
    )
end

function M.stableJsonPreservesNestedSentinelsAndRejectsObjectIndexes()
    local encode = require("nupp.tools.internal.sortedjson").encode
    local json = require("serde.json")
    local first = {z = json.NULL, a = {object = json.EMPTY_OBJECT, array = json.EMPTY_ARRAY}, n = 1.5}
    local second = {n = 1.5, a = {array = json.EMPTY_ARRAY, object = json.EMPTY_OBJECT}, z = json.NULL}
    local expected = '{"a":{"array":[],"object":{}},"n":1.5,"z":null}'
    assert(encode(first) == expected, encode(first))
    assert(encode(second) == expected, encode(second))
    assert(encode(json.asarray({json.NULL, json.EMPTY_ARRAY, json.EMPTY_OBJECT})) == '[null,[],{}]')
    for _, invalid in ipairs({
        {{field = true, [2] = false}, "a JSON container cannot mix array indexes and object keys"},
        {{[false] = true}, "JSON object keys must be strings and array indexes must be positive integers"},
    }) do
        local ok, why = pcall(encode, invalid[1])
        assert(not ok and why == invalid[2], tostring(why))
    end
end

function M.moduleDocumentationPrecedesItsDeclaration()
    for _, source in ipairs({
        "--[[Module description.]]\nmodule example\n",
        "--[=[Module description.]=]\nmodule example\nexport const value = 1\n",
        "@!internal\n\n--[[Module description.]]\nmodule example\nexport const value = 1\n",
        "--[[Module description.]]\nmodule example\n--- A value.\nexport const value = 1\n",
    }) do
        local module, errors = doc.extract(source, "src/example.nupp", "example", {includePrivate = true})
        assert(module, errors and errors[1] and errors[1].msg)
        assert(#errors == 0)
        assert(module.text == "Module description.", module.text)
    end
end

function M.moduleDocumentationKeepsNamespaceTagsAttached()
    local source = "@!internal\n\n--[[Public description.]]\n--- @namespace public\n"
        .. "module implementation\nexport function value(): integer return 1 end\n"
    local module, errors, projections = doc.extract(source, "src/implementation.nupp", "implementation")
    assert(module, errors and errors[1] and errors[1].msg)
    assert(#errors == 0)
    assert(module.text == "Public description.", module.text)
    assert(projections and #projections == 1)
    assert(projections[1].name == "public")
    assert(projections[1].text == "Public description.", projections[1].text)
end

function M.explicitPublicNamespacesSurvivePrivateSourceDirectories()
    local dir = tempProject({
        [
            "src/engine/internal/arrays.nupp"
        ] = [=[
@!internal
--[[Public array factories.]]
--- @namespace table.Array
module engine.internal.arrays

--- Creates a byte array.
export function bytes(count: integer): integer
    return count
end

local function hidden(): nil end
]=],
    })
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "markdown", output = "api.md"}) == 0)
    local api = readFile(dir .. "/api.md")
    assert(api:has("<a id=\"table.Array\"></a>"), api)
    assert(api:has("<a id=\"table.Array.bytes\"></a>"), api)
    assert(api:has("Public array factories."), api)
    assert(not api:has("id=\"engine.internal"), api)
    assert(not api:has("id=\"table.Array.hidden"), api)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.moduleDocumentationDoesNotConsumeFollowingComments()
    -- This deliberately misplaced block is an implementation comment.
    local source = "module example\n" .. "--[[Implementation note.]]\nexport const value = 1\n"
    local module = assert(doc.extract(source, "src/example.nupp", "example"))
    assert(module.text == "", module.text)
    module = assert(doc.extract("-- Ordinary header.\nmodule example\n", "src/example.nupp", "example"))
    assert(module.text == "", module.text)
    module = assert(doc.extract("--[[Undeclared module.]]\nlocal value = 1\n", "src/example.nupp", "example"))
    assert(module.text == "Undeclared module.", module.text)
    module = assert(doc.extract("--[[Empty module.]]\n", "src/example.nupp", "example"))
    assert(module.text == "Empty module.", module.text)
end

function M.apiOverviewUsesBalancedColumns()
    local markdown = require("nupp.tools.doc.markdown")
    local html = require("nupp.tools.doc.html")
    local entries = {}
    for index = 1, 25 do
        entries[index] = "[`item" .. index .. "`](#item" .. index .. ")"
    end
    local source = markdown.overview({{title = "Types", entries = entries}})
    assert(source:has("**types**"), source)
    local rendered = html.markdownHtml(source, nil, 0)
    assert(rendered:has("class=\"nuppdoc-overview nuppdoc-overview-3\""), rendered)
    for index = 25, 9, -1 do
        entries[index] = nil
    end
    assert(
        html.markdownHtml(
            markdown.overview({
                {title = "Types", entries = entries}
            })
        ):has("class=\"nuppdoc-overview nuppdoc-overview-1\"")
    )
    entries[9] = "[`item9`](#item9)"
    assert(
        html.markdownHtml(
            markdown.overview({
                {title = "Types", entries = entries}
            })
        ):has("class=\"nuppdoc-overview nuppdoc-overview-2\"")
    )
end

function M.typeMemberOverviewsShareModuleColumnsAndGroupKinds()
    local module, errors = doc.extract(
        [[
export record Catalog
    zeta: string
    alpha: string
    constructor(self) end
    function zetaMethod(self): nil end
    function alphaMethod(self, value: string): nil end
    function alphaMethod(self, value: number): nil end
    function zetaStatic(): Catalog end
    function alphaStatic(value: Catalog): Catalog end
    metamethod __call: function(self): integer
    type Mode = "small" | "large"
    record Entry
        value: string
    end
end
]],
        "src/catalog.nupp",
        "catalog"
    )
    assert(module, errors and errors[1] and errors[1].msg)
    local markdown = doc.markdown({module})
    local overview = assert(OVERVIEWPATTERN:find(markdown)?.:get(1), markdown)
    local last = 0
    for _, title in ipairs({"Constructors", "Static methods", "Instance methods", "Metamethods", "Types", "Fields"}) do
        local position = assert(overview:index("**" .. title:lower() .. "**"), title)
        assert(position > last, "member groups out of order")
        last = position
    end
    assert(
        overview:has(
            "- [`alphaMethod`](#catalog.Catalog.alphaMethod)\n- [`alphaMethod`](#catalog.Catalog.alphaMethod-overload-2)"
        ),
        overview
    )
    assert(overview:index("[`alphaMethod`]") < overview:index("[`zetaMethod`]"), "methods must be alphabetized")
    assert(overview:index("[`alpha`]") < overview:index("[`zeta`]"), "fields must be alphabetized")
    assert(overview:index("[`alphaStatic`]") < overview:index("[`zetaStatic`]"), "static methods must be alphabetized")
    assert(overview:has("- [`Entry`](#catalog.Catalog.Entry)\n"), overview)
    assert(overview:has("- [`Mode`](#catalog.Catalog.Mode)\n"), overview)
    assert(overview:has("[`__call`](#catalog.Catalog.__call)"), overview)
    assert(not overview:has("<abbr"), "type member overview still includes kind badges")
    assert(not markdown:has("| Name | Kind | Description |"), "member overview still uses a table")
    local rendered = require("nupp.tools.doc.html").markdownHtml(markdown)
    assert(
        not TYPEMEMBEROVERVIEWSSHAREMODULECOLUMNSANDGROUPKINDSPATTERN:test(rendered),
        "type overviews must not add horizontal rules"
    )
    assert(
        rendered:has("class=\"nuppdoc-overview nuppdoc-overview-2\""),
        "eleven members must use the shared two-column layout"
    )
    assert(rendered:has("href=\"#catalog.Catalog.alphaMethod-overload-2\""), rendered)
    assert(rendered:has("<a href=\"#catalog.Catalog.__call\"><code>__call</code></a>"), rendered)
end

function M.typeOverviewsDistinguishReceiverFormsFromStatics()
    local module, errors = doc.extract(
        [[
module widgets
export record Widget<T>
    named: function(self: any)
    typed: function(Widget<T>)
    readonly: function(value: const Widget<T>)
    owned: function(affine(Widget<T>))
    implicit: function(self)
    optional: function(Widget<T>?)
    unrelated: function(elsewhere.Widget<T>)
    shadowed: function<Widget>(value: Widget)
    variadic: function(...: Widget<T>)
    overloaded: function(self, value: string) & function(self, value: number)
    mixed: function(self) & function(value: string)
    function create(value: Widget<T>): Widget<T> end
    function get(self): T end
    interface Nested<U>
        read: function(receiver: const Widget.Nested<U>): U
        function create(): Nested<U> end
    end
end
export record External end
function widgets.External:read(): string return "" end
function widgets.External.stop(takes self: External): nil end
function widgets.External.create(): External end
export struct Native
    function read(): integer return 1 end
end
]],
        "src/widgets.nupp",
        "widgets"
    )
    assert(module, errors and errors[1] and errors[1].msg)
    assert(#errors == 0)
    local items = {}
    for _, item in ipairs(module.items) do
        items[item.name] = item
    end
    local api = require("nupp.tools.doc.api")
    local expected = {
        named = true,
        typed = true,
        readonly = true,
        owned = true,
        implicit = true,
        optional = false,
        unrelated = false,
        shadowed = false,
        overloaded = true,
        mixed = false,
        create = false,
        get = true,
        variadic = false,
    }
    for _, member in ipairs(items.Widget.members) do
        if expected[member.name] ~= nil then
            assert(api.isInstanceMethod(member) == expected[member.name], member.name)
        end
    end
    assert(api.isInstanceMethod(items.Native.members[1]))
    local markdown = require("nupp.tools.doc.markdown").items({items.Widget})
    local overview = assert(OVERVIEWPATTERN:find(markdown)?.:get(1), markdown)
    local static = assert(STATICPATTERN:find(overview)?.:get(1), overview)
    local instance = assert(INSTANCEPATTERN:find(overview)?.:get(1), overview)
    for name, receiver in pairs(expected) do
        assert((receiver and instance or static):has("[`" .. name .. "`]"), name .. "\n" .. overview)
        assert(not (receiver and static or instance):has("[`" .. name .. "`]"), name .. "\n" .. overview)
    end
    assert(markdown:has("**instance methods**\n\n- [`read`](#widgets.Widget.Nested.read)"), markdown)
    assert(markdown:has("**static methods**\n\n- [`create`](#widgets.Widget.Nested.create)"), markdown)
    local external = require("nupp.tools.doc.markdown").items({items.External})
    assert(external:has("**instance methods**\n\n- [`read`](#widgets.External.read)"), external)
    assert(external:has("**static methods**\n\n- [`create`](#widgets.External.create)"), external)
end

function M.extractsStructuredDocsFromTheParserCST()
    local module, errors = doc.extract(SOURCE, "src/math.nupp", "math")
    assert(module, errors and errors[1] and errors[1].msg)
    assert(#errors == 0)
    assert(module.text == "Arithmetic helpers.\nSee the [guide](../guide.html).\nAdds two values.", module.text)
    assert(#module.items == 2, "expected function and record")
    local add = module.items[1]
    assert(add.name == "add" and add.kind == "function")
    assert(add.signature == "function add(left: number, right: number): number", add.signature)
    assert(add.params[1].text == "First value.")
    assert(add.returns[1].text == "Their sum.")
    local point = module.items[2]
    assert(point.name == "Point" and #point.members == 2)
    assert(point.typeargs[1].text == "Coordinate representation.")
    assert(point.members[1].text == "Horizontal coordinate.")
end

function M.typeAliasSignaturesOmitCommentsAndIndentFields()
    local module = assert(
        doc.extract(
            [=[
export type Options = {
    --- The peer name.
    host: string?,
    --[[ An implementation note. ]]
    label: 'keep  two spaces -- literal',
    nested: {
        --- The item count.
        count: integer,
        enabled: boolean
    }
}
export record Container
    --- Configuration for the container.
    type Config = {
        --- A literal marker.
        marker: '--[[ not a comment ]]',
        enabled: boolean
    }
end
]=],
            "src/options.nupp",
            "options"
        )
    )
    local items = {}
    for _, item in ipairs(module.items) do
        items[item.name] = item
    end
    local api = require("nupp.tools.doc.api")
    local signature = api.displaySignature(items.Options)
    assert(
        signature == [[type Options = {
    host: string?,
    label: 'keep  two spaces -- literal',
    nested: {
        count: integer,
        enabled: boolean
    }
}]],
        signature
    )
    assert(items.Options.members[1].text == "The peer name.")
    local nested = api.memberSpelling(items.Container.members[1])
    assert(nested == [=[type Config = {
    marker: '--[[ not a comment ]]',
    enabled: boolean
}]=], nested)
    local field = api.memberSpelling(items.Options.members[3])
    assert(field == [[nested: {
    count: integer,
    enabled: boolean
}]], field)
    local markdown = doc.markdown({module})
    assert(markdown:has(signature), markdown)
    assert(markdown:has("The peer name."), markdown)
    assert(markdown:has("Configuration for the container."), markdown)
    for codematch in CODEPATTERN2:each(markdown) do
        local code = codematch:get(1)
        assert(not code:has("---"), code)
        assert(not code:has("implementation note"), code)
    end
end

function M.recordAndInterfaceOverviewsShowOnlyDeclarationHeaders()
    local module, errors = doc.extract(
        [[
export record Box<T is Value> is Named where true
    @private _hidden: T
    --- The stored value.
    @readonly value: T
    type Shape<U> = {first: U, second: boolean}
    sealed interface View<U is T> is Parent<U>
        read: function(self): U
    end
    constructor(self, value: T)
        self.value = value
    end
    function clear(self): nil
        error("implementation detail")
    end
    function borrow(borrows self): T
        return self.value
    end
    function pair(self): T, boolean
        return self.value, true
    end
    metamethod __tostring: function(self): string
end
export sealed interface Reader<T> is Parent<T>
    read: function(self): T
    close: @nosuspend function(takes self: Reader<T>): nil
end
export record Empty end
]],
        "src/records.nupp",
        "records"
    )
    assert(module, errors and errors[1] and errors[1].msg)
    assert(#errors == 0)
    local api = require("nupp.tools.doc.api")
    local items = {}
    for _, item in ipairs(module.items) do
        items[item.name] = item
    end
    local box, reader, empty = items.Box, items.Reader, items.Empty
    local signature = api.displaySignature(box)
    assert(signature == "record Box<T is Value> is Named where true", signature)
    local nested = api.memberSpelling(box.members[3])
    assert(nested == "sealed interface View<U is T> is Parent<U>", nested)
    local interface = api.displaySignature(reader)
    assert(interface == "sealed interface Reader<T> is Parent<T>", interface)
    assert(api.displaySignature(empty) == "record Empty")
    local markdown = doc.markdown({module})
    for _, header in ipairs({signature, nested, interface, "record Empty"}) do
        assert(markdown:has("```nupp\n" .. header .. "\n```"), markdown)
    end
    for codematch2 in CODEPATTERN2:each(markdown) do
        local code = codematch2:get(1)
        if code:startswith("record ") or code:startswith("interface ") or code:startswith("sealed interface ") then
            assert(not code:has("\n"), code)
        end
    end
    assert(markdown:has("The stored value."), markdown)
    assert(markdown:has("<a id=\"records.Box.value\"></a>"), markdown)
    assert(markdown:has("<a id=\"records.Box.clear\"></a>"), markdown)
    assert(markdown:has("<a id=\"records.Box.View.read\"></a>"), markdown)
    assert(markdown:has("**instance methods**"), markdown)
    assert(not markdown:has("_hidden"), markdown)
    assert(not markdown:has("implementation detail"), markdown)
    local definitions = markdown:count("\nvalue: T\n")
    assert(definitions == 1, markdown)
end

function M.callableModulesDocumentHelpersAndPublishedSuiteMembers()
    local source = [[
module assert
local suite = {}
local private = {}

--- Requires equal values.
--- @param actual the value to compare
--- @param expected the required value
--- @return the actual value
--- @raises string when values differ
--- @export
local function equal(actual: any, expected: any, message: string?): any
    return actual
end
--- Requires an error.
--- @export
local function raises(fn: function(...: any): any, pattern: string?): any end

--- Skips the current case.
function suite.skip(reason: string): never end
--- Builds named cases.
function suite.cases(rows: {any}, name: function(any, integer): string, run: function(any, integer): any): any end
--- Resolves a fixture.
function suite.fixture(key: string, produce: function(string): any): (string, any, boolean) end

function private.hidden(): nil end
local callable = {eq = equal, raises = raises}
callable.suite = suite
export = setmetatable(callable, {__call = original})
]]
    local module, errors = doc.extract(source, "src/assert.nupp", "assert")
    assert(module, errors and errors[1] and errors[1].msg)
    assert(#module.items == 5, "a callable module lost helpers or exposed private declarations")
    local expected = {
        eq = "local function eq(actual: any, expected: any, message: string?): any",
        raises = "local function raises(fn: function(...: any): any, pattern: string?): any",
        ["suite.skip"] = "function suite.skip(reason: string): never",
        [
            "suite.cases"
        ] = "function suite.cases(rows: {any}, name: function(any, integer): string, run: function(any, integer): any): any",
        [
            "suite.fixture"
        ] = "function suite.fixture(key: string, produce: function(string): any): (string, any, boolean)",
    }
    for _, item in ipairs(module.items) do
        assert(item.kind == "function", item.name .. " lost its function signature")
        assert(item.signature == expected[item.name], item.signature)
        assert(item.path == "assert." .. item.name, item.path)
        assert(item.doc.text ~= "", item.name .. " lost its documentation")
        assert(#item.params > 0, item.name .. " lost its parameter details")
        assert(#item.returns > 0, item.name .. " lost its result details")
        if item.name == "eq" then
            assert(item.params[1].text == "the value to compare")
            assert(item.returns[1].text == "the actual value")
            assert(#item.raises == 1 and item.raises[1].type == "string")
        end
        expected[item.name] = nil
    end
    assert(next(expected) == nil, "a callable helper or nested suite member is missing")
end

function M.callableTableAliasesUsePublicKeysWithoutChangingTheirContracts()
    local source = [[
module operations
local type Callable = {map: function(any): any}
--- Returns the input value.
--- @param value the original value
--- @return the same value
--- @raises string when a value is refused
local function _translate<T>(borrows value: T, label: "_translate"): T
    return value
end
local callable = {map = _translate, again = _translate, ["bracket"] = _translate} as Callable
export = setmetatable(callable, {__call = original})
]]
    local module = assert(doc.extract(source, "src/operations.nupp", "operations"))
    assert(#module.items == 3, "public aliases replace the private implementation name")
    local names = {}
    for _, item in ipairs(module.items) do
        names[item.name] = true
        assert(item.path == "operations." .. item.name, item.path)
        assert(
            item.signature == 'local function ' .. item.name .. '<T>(borrows value: T, label: "_translate"): T',
            item.signature
        )
        assert(item.typeargs[1].name == "T" and item.params[1].mode == "borrows")
        assert(item.params[1].text == "the original value" and item.returns[1].text == "the same value")
        assert(item.raises[1].type == "string" and item.doc.text == "Returns the input value.")
    end
    assert(names.map and names.again and names.bracket and not names._translate)
end

function M.assignedModuleCallablesKeepTheirLocalOverloadsAndPublicNames()
    local source = [[
module operations
local api = {}
local foreign = {}
--- Applies the callback.
--- @param count the invocation count
--- @param body the scoped callback
--- @return the callback results
local invoke: function<R...>(scoped body: function(): R...): R...
    & function<R...>(count: integer, scoped body: function(): R...): R...
local hidden: function(): nil
api.run = invoke
api.again = invoke
foreign.hidden = hidden
return api
]]
    local module, errors = doc.extract(source, "src/operations.nupp", "operations")
    assert(module, errors and errors[1] and errors[1].msg)
    assert(#module.items == 2, "only assignments onto the exported table publish local callables")
    local names = {}
    for _, item in ipairs(module.items) do
        names[item.name] = true
        assert(item.kind == "function" and item.path == "operations." .. item.name)
        assert(item.signature:has("local " .. item.name .. ": function<R...>"), item.signature)
        assert(item.signature:has("& function<R...>"), "an overload was lost")
        assert(#item.params == 2 and item.params[2].mode == "scoped")
        assert(item.params[1].text == "the invocation count" and item.returns[1].type == "R...")
        assert(item.doc.text == "Applies the callback.")
    end
    assert(names.run and names.again and not names.invoke and not names.hidden)
end

function M.overloadedMembersKeepEveryContractWithDistinctHtmlAnchors()
    local module = assert(
        doc.extract(
            [[
export record Codec
    --- Encodes a string.
    function encode(self, value: string): string return value end
    --- Encodes a number.
    function encode(self, value: number): string return tostring(value) end
end
]],
            "src/codec.nupp",
            "codec"
        )
    )
    local item = module.items[1]
    assert(#item.members == 2 and item.members[1].path == item.members[2].path)
    local out = {}
    renderMarkdownItem(out, item)
    local text = table.concat(out)
    local ids = {}
    for idmatch in IDPATTERN:each(text) do
        local id = idmatch:get(1)
        assert(not ids[id], "duplicate rendered anchor " .. id)
        ids[id] = true
    end
    assert(ids["codec.Codec.encode"] and ids["codec.Codec.encode-overload-2"])
    assert(text:has("href=\"#codec.Codec.encode-overload-2\""), "the overload summary lost its target")
    assert(text:has("Encodes a string.") and text:has("Encodes a number."))
    assert(item.members[2].path == "codec.Codec.encode", "rendering mutated the semantic member path")
end

function M.qualifiedDeclarationsCompleteSelfAliasesWithoutDuplicatingPublicContracts()
    local dir = tempProject({
        [
            "src/package/init.nupp"
        ] = [[
module package
local source = require("package.internal.contract")
--- The public resource.
export type Resource = package.Resource
export type Message = source.Message
]],
        [
            "src/contracts.nupp"
        ] = [[
module contracts
interface package.Resource
    close: function(self): nil
    interface Status
        interface Detail
            code: integer
        end
    end
end
]],
        [
            "src/package/internal/contract.nupp"
        ] = [[
@!internal
module package.internal.contract
export interface Message
    text: string
end
]],
        [
            "src/package/internal/implementation.nupp"
        ] = [[
@!internal
module package.internal.implementation
record package.Message
    implementationOnly: integer
end
]],
    })
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "json", output = "api.json"}) == 0)
    local model = assert(require("testjson").decode(readFile(dir .. "/api.json")))
    local items = {}
    for _, module in ipairs(model.modules) do
        if module.name == "package" then
            for _, item in ipairs(module.items) do
                assert(not items[item.path], "duplicate public declaration " .. item.path)
                items[item.path] = item
            end
        end
    end
    assert(items["package.Resource"].kind == "interface")
    assert(items["package.Resource"].members[1].name == "close")
    local status = items["package.Resource"].members[2]
    assert(status.path == "package.Resource.Status", status.path)
    local detail = status.members[1]
    assert(detail.path == "package.Resource.Status.Detail", detail.path)
    assert(detail.members[1].path == "package.Resource.Status.Detail.code", detail.members[1].path)
    assert(items["package.Resource"].doc.text == "The public resource.")
    assert(items["package.Message"].kind == "interface" and items["package.Message"].members[1].name == "text")
    os.execute("rm -rf '" .. dir .. "'")
end

function M.moduleGroupsAndMemberSummariesKeepDistinctAnchors()
    local module = assert(
        doc.extract([[module types
export record Node
    members: {string}
end
]], "src/types.nupp", "types")
    )
    local rendered = require("nupp.tools.doc.html").markdownHtml(doc.markdown({module}), {}, 0)
    local seen = {}
    for idmatch2 in IDPATTERN2:each(rendered) do
        local id = idmatch2:get(1)
        assert(not seen[id], "duplicate anchor " .. id)
        seen[id] = true
    end
    assert(seen.types and seen["types-group"] and seen["types.Node.members"])
    assert(seen["types.Node.members-overview"])
end

function M.builtinNestedMembersUsePublicPaths()
    local standard = assert(require("nupp.tools.doc.stdlib").page({path = "api"}))
    local checked = 0

    local function members(item)
        for _, member in ipairs(item.members or {}) do
            local expected = item.path .. "." .. member.name
            assert(member.path == expected, member.path .. " should be " .. expected)
            checked = checked + 1
            members(member)
        end
    end

    for _, library in ipairs(standard.modules) do
        for _, item in ipairs(library.items) do
            members(item)
        end
    end
    for _, item in ipairs(standard.typeItems) do
        members(item)
    end
    assert(checked > 100, "the builtin member inventory was not checked")
end

function M.builtinContractsCompleteSourceSelfAliasesOnlyOnce()
    local owned = assert(
        doc.extract(
            [[
module resources
--- The source-owned description.
export type Resource = resources.Resource
]],
            "src/resources.nupp",
            "resources"
        )
    )
    local builtin = assert(
        doc.extract(
            [[
interface resources.Resource
    close: function(self): nil
end
]],
            "decls/resources.d.nupp",
            "resources"
        )
    )
    local stdlib = require("nupp.tools.doc.stdlib")
    local modules = {owned}
    local page = {
        path = "api",
        title = "API reference",
        modules = {builtin},
        globalItems = {},
        typeItems = {},
        annotationItems = {},
        navigation = {globals = {}},
    }
    stdlib.merge(modules, page)
    stdlib.merge(modules, page)
    assert(#owned.items == 1, "merging the same builtin contract must be idempotent")
    local item = owned.items[1]
    assert(item.kind == "interface" and #item.members == 1 and item.members[1].name == "close")
    assert(item.doc.text == "The source-owned description.")
    assert(item.signature == "interface resources.Resource", item.signature)
end

function M.sourceOverloadsKeepTheirSignaturesWhenBuiltinDeclarationsDiffer()
    local owned = assert(
        doc.extract(
            [[
--- Reads a named resource.
function read(name: string): string return name end
--- Reads a numbered resource.
function read(index: integer): string return tostring(index) end
]],
            "src/resources.nupp",
            "resources"
        )
    )
    local builtin = assert(
        doc.extract(
            [[
--- Reads a host resource.
function read(handle: any, mode: string?): any end
]],
            "decls/resources.d.nupp",
            "resources"
        )
    )
    builtin.items[1].lua = true
    local page = {
        path = "api",
        title = "API reference",
        modules = {builtin},
        globalItems = {},
        typeItems = {},
        annotationItems = {},
        navigation = {globals = {}},
    }
    require("nupp.tools.doc.stdlib").merge({owned}, page)
    assert(#owned.items == 2, "a builtin signature must not become a third source overload")
    local signatures = {}
    for _, item in ipairs(owned.items) do
        signatures[item.signature] = true
        assert(item.doc.text ~= "Reads a host resource.", "builtin prose replaced authored prose")
    end
    assert(signatures["function read(name: string): string"])
    assert(signatures["function read(index: integer): string"])
    assert(owned.items[1].lua or owned.items[2].lua, "builtin Lua provenance disappeared")
end

function M.castedFunctionBindingsKeepSourceContractsAndOverloadDetails()
    local owned = assert(
        doc.extract(
            [[
module io
--- Opens a filename or path.
--- @param path the filename
export const open = implementation as function(path: string | Path): File
--- Starts a child or opens a shell pipe.
--- @param options the child options
--- @param cmd the shell command
--- @param mode the pipe mode
--- @return the acquired owner
--- @return the failure reason
export const popen = (implementation as (function(options: Process.Options): (Process?, Error?)
    & function(cmd: string, mode: string?): (File?, string?)))
export const erased = (implementation as function(): string) as any
export const annotated: function<F is string>(value: F): integer = implementation as any
export const anonymous = implementation as ((function(string): integer) & (function(string, boolean): boolean))
]],
            "src/io.nupp",
            "io"
        )
    )
    local builtin = assert(
        doc.extract(
            [[
local open: function(path: string): File
local popen: function(cmd: string, mode: string?): File
]],
            "decls/io.d.nupp",
            "io"
        )
    )
    require("nupp.tools.doc.stdlib").merge({owned}, {
        path = "api",
        title = "API",
        modules = {builtin},
        globalItems = {},
        typeItems = {},
        annotationItems = {},
        navigation = {globals = {}},
    })
    local items = {}
    for _, item in ipairs(owned.items) do
        items[item.name] = item
    end
    assert(items.open.kind == "function" and items.open.signature:has("string | Path"))
    assert(items.popen.kind == "function" and items.popen.signature:has("Process.Options"))
    assert(#items.popen.params == 3 and items.popen.params[3].name == "options")
    assert(items.popen.params[3].text == "the child options")
    assert(items.popen.returns[1].type == "(Process?) | (File?)")
    assert(items.popen.returns[2].type == "(Error?) | (string?)")
    assert(items.erased.kind == "variable" and not items.erased.signature:has("function"))
    assert(items.annotated.kind == "function" and items.annotated.params[1].name == "value")
    assert(#items.anonymous.params == 2, "unnamed parameters retain their separate positions")
end

function M.callableFormsKeepArgumentsResultsAndExamplesTogether()
    local module = assert(
        doc.extract(
            [[
module io
--- Starts a child or opens a shell pipe.
export const popen = implementation as(
    --- Starts the program directly.
    ---
    --- ```nupp
    --- local child = io.popen({args = {"git", "status"}})
    --- ```
    --- @form Argument vector
    --- @param options the child options
    --- @return the owned child
    --- @return the process error
    function(options: Process.Options): (Process?, Error?)
    &
    --- Opens a shell pipe.
    --- @form Shell command
    --- @lua
    --- @param cmd the shell command
    --- @param mode the pipe direction
    --- @return the owned pipe
    --- @return the error string
    function(cmd: string, mode: string?): (File?, string?)
)
]],
            "src/io.nupp",
            "io"
        )
    )
    local item = module.items[1]
    item.lua = true
    assert(#module.items == 1 and #item.forms == 2)
    local vector, shell = item.forms[1], item.forms[2]
    assert(vector.title == "Argument vector" and not vector.lua)
    assert(#vector.params == 1 and vector.params[1].name == "options")
    assert(vector.params[1].text == "the child options")
    assert(vector.returns[1].type == "Process?" and vector.returns[2].type == "Error?")
    assert(vector.returns[1].text == "the owned child" and vector.returns[2].text == "the process error")
    assert(shell.title == "Shell command" and shell.lua)
    assert(#shell.params == 2 and shell.params[1].name == "cmd")
    assert(shell.returns[1].type == "File?" and shell.returns[2].type == "string?")
    assert(not vector.signature:has("---"), vector.signature)
    local markdown = doc.markdown({module})
    local first = assert(markdown:index("#### Argument vector"))
    local second = assert(markdown:index("#### Shell command _Lua_", first))
    local vectorText, shellText = markdown:sub(first, second - 1), markdown:sub(second)
    assert(vectorText:has("##### Arguments") and vectorText:has("##### Returns"))
    assert(vectorText:has("the owned child") and vectorText:has("local child"))
    assert(not vectorText:has("the owned pipe") and not vectorText:has("_Lua_"))
    assert(shellText:has("the owned pipe") and not shellText:has("the owned child"))
    assert(not markdown:has("(Process?) | (File?)"), "result correlation was lost")
    local entries = markdown:count("::: api-item io.popen\n")
    assert(entries == 1, "forms became separate API entries")
    local html = require("nupp.tools.doc.html").markdownHtml(markdown)
    assert(html:has("id=\"io.popen.form-1\""), html)
    assert(html:has("id=\"io.popen.form-2\""), html)
    local luaBadges = html:count("class=\"nuppdoc-kind-badge nuppdoc-kind-Lua\"")
    assert(luaBadges == 1 and not html:has("<em>Lua</em>"), html)
    local ids = {}
    for idmatch3 in IDPATTERN:each(html) do
        local id = idmatch3:get(1)
        assert(not ids[id], "duplicate form anchor " .. id)
        ids[id] = true
    end
    local model = require("testjson").decode(doc.json({module}))
    local forms = model.modules[1].items[1].forms
    assert(#forms == 2 and forms[1].returns[2].type == "Error?" and forms[2].returns[2].type == "string?")
end

function M.callableFormsNeedNoTagsAndKeepSharedDefaults()
    local module = assert(
        doc.extract(
            [[
module codec
--- Decodes a value.
--- @param source the encoded value
--- @return the decoded value
--- @raises string when invalid
export const decode: ((function<T>(source: string): T) & (function(source: {integer}): boolean))
export record Decoder
    --- Decodes an input.
    --- @param source the input
    --- @return the decoded input
    decode: ((function(source: string): string) & (function(source: boolean): nil))
end
]],
            "src/codec.nupp",
            "codec"
        )
    )
    local items = {}
    for _, item in ipairs(module.items) do
        items[item.name] = item
    end
    local forms = items.decode.forms
    assert(#forms == 2 and forms[1].title == nil)
    assert(forms[1].typeargs[1].name == "T" and #forms[2].typeargs == 0)
    assert(forms[1].returns[1].type == "T" and forms[2].returns[1].type == "boolean")
    assert(forms[1].params[1].text == "the encoded value" and forms[2].returns[1].text == "the decoded value")
    assert(forms[1].raises[1].type == "string" and forms[2].raises[1].text == "when invalid")
    local member = items.Decoder.members[1]
    assert(#member.forms == 2 and member.forms[2].returns[1].type == "nil")
    local markdown = doc.markdown({module})
    assert(markdown:has("#### `decode(source)`"), markdown)
    assert(markdown:has("##### Type parameters"), markdown)
    local lastForm = assert(markdown:index("id=\"codec.Decoder.decode.form-2\""))
    assert(not markdown:sub(lastForm):has("###### Returns"), "nil-only form acquired a Returns section")
    local model = require("testjson").decode(doc.json({module}))
    local record
    for _, item in ipairs(model.modules[1].items) do
        if item.name == "Decoder" then
            record = item
        end
    end
    assert(#record.members[1].forms == 2)
end

function M.functionDocumentationKeepsCoroutineProtocolsBeforeResults()
    local source = [[
--- Produces a value and receives its continuation flag.
function produce(start: number) yields(number, string) resumes(boolean): string
    return 'done'
end
]]
    local module, errors = doc.extract(source, "src/producer.nupp", "producer")
    assert(module, errors and errors[1] and errors[1].msg)
    local produce = module.items[1]
    assert(
        produce.signature == "function produce(start: number) yields (number, string) resumes (boolean): string",
        produce.signature
    )
    assert(produce.returns[1].type == "string", "protocol packs changed the result contract")
end

-- An example is the one place a doc comment writes a line that looks like a tag and
-- is not one, so a fence has to suspend tag parsing rather than eat the annotation
-- the example exists to show.
function M.aFencedExampleKeepsAnAnnotationRatherThanReadingItAsATag()
    local source = table.concat(
        {
            "--- Renders a value.",
            "---",
            "--- ```nupp",
            "--- @derive(types.debug)",
            "--- local record Point",
            "---     x: integer",
            "--- end",
            "--- ```",
            "---",
            "--- @return the rendering",
            "function render(): string",
            "   return \"\"",
            "end",
        },
        "\n"
    ) .. "\n"
    local module = assert(doc.extract(source, "src/render.nupp", "render"))
    local render = module.items[1]
    assert(render and render.name == "render", "declaration missing")
    assert(render.doc.text:has("@derive(types.debug)"), "the annotation stays in the example: " .. render.doc.text)
    assert(render.doc.tags.derive == nil, "and never became a tag")
    assert(
        render.returns[1] and render.returns[1].text == "the rendering",
        "a tag written after the fence is still read"
    )
end

function M.tildeDocFencesSuspendTagParsingUntilTheirMatchingCloser()
    local parsed = require("nupp.compiler.syntax.docblock").parse({
        "Example:",
        "~~~~nupp",
        "@raises string shown, not declared",
        "~~~",
        "~~~~",
        "@raises string declared",
    })
    assert(parsed.text:has("@raises string shown, not declared"), parsed.text)
    assert(#parsed.raises == 1 and parsed.raises[1].type == "string")
    assert(parsed.raises[1].text == "declared")
end

local DECLARATIONS = table.concat(
    {
        "--[[",
        "# Numbers",
        "",
        "Declarations for the **number** library.",
        "]]",
        "",
        "--- Returns the largest argument.",
        "---",
        "--- @typearg V The compared type.",
        "--- @param ... The numbers to compare.",
        "--- @return The largest of them.",
        "local max: function<V>(...: V): V",
        "",
        "--- A counter.",
        "local record Counter",
        "   --- How far it has counted.",
        "   count: number",
        "",
        "   --- Advances the counter.",
        "   ---",
        "   --- @param by How much to add.",
        "   --- @return The counter itself.",
        "   step: function(c: Counter, by: number): Counter",
        "end",
    },
    "\n"
) .. "\n"

function M.documentsAFileHeaderLongCommentAsTheModule()
    local module = assert(doc.extract(DECLARATIONS, "src/num.d.nupp", "num"))
    assert(module.text == "# Numbers\n\nDeclarations for the **number** library.", module.text)
end

function M.documentsTypedBindingsAsTheFunctionsTheyDeclare()
    local module = assert(doc.extract(DECLARATIONS, "src/num.d.nupp", "num"))
    local max
    for _, item in ipairs(module.items) do
        if item.name == "max" then
            max = item
        end
    end
    assert(max, "typed function binding missing")
    assert(max.kind == "function", max.kind)
    assert(max.typeargs[1].name == "V" and max.typeargs[1].text == "The compared type.")
    assert(max.params[1].name == "..." and max.params[1].type == "V", max.params[1].type)
    assert(max.params[1].text == "The numbers to compare.", max.params[1].text)
    assert(max.returns[1].type == "V" and max.returns[1].text == "The largest of them.")
end

function M.parenthesizedCallablesKeepOverloadsMembersAndPhases()
    local module = assert(
        doc.extract(
            [[
--- Returns a value.
--- @typearg V the element type
local invoke: ((@nosuspend function<V>(value: V): V))
--- Selects a result.
--- @param value the input
--- @param label the optional label
--- @return the selected value
local choose: ((@nosuspend function(value: number): number)
    & ((@nosuspend function(value: number, label: string): string)))
local build: ((@comptime function(T: type): type)
    & ((@comptime function(T: type, flag: boolean): type)))
local mixed: ((@comptime function(T: type): type) & (function(value: number): number))
local value: (number & integer)
record Handlers
    apply: ((@nosuspend function(self: Handlers, value: number): number))
    build: ((@comptime function(T: type): type))
end
]],
            "src/overloads.d.nupp",
            "overloads"
        )
    )
    local items = {}
    for _, item in ipairs(module.items) do
        items[item.name] = item
    end
    assert(items.invoke.kind == "function" and items.invoke.typeargs[1].name == "V")
    assert(items.choose.kind == "function" and #items.choose.params == 2)
    assert(items.choose.params[2].name == "label" and items.choose.params[2].text == "the optional label")
    assert(
        items.choose.returns[1].type == "(number) | (string)" and items.choose.returns[1].text == "the selected value"
    )
    assert(items.choose.signature:has("&"), "overload signature was flattened")
    assert(items.build.comptimeKind == "function" and #items.build.params == 2)
    assert(items.mixed.kind == "function" and items.mixed.comptimeKind == nil)
    assert(items.value.kind == "variable", "a non-callable intersection became a function")
    local members = {}
    for _, member in ipairs(items.Handlers.members) do
        members[member.name] = member
    end
    assert(members.apply.isFunction and #members.apply.params == 2)
    assert(members.build.isFunction and members.build.comptimeKind == "function")
    local model = require("testjson").decode(doc.json({module}))
    assert(model.modules[1].items[1].kind == "function")
end

function M.documentsComptimeCallablesAndTypeHandlesAsCompilerOnly()
    local source = table.concat(
        {
            "local normal: function(): nil",
            "--- Builds a type.",
            "@comptime function newType(T: type): type",
            "   return T",
            "end",
            "",
            "--- Another type builder.",
            "local factory: @comptime function(T: type): type",
            "",
            "--- A type handle.",
            "local text: @comptime type",
            "",
            "--- Compiler operations.",
            "local record Compiler",
            "   call: function(): nil",
            "   --- Builds through a member.",
            "   build: @comptime function(T: type): type",
            "",
            "   --- Holds a type through a member.",
            "   value: @comptime type",
            "end",
        },
        "\n"
    ) .. "\n"
    local module = assert(doc.extract(source, "src/meta.d.nupp", "meta"))
    local items = {}
    for _, item in ipairs(module.items) do
        items[item.name] = item
    end

    assert(items.newType.kind == "function", items.newType.kind)
    assert(items.newType.comptimeKind == "function", items.newType.comptimeKind)
    assert(items.newType.signature == "@comptime function newType(T: type): type", items.newType.signature)
    assert(items.factory.kind == "function" and items.factory.comptimeKind == "function")
    assert(items.text.kind == "variable" and items.text.comptimeKind == "type")

    local members = {}
    for _, member in ipairs(items.Compiler.members) do
        members[member.name] = member
    end
    assert(members.build.isFunction and members.build.comptimeKind == "function")
    assert(not members.value.isFunction and members.value.comptimeKind == "type")

    local markdownRenderer = require("nupp.tools.doc.markdown")
    local htmlRenderer = require("nupp.tools.doc.html")
    local rendered = htmlRenderer.markdownHtml(markdownRenderer.items({items.Compiler}))
    assert(rendered:has("nuppdoc-kind-comptime-function"), rendered)
    assert(rendered:has("nuppdoc-kind-comptime-type"), rendered)

    local markdown = doc.markdown({module})
    local overview = assert(OVERVIEWPATTERN2:find(markdown)?.:get(1), markdown)
    assert(overview:index("**functions**") < overview:index("**comptime**"), overview)
    assert(overview:has("[`newType`](#meta.newType)"), overview)
    local memberOverview = assert(OVERVIEWPATTERN:find(markdown)?.:get(1), markdown)
    assert(memberOverview:index("**static methods**") < memberOverview:index("**comptime**"), memberOverview)
    assert(memberOverview:has("[`build`](#meta.Compiler.build)"), memberOverview)
    assert(markdown:has("### `newType` _comptime function_"), markdown)
    assert(markdown:has("@comptime function(T: type): type"), markdown)
    assert(markdown:has("#### `build` _comptime function_"), markdown)
    assert(markdown:has("#### `value` _comptime type_"), markdown)

    local text = doc.json({module})
    -- One model, one document: keys go out sorted rather than in the order this
    -- process's string hash seed visits them. A string followed by a colon is a key.
    local last, index = {}, 1
    while index <= #text do
        local c = text:sub(index, index)
        if c == "{" then
            last[#last + 1] = ""
        elseif c == "}" then
            last[#last] = nil
        elseif c == '"' then
            local close = index + 1
            while text:sub(close, close) ~= '"' do
                close = close + (text:sub(close, close) == "\\" and 2 or 1)
            end
            local key = text:sub(index + 1, close - 1)
            if text:sub(close + 1, close + 1) == ":" then
                assert(key >= last[#last], key .. " is written after " .. last[#last] .. ":\n" .. text)
                last[#last] = key
            end
            index = close
        end
        index = index + 1
    end
    local model = require("testjson").decode(text)
    assert(model.schemaVersion == 3)
    local modelItems = {}
    for _, item in ipairs(model.modules[1].items) do
        modelItems[item.name] = item
    end
    assert(modelItems.newType.comptimeKind == "function")
    assert(modelItems.text.comptimeKind == "type")
end

function M.documentsFunctionTypedRecordFieldsAsMethods()
    local module = assert(doc.extract(DECLARATIONS, "src/num.d.nupp", "num"))
    local counter
    for _, item in ipairs(module.items) do
        if item.name == "Counter" then
            counter = item
        end
    end
    assert(counter, "record missing")
    local step, count
    for _, member in ipairs(counter.members) do
        if member.name == "step" then
            step = member
        end
        if member.name == "count" then
            count = member
        end
    end
    assert(count and not count.isFunction, "data field must stay a field")
    assert(step and step.isFunction, "function-typed field must document as a method")
    assert(step.params[2].name == "by" and step.params[2].text == "How much to add.")
    assert(step.returns[1].text == "The counter itself.", step.returns[1].text)
    local rendered = {}
    renderMarkdownItem(rendered, counter)
    local html = table.concat(rendered)
    assert(html:has(">Arguments<a") and html:has("<dl class=\"nuppdoc-api-details\">"), html)
    assert(html:has(">Returns<a"), html)
    assert(html:has("How much to add.") and html:has("The counter itself."), html)
    local markdown = doc.markdown({module})
    assert(markdown:has("#### Members"), "member overview missing")
    assert(markdown:has("**instance methods**\n\n- [`step`](#num.Counter.step)"), markdown)
    assert(markdown:has("**fields**\n\n- [`count`](#num.Counter.count)"), markdown)
    assert(markdown:has("#### `step` _method_"), "method sub-heading missing")
    assert(markdown:has("##### Arguments"), "method arguments missing")
    assert(markdown:has("<a id=\"num.Counter.count\"></a>"), "field anchor missing")
    assert(markdown:has("#### `count` _field_"), "field sub-heading missing")
end

function M.rendersFunctionArgumentsAndReturnsAsDescriptionLists()
    local module = assert(
        doc.extract(
            [[
--- Describes a value.
--- @param value The supplied `value`.
--- @return The value again.
export function identity(value: string): string return value end
]],
            "src/example.nupp",
            "example"
        )
    )
    local rendered = {}
    renderMarkdownItem(rendered, module.items[1])
    local html = table.concat(rendered)
    assert(html:has(">Arguments<a") and html:has("<dl class=\"nuppdoc-api-details\">"), html)
    assert(html:has(">Returns<a"), html)
    assert(html:has("<dt><code>value</code> - <code class=\"nuppdoc-token-type\">string</code></dt>"), html)
    assert(html:has("<dt><code class=\"nuppdoc-token-type\">string</code></dt>"), html)
    assert(html:has("The supplied <code>value</code>."), html)
    assert(html:has("The value again."), html)
    local markdown = doc.markdown({module})
    assert(markdown:has("`value` - `string`\n:   The supplied `value`."), markdown)
    assert(markdown:has("`string`\n:   The value again."), markdown)
end

function M.argumentAndReturnTypesLinkOnlyDocumentedTypeReferences()
    local module = assert(
        doc.extract(
            [[
export record Widget end
export record Box<T>
    record Nested
        record Leaf end
    end
    function keep(self, value: T): T end
    function choose(self, value: Widget): Widget end
    function choose(self, value: Box<Widget>): Widget end
end

export type T = string
export function convert(value: Widget | Box<Widget> | nil): Widget? end
export function shape(value: {Widget: number, item: Widget, label: 'Widget'}): Missing end
export function callback(value: function<Widget>(Widget: Widget): Widget): nil end
export function generic<T>(value: T): T end
export function deep(value: Box.Nested.Leaf): Box.Nested.Leaf end
@comptime export function Submitted(F: type): typepack end
export function computed<F>(...: unpackof Submitted(F)): unpackof Submitted(F) end
export function shadowed<Submitted>(...: unpackof Submitted(T)): nil end
]],
            "src/model.nupp",
            "model"
        )
    )
    local markdown = doc.markdown({module})
    assert(markdown:has("[`Box`](#model.Box)"), markdown)
    assert(markdown:has("[`Widget`](#model.Widget)"), markdown)
    assert(markdown:has("[`Box.Nested.Leaf`](#model.Box.Nested.Leaf)"), markdown)
    local html = require("nupp.tools.doc.html").markdownHtml(markdown)
    for termmatch in TERMPATTERN:each(html) do
        local term = termmatch:get(1)
        assert(not term:has("<span"), "argument and return types must not use syntax highlighting: " .. term)
        assert(term:has("class=\"nuppdoc-token-type\""), term)
    end
    local convert = assert(CONVERTPATTERN:find(html)?.:get(1), html)
    local args = assert(TERMPATTERN:find(convert)?.:get(1), convert)
    local links = convert:count("href=\"#model.Widget\"")
    assert(links == 3, convert)
    local text = TEXTPATTERN:replace(args, ""):replace("&lt;", "<"):replace("&gt;", ">")
    assert(text == "value - Widget | Box<Widget> | nil", text)
    for _, anchor in ipairs({"model.Box.choose", "model.Box.choose-overload-2"}) do
        local overload = assert(
            html:match('id="' .. OVERLOADPATTERN:replace(anchor, "%${1}") .. '"(.-)</section>'),
            html
        )
        local overloadLinks = overload:count("href=\"#model.Widget\"")
        assert(overloadLinks == 2, overload)
    end
    assert(args:has("href=\"#model.Box\""), args)
    local shape = assert(SHAPEPATTERN:find(html)?.:get(1), html)
    local shapeArgs = assert(TERMPATTERN:find(shape)?.:get(1), shape)
    local shapeText = TEXTPATTERN:replace(shapeArgs, ""):replace("&#39;", "'")
    assert(shapeText == "value - {Widget: number, item: Widget, label: 'Widget'}", shapeText)
    local count = shape:count("href=\"#model.Widget\"")
    assert(count == 1, "field names and quoted literals must not link: " .. shape)
    for _, name in ipairs({"generic", "callback", "Box.keep"}) do
        local body = assert(html:match('id="model.' .. name:replace(".", "%.") .. '"(.-)</section>'), html)
        assert(not body:has("href=\"#model.T\""), body)
        assert(not body:has("href=\"#model.Widget\""), body)
    end
    for codematch3 in CODEPATTERN3:each(convert) do
        local code = codematch3:get(1)
        assert(not code:has("<a "), code)
    end
    local computed = assert(COMPUTEDPATTERN:find(html)?.:get(1), html)
    local computedLinks = computed:count("href=\"#model.Submitted\"")
    assert(computedLinks == 2, "computed argument and result packs must link their type function: " .. computed)
    local shadowed = assert(SHADOWEDPATTERN:find(html)?.:get(1), html)
    assert(not shadowed:has("href=\"#model.Submitted\""), "a generic binder linked to a global declaration")
end

function M.fieldTypesLinkToDocumentedTypes()
    local module = assert(
        doc.extract(
            [[
export record Widget end
export record Box<T>
    value: Widget | {Widget}
    generic: T
    label: string
end
]],
            "src/model.nupp",
            "model"
        )
    )
    local markdown = doc.markdown({module})
    local field = assert(FIELDPATTERN:find(markdown)?.:get(1))
    assert(field:has("`value:` [`Widget`](#model.Widget) `| {`[`Widget`](#model.Widget)`}`"), field)
    local generic = assert(GENERICPATTERN:find(markdown)?.:get(1))
    local label = assert(LABELPATTERN:find(markdown)?.:get(1))
    assert(generic:has("```nupp\ngeneric: T\n```"), generic)
    assert(label:has("```nupp\nlabel: string\n```"), label)
end

function M.argumentTypesResolveImportedAliasesAndPageDepth()
    local dir = tempProject({
        ["src/models.nupp"] = "module models\nexport record Widget end\n",
        [
            "src/use.nupp"
        ] = [[
module use
local other = require("models")
local {type Widget as Imported} = require("models")
export function first(value: other.Widget): Imported end
]],
    })
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "site", output = "site"}) == 0)
    local page = readFile(dir .. "/site/modules/use/index.html")
    local markdown = readFile(dir .. "/site/modules/use/llms.txt")
    os.execute("rm -rf '" .. dir .. "'")
    assert(markdown:has("[`other.Widget`](../../modules/models/index.html#models.Widget)"), markdown)
    assert(markdown:has("[`Imported`](../../modules/models/index.html#models.Widget)"), markdown)
    local _, count = COUNTPATTERN:replace(page, "")
    assert(count >= 2, page)
end

function M.argumentTypesLinkToTheMostSpecificNamespacePage()
    local parent = assert(doc.extract("export record derive\n    record Info end\nend\n", "src/types.nupp", "types"))
    local nested = assert(doc.extract("export record Info end\n", "src/types/derive.nupp", "types.derive"))
    local consumer = assert(
        doc.extract("export function event(info: types.derive.Info): nil end\n", "src/events.nupp", "events")
    )
    local links = urls.symbolLinkIndex({parent, nested, consumer})
    assert(links["types.derive.Info"] == "modules/types/derive/index.html#types.derive.Info")
    local markdown = require(
        "nupp.tools.doc.markdown"
    ).render({consumer}, nil, {parent, nested, consumer}, nil, "../../")
    assert(markdown:has("[`types.derive.Info`](../../modules/types/derive/index.html#types.derive.Info)"), markdown)
end

function M.rendersQuotedTypesWithoutDoubleEscaping()
    local module = assert(
        doc.extract(
            [[
export function choose(option: 'collect' | 'rock & roll'): 'collect' end
]],
            "src/example.nupp",
            "example"
        )
    )
    local rendered = {}
    renderMarkdownItem(rendered, module.items[1])
    local html = assert(HTMLPATTERN:find(table.concat(rendered))?.:get(1))
    local text = html:replace("&#39;", "'")
    assert(text:has("'collect'"), html)
    assert(text:has("'rock &amp; roll'"), html)
    assert(not html:has("&amp;#39;"), html)
    assert(not html:has("&amp;amp;"), html)
end

function M.documentsReceiversAndOmitsNilOnlyReturns()
    local module = assert(
        doc.extract(
            [[
export record Box<T>
    constructor(self, value: T) end
    function clear(self): nil end
    function explicit(self: any): nil end
    function readonly(self: const Box<T>): nil end
    function pair(self): nil, string return nil, "value" end
end
export function free(self: any): nil end
export function callback(): function(): nil end
]],
            "src/example.nupp",
            "example"
        )
    )
    local items = {}
    for _, item in ipairs(module.items) do
        items[item.name] = item
    end
    local members = {}
    for _, member in ipairs(items.Box.members) do
        members[member.name] = member
    end
    assert(#members.constructor.params == 1 and members.constructor.params[1].name == "value")
    assert(members.constructor.params[1].type == "T")
    assert(members.constructor.returns[1].type == "example.Box<T>")
    assert(members.clear.params[1].type == "example.Box<T>")
    assert(members.explicit.params[1].type == "example.Box<T>")
    assert(members.readonly.params[1].type == "const example.Box<T>")
    assert(items.free.params[1].type == "any")
    local api = require("nupp.tools.doc.api")
    assert(not api.displaySignature(items.free):has(": nil"))
    assert(api.displaySignature(items.callback):has("function(): nil"))
    assert(not api.memberSpelling(members.clear):has(": nil"))
    assert(api.memberSpelling(members.pair):has(": (nil, string)"))
    local markdown = doc.markdown({module})
    assert(markdown:has("`self` - [`example.Box`](#example.Box)`<T>`"), markdown)
    local free = FREEPATTERN:find(markdown)?.:get(1) or assert(EXAMPLEFREEPATTERN:find(markdown)?.:get(1))
    assert(not free:has("Returns"), free)
    local rendered = require("nupp.tools.doc.html").markdownHtml(require("nupp.tools.doc.markdown").items({items.free}))
    assert(not rendered:has(">Returns<a"))
end

local NESTED_DECLARATIONS = table.concat(
    {
        "--- Holds a nested type.",
        "local record Config",
        "   type Mode = 'auto' | 'manual'",
        "   --- Nested settings.",
        "   record Settings",
        "      type Value = string",
        "      --- Whether it is enabled.",
        "      enabled: boolean",
        "",
        "      --- Applies the settings.",
        "      --- @param text The text to apply to.",
        "      --- @return The result.",
        "      apply: function(self: Settings, text: string): string",
        "",
        "      --- Resets the settings.",
        "      reset: function(self: Settings): nil",
        "   end",
        "end",
    },
    "\n"
) .. "\n"

function M.documentsNestedTypesAsTheirOwnSubHeadingWithMembers()
    local module = assert(doc.extract(NESTED_DECLARATIONS, "src/config.d.nupp", "config"))
    local config
    for _, item in ipairs(module.items) do
        if item.name == "Config" then
            config = item
        end
    end
    assert(config, "record missing")
    local settings
    for _, member in ipairs(config.members) do
        if member.name == "Settings" then
            settings = member
        end
    end
    assert(settings and settings.isType, "nested type must document as a type, not a flattened field")
    local enabled, apply
    for _, member in ipairs(settings.members) do
        if member.name == "enabled" then
            enabled = member
        end
        if member.name == "apply" then
            apply = member
        end
    end
    assert(enabled and not enabled.isFunction, "nested type's own data field must stay a field")
    assert(apply and apply.isFunction, "nested type's own function-typed field must document as a method")
    assert(apply.returns[1] and apply.returns[1].text == "The result.", apply.returns[1] and apply.returns[1].text)
    local markdown = doc.markdown({module})
    assert(markdown:has("#### `Settings` _record_"), "nested type heading missing")
    assert(markdown:has("##### Members"), "nested type's own overview missing")
    assert(
        markdown:has("**instance methods**\n\n- [`apply`](#config.Config.Settings.apply)"),
        "nested type's own method list missing"
    )
    assert(markdown:has("##### `enabled` _field_"), "nested type's own field sub-heading missing")
    assert(markdown:has("<a id=\"config.Config.Settings.enabled\"></a>"), "nested type's own field anchor missing")
    local rendered = require("nupp.tools.doc.html").markdownHtml(markdown)
    for _, member in ipairs({
        {name = "Mode", level = 4},
        {name = "Settings", level = 4},
        {name = "Settings.Value", level = 5},
        {name = "Settings.enabled", level = 5},
        {name = "Settings.apply", level = 5},
    }) do
        local path = "config.Config." .. member.name
        assert(markdown:has("::: api-item " .. path .. "\n"), "member section missing")
        assert(
            rendered:has('<section class="nuppdoc-api-item" id="' .. path .. '"><h' .. member.level .. '>'),
            "member must use the shared section renderer and retain its heading level"
        )
        local _, anchors = rendered:gsub('id="' .. path:replace(".", "%.") .. '"', "")
        assert(anchors == 1, "member anchor must occur exactly once")
        assert(rendered:has('href="#' .. path .. '"'), "member link missing")
    end
    assert(rendered:has("id=\"config.Config.Settings.apply.arguments\""), "method argument scope missing")
end

local ANNOTATED_DECLARATIONS = table.concat(
    {
        "--- An open handle.",
        "local record Handle",
        "   --- Whether it is closed.",
        "   isReleased: function(self): boolean",
        "",
        "   --- Closes the handle.",
        "   --- @param self this handle",
        "   --- @return whether the close succeeded",
        "   @deprecated('use release')",
        "",
        "   close: function(takes self: Handle): boolean",
        "end",
    },
    "\n"
) .. "\n"

-- An annotation is parsed before the entry it modifies, so the `---` run written above
-- it attaches to the `@` rather than to the declaration underneath. Reading the entry
-- alone answered nothing, and the member silently lost its prose and every `@param` and
-- `@return` description while its unannotated siblings kept theirs. Annotations and
-- parameter modes are both public declaration metadata as well.
function M.documentsAnnotationsAndParameterModes()
    local module = assert(doc.extract(ANNOTATED_DECLARATIONS, "src/handle.d.nupp", "handle"))
    local handle
    for _, item in ipairs(module.items) do
        if item.name == "Handle" then
            handle = item
        end
    end
    assert(handle, "record missing")
    local close, isReleased
    for _, member in ipairs(handle.members) do
        if member.name == "close" then
            close = member
        end
        if member.name == "isReleased" then
            isReleased = member
        end
    end
    assert(isReleased and isReleased.text ~= "", "an unannotated member documents")
    assert(close, "the annotated member is missing entirely")
    assert(close.text == "Closes the handle.", close.text)
    assert(close.params[1] and close.params[1].text == "this handle", close.params[1] and close.params[1].text)
    assert(
        close.returns[1] and close.returns[1].text == "whether the close succeeded",
        close.returns[1] and close.returns[1].text
    )
    assert(
        close.annotations and close.annotations[1]:index("@deprecated") == 1,
        close.annotations and close.annotations[1]
    )
    assert(not isReleased.annotations, "an unannotated member carries no annotations")
    assert(close.params[1].mode == "takes", tostring(close.params[1].mode))

    local markdown = doc.markdown({module})
    assert(markdown:has("`@deprecated"), "the annotation is not rendered")
    assert(markdown:has("`takes self` - ["), "the parameter mode is not rendered")
    local rendered = {}
    renderMarkdownItem(rendered, handle)
    assert(table.concat(rendered):has("class=\"nuppdoc-annotation\" data-annotation=\"deprecated\">@deprecated"))
end

function M.documentsBorrowedResultsWithoutRepeatingTheirSources()
    local source = table.concat(
        {
            "--- Views a byte range.",
            "--- @param source The array backing the view.",
            "--- @return The checked view.",
            "function view(borrows source: uint8[?]): Span<uint8> borrows (source)",
            "   return nil as Span<uint8>",
            "end",
        },
        "\n"
    )
    local module = assert(doc.extract(source, "src/view.nupp", "view", {includePrivate = true}))
    local view = assert(module.items[1])
    assert(view.signature == "function view(borrows source: uint8[?]): Span<uint8>", view.signature)
    assert(view.returns[1].type == "Span<uint8>", view.returns[1].type)

    local markdown = doc.markdown({module})
    assert(markdown:has("function(borrows source: uint8[?]): Span<uint8>"), markdown)
    assert(not markdown:has("Span<uint8> borrows (source)"), markdown)
end

function M.documentsDeprecatedMigrationMetadata()
    local source = table.concat(
        {
            "--- The compatibility entry point.",
            '@deprecated(reason = "legacy protocol", replacement = "connect")',
            "function legacyConnect(): nil end",
        },
        "\n"
    )
    local module = assert(doc.extract(source, "src/client.nupp", "client", {includePrivate = true}))
    local item = module.items[1]
    assert(
        item.annotations and item.annotations[1] == '@deprecated(reason="legacy protocol", replacement="connect")',
        item.annotations and item.annotations[1]
    )
    local markdown = doc.markdown({module})
    assert(markdown:has("`@deprecated(reason="), "deprecated metadata is not rendered")
    assert(markdown:has("replacement="), "deprecated replacement is not rendered")
end

function M.documentsInheritedContractsMetamethodsAndInlineMethods()
    local source = table.concat(
        {
            "--- A callable task.",
            "record Task<T is Value> is Named, Runnable where true",
            "   --- Builds a task.",
            "   metamethod __call: function(self, value: T): self",
            "   --- Describes it.",
            "   --- @param prefix Leading text.",
            "   --- @return Description.",
            "   function describe(prefix: string): string",
            "      return prefix",
            "   end",
            "end",
        },
        "\n"
    )
    local module = assert(doc.extract(source, "src/task.nupp", "task", {includePrivate = true}))
    local task = module.items[1]
    assert(task.signature == "record Task<T is Value> is Named, Runnable where true", task.signature)
    assert(not task.signature:has("---"), task.signature)
    assert(task.members[1].name == "__call" and task.members[1].isMetamethod)
    assert(task.members[2].name == "describe" and task.members[2].isFunction)
    assert(task.members[2].params[1].name == "prefix")
end

function M.typeOverviewsIncludeImplementedContractsWithoutOwnMembers()
    local module, errors = doc.extract(
        [[
module contracts
export interface Named
    name: string
end
export interface Reader<T>
    read: function(self): T
end
export interface ChildReader<T> is Reader<T>
end
export record Task<T is Reader<string>> is Named, Reader<T>
    record Child is Named
    end
end
export record Unknown is External<string>
end
export record Plain
end
]],
        "src/contracts.nupp",
        "contracts"
    )
    assert(module, errors and errors[1] and errors[1].msg)
    local items = {}
    for _, item in ipairs(module.items) do
        items[item.name] = item
    end
    assert(items.Task.supertypes[1] == "Named")
    assert(items.Task.supertypes[2] == "Reader<T>")
    assert(items.Task.members[1].supertypes[1] == "Named")
    local markdown = doc.markdown({module})
    assert(
        markdown:has("**implements**\n\n- [`Named`](#contracts.Named)\n- [`Reader<T>`](#contracts.Reader)"),
        markdown
    )
    assert(markdown:has("##### Members\n\n::: api-overview\n**implements**\n\n- [`Named`](#contracts.Named)"), markdown)
    assert(markdown:has("**implements**\n\n- [`Reader<T>`](#contracts.Reader)"), markdown)
    assert(markdown:has("**implements**\n\n- `External<string>`"), markdown)
    assert(not markdown:has("](External"), "an undocumented contract must not become a broken link")
    local plain = require("nupp.tools.doc.markdown").items({items.Plain})
    assert(not plain:has("**implements**"), plain)
    local model = require("testjson").decode(doc.json({module}))
    for _, item in ipairs(model.modules[1].items) do
        if item.name == "Task" then
            assert(item.supertypes[2] == "Reader<T>")
            assert(item.members[1].supertypes[1] == "Named")
        end
    end
end

function M.implementedContractLinksSurvivePrivateAndNestedReexports()
    local dir = tempProject({
        ["src/contracts.nupp"] = [[
module contracts
export interface Reader<T>
    read: function(self): T
end
]],
        [
            "src/internal/model.nupp"
        ] = [[
module internal.model
local {type Reader as SourceReader} = require("contracts")
export record Worker<T> is SourceReader<T>
    record Child is SourceReader<string>
    end
end
export record Empty is SourceReader<string>
end
]],
        [
            "src/api.nupp"
        ] = [[
module api
local hidden = require("internal.model")
export type Worker<T> = hidden.Worker<T>
export record Holder
    type Empty = hidden.Empty
end
]],
        [
            "src/direct.nupp"
        ] = [[
module direct
local {type Reader as ImportedReader} = require("contracts")
export record Worker<T> is ImportedReader<T>
end
export record Holder
    record Child<T> is ImportedReader<T>
    end
end
]],
    })
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "site", output = "site"}) == 0)
    local api = readFile(dir .. "/site/modules/api/llms.txt")
    local direct = readFile(dir .. "/site/modules/direct/llms.txt")
    local generic = "**implements**\n\n- [`contracts.Reader<T>`](../../modules/contracts/index.html#contracts.Reader)"
    assert(api:has(generic), api)
    assert(direct:has(generic), direct)
    local concrete = "**implements**\n\n- [`contracts.Reader<string>`](../../modules/contracts/index.html#contracts.Reader)"
    local count = api:count("**implements**")
    assert(count == 3, "root, nested record and nested alias must retain their contracts")
    assert(api:has(concrete), api)
    assert(not api:has("SourceReader") and not api:has("hidden."), api)
    local html = readFile(dir .. "/site/modules/api/index.html")
    assert(
        html:has(
            "<a href=\"../../modules/contracts/index.html#contracts.Reader\"><code>contracts.Reader&lt;T&gt;</code></a>"
        ),
        html
    )
    os.execute("rm -rf '" .. dir .. "'")
end

-- A module's functions are the ones called through the module. A method belongs to
-- its type, whether the record declared it, the implementation carried the prose, or
-- the type it extends is one this module never documents.
function M.documentsMethodImplementationsUnderTheirOwnType()
    local source = table.concat(
        {
            "--- A worker.",
            "record job.Worker",
            "   --- Sends a value.",
            "   send: function(job.Worker, any)",
            "   stop: function(job.Worker)",
            "end",
            "",
            "function job.Worker:send(value: any): nil",
            "end",
            "",
            "--- Stops it.",
            "--- @raises string when it already stopped",
            "function job.Worker:stop(): nil",
            "end",
            "",
            "--- Starts one.",
            "function job.spawn(): job.Worker",
            "   return nil",
            "end",
            "",
            "function Elsewhere:extend(): nil",
            "end",
        },
        "\n"
    )
    local module = assert(doc.extract(source, "src/job.nupp", "job", {includePrivate = true}))
    local listed = {}
    for _, item in ipairs(module.items) do
        listed[item.name] = item
    end
    assert(
        not listed["job.Worker:send"] and not listed["job.Worker:stop"],
        "a method must not be listed among the module's own functions"
    )
    assert(listed["job.spawn"], "a module-level function must stay listed")
    local worker = assert(listed["Worker"], "record missing")
    local send, stop
    for _, member in ipairs(worker.members) do
        if member.name == "send" then
            send = member
        end
        if member.name == "stop" then
            stop = member
        end
    end
    assert(send and send.text == "Sends a value.", "the declaration keeps its prose")
    assert(stop and stop.text == "Stops it.", "the implementation supplies what it lacked")
    assert(stop.raises[1].type == "string", "raises must fold in too")
    assert(stop.raises[1].text == "when it already stopped", "with their condition")
    assert(#worker.members == 2, "folding must not duplicate a declared method")
    -- A method hung off a table this module never hands back has no spelling a reader
    -- could call it through, so listing it would only be noise.
    assert(not listed["Elsewhere:extend"], "a method on an unreachable table is not listed")
end

function M.foldsMethodsWrittenWithAnExplicitReceiverAndHidesAPrivateTypesOwn()
    local source = table.concat(
        {
            "--- A worker.",
            "--- @export",
            "record job.Worker",
            "   --- Sends a value.",
            "   send: function(borrows self: job.Worker, value: any): nil",
            "   stop: function(takes self: job.Worker): nil",
            "end",
            "",
            "function job.Worker.send(borrows self: job.Worker, value: any): nil",
            "end",
            "",
            "--- Stops it.",
            "--- @raises string when it already stopped",
            "function job.Worker.stop(takes self: job.Worker): nil",
            "end",
            "",
            "--- The sole runtime representation.",
            "local record WorkerImpl is job.Worker",
            "end",
            "",
            "--- Sends through the implementation.",
            "function WorkerImpl.send(borrows self: WorkerImpl, value: any): nil",
            "end",
            "",
            "--- Starts one.",
            "function job.spawn(): job.Worker",
            "   return nil",
            "end",
        },
        "\n"
    )
    local module = assert(doc.extract(source, "src/job.nupp", "job"))
    local listed = {}
    for _, item in ipairs(module.items) do
        listed[item.name] = item
    end
    assert(listed["job.spawn"], "a module-level function must stay listed")
    assert(
        not listed["job.Worker.send"] and not listed["job.Worker.stop"],
        "an explicit receiver is still a method, not a function of the module"
    )
    -- The type is private, so the reader has no value to call this on and no
    -- declaration to read it against. It goes wherever its type went.
    assert(not listed["WorkerImpl"], "a private type must stay out of the listing")
    assert(
        not listed["WorkerImpl.send"],
        "a private type's method must go with the type rather than list as a function"
    )
    local worker = assert(listed["Worker"], "record missing")
    local stop
    for _, member in ipairs(worker.members) do
        if member.name == "stop" then
            stop = member
        end
    end
    assert(#worker.members == 2, "folding must not duplicate a declared method")
    assert(stop and stop.text == "Stops it.", "the implementation supplies what it lacked")
    assert(stop.raises[1].type == "string", "raises must fold in too")
    assert(stop.raises[1].text == "when it already stopped", "with their condition")
end

-- An explicitly typed or owned receiver has to be written as an ordinary first
-- parameter in source. It is still a method at the call site, and the documentation
-- signature should show that surface rather than make `worker.send(...)` look like the
-- intended spelling.
function M.explicitSelfReceiversUseMethodSyntaxInSignatures()
    local module = assert(
        doc.extract(
            table.concat(
                {
                    "--- Sends through a worker declared in another module.",
                    "function job.Worker.send(exclusive self: job.Worker, value: any): nil",
                    "end",
                    "",
                    "--- Destroys a value passed as an ordinary argument.",
                    "function job.destroy<T>(takes self: T): nil",
                    "end",
                },
                "\n"
            ),
            "src/job.nupp",
            "job"
        )
    )
    local send = assert(module.items[1], "method missing")
    assert(send.name == "job.Worker.send", send.name)
    assert(send.signature == "function job.Worker:send(exclusive self: job.Worker, value: any): nil", send.signature)
    local destroy = assert(module.items[2], "function missing")
    assert(destroy.signature == "function job.destroy<T>(takes self: T): nil", destroy.signature)
    local markdown = doc.markdown({module})
    assert(markdown:has("function(exclusive self: job.Worker, value: any)"), markdown)
    assert(not markdown:has("function job.Worker.send"), markdown)
end

function M.omitsImplementationBodiesFromStructureSignatures()
    local source = table.concat(
        {
            "interface Named",
            "   function label(self): string",
            "      local prefix = 'name:'",
            "      return prefix .. self.name",
            "   end",
            "end",
            "record User is Named",
            "   name: string",
            "   constructor(name: string)",
            "      self.name = name",
            "   end",
            "   function label(self): string",
            "      return self.name",
            "   end",
            "end",
        },
        "\n"
    )
    local module = assert(doc.extract(source, "src/user.nupp", "user", {includePrivate = true}))
    local named, user
    for _, item in ipairs(module.items) do
        if item.name == "Named" then
            named = item
        end
        if item.name == "User" then
            user = item
        end
    end
    assert(named and user, "record and interface must both be documented")
    assert(named.signature == "interface Named", named.signature)
    assert(user.signature == "record User is Named", user.signature)
    local spellings = {named.signature, user.signature}
    for _, item in ipairs({named, user}) do
        for _, member in ipairs(item.members) do
            spellings[#spellings + 1] = member.type
        end
    end
    for _, spelling in ipairs(spellings) do
        assert(not spelling:has("prefix"), spelling)
        assert(not spelling:has("return"), spelling)
        assert(not spelling:has("self.name ="), spelling)
    end
end

function M.documentsDeclarationsWrappedInAnnotations()
    local source = table.concat(
        {
            "--- Opens an owned handle.",
            "--- @param path Where to open it.",
            "--- @return The owned handle.",
            "function resources.open(path: string): affine(io.File, close)",
            "   return assert(io.open(path))",
            "end",
        },
        "\n"
    )
    local module = assert(doc.extract(source, "src/resources.nupp", "resources"))
    assert(#module.items == 1, "the annotated function was not documented")
    local open = module.items[1]
    assert(open.name == "resources.open", open.name)
    assert(open.doc.text == "Opens an owned handle.", open.doc.text)
    assert(open.params[1].text == "Where to open it.", open.params[1].text)
    assert(open.returns[1].text == "The owned handle.", open.returns[1].text)
end

function M.hidesPrivateCleanupNamesFromSignatures()
    local source = table.concat(
        {
            "--- The library's own terminal.",
            "const __destroyReader: function(takes value: Reader): nil",
            "",
            "--- A terminal callers may name.",
            "const closeReader: function(takes value: Reader): nil",
            "",
            "--- Opens a reader over a string.",
            "function io.newReader(text: string): affine(Reader, __destroyReader)",
            "   return read(text)",
            "end",
            "",
            "--- Adopts a reader callers close themselves.",
            "function io.adopt(text: string): affine(Reader, closeReader)",
            "   return read(text)",
            "end",
            "",
            "--- Keeps a literal type unchanged.",
            'function io.literal(value: "affine(Reader, __destroyReader)"): string',
            "   return value",
            "end",
            "",
            "--- Keeps a long literal type unchanged.",
            "function io.longLiteral(value: [[affine(Reader, __destroyReader)]]): string",
            "   return value",
            "end",
            "",
            "--- Byte sources.",
            "record bytes.SharedBytes",
            "   --- Opens a reader over these bytes.",
            "   newReader: function(self: SharedBytes): affine(Reader, __destroyReader)",
            "end",
        },
        "\n"
    )
    local module = assert(doc.extract(source, "src/io.nupp", "io"))
    local byName = {}
    for _, item in ipairs(module.items) do
        byName[item.name] = item
    end
    assert(byName["io.__destroyReader"] == nil, "the private terminal was documented")
    local opened = assert(byName["io.newReader"], "the opening function was not documented")
    assert(opened.signature:has("affine(Reader, _)"), opened.signature)
    assert(not opened.signature:has("__destroyReader"), opened.signature)
    assert(opened.returns[1].type == "affine(Reader, _)", opened.returns[1].type)
    local adopted = assert(byName["io.adopt"], "the adopting function was not documented")
    assert(adopted.signature:has("affine(Reader, closeReader)"), adopted.signature)
    local literal = assert(byName["io.literal"], "the literal function was not documented")
    assert(literal.signature:has("\"affine(Reader, __destroyReader)\""), literal.signature)
    local longLiteral = assert(byName["io.longLiteral"], "the long literal function was not documented")
    assert(longLiteral.signature:has("[[affine(Reader, __destroyReader)]]"), longLiteral.signature)
    local bytes = assert(byName["SharedBytes"], "the record was not documented")
    assert(bytes.signature == "record bytes.SharedBytes", bytes.signature)
    local newReader = assert(bytes.members[1], "the record's member was not documented")
    assert(newReader.type:has("affine(Reader, _)"), newReader.type)
    assert(not newReader.type:has("__destroyReader"), newReader.type)
end

function M.namespaceTagSynthesizesModulesFromAShapesFields()
    local source = table.concat(
        {
            "--- @namespace lib",
            "local lib: {",
            "   data: {",
            "      --- Encodes a value.",
            "      encode: function(value: any): string",
            "   },",
            "   --- Test-only helpers.",
            "   --- @internal",
            "   test: {",
            "      --- Should not appear in public documentation.",
            "      hidden: function(): nil",
            "   },",
            "   --- Hidden by its name rather than a tag.",
            "   internal: {",
            "      --- Caches a result.",
            "      cache: function(): boolean",
            "   },",
            "   math: lib.MathLibrary",
            "}",
            "",
            "--- Scalar helpers.",
            "--- @internal",
            "record lib.MathLibrary",
            "   --- Vector helpers.",
            "   --- @namespace",
            "   vec2: lib.Vec2Library",
            "   --- Adds two numbers.",
            "   add: function(a: number, b: number): number",
            "end",
            "",
            "--- Vector helpers.",
            "--- @internal",
            "record lib.Vec2Library",
            "   --- Computes a length.",
            "   length: function(x: number, y: number): number",
            "end",
        },
        "\n"
    )
    local module, errors, extra = doc.extract(source, "src/lib.d.nupp", "lib")
    assert(module, errors and errors[1] and errors[1].msg)
    assert(#module.items == 0, "internal backing records leaked into public docs")
    assert(extra and #extra == 3, extra and #extra)
    local byName = {}
    for _, mod in ipairs(extra) do
        byName[mod.name] = mod
    end
    assert(byName["lib.data"], "an inline field becomes its own module")
    assert(byName["lib.data"].items[1].name == "encode")
    assert(byName["lib.data"].items[1].kind == "function")
    assert(byName["lib.data"].items[1].doc.text == "Encodes a value.")
    assert(not byName["lib.test"], "an internal namespace field leaked into public docs")
    assert(not byName["lib.internal"], "a namespace named internal leaked into public docs")
    assert(byName["lib.math"], "a field spelled by name follows it to the same file's record")
    assert(byName["lib.math"].items[1].name == "add")
    assert(byName["lib.math"].items[1].params[1].name == "a")
    assert(byName["lib.math.vec2"], "a tagged field becomes a nested module")
    assert(byName["lib.math.vec2"].text == "Vector helpers.")
    assert(byName["lib.math.vec2"].items[1].name == "length")

    local private, privateErrors, privateExtra = doc.extract(source, "src/lib.d.nupp", "lib", {includePrivate = true,})
    assert(private, privateErrors and privateErrors[1] and privateErrors[1].msg)
    assert(#private.items == 2, "private docs must retain internal declarations")
    local privateByName = {}
    for _, mod in ipairs(privateExtra or {}) do
        privateByName[mod.name] = mod
    end
    assert(privateByName["lib.test"], "private docs must retain internal namespace fields")
    assert(privateByName["lib.internal"], "private docs must retain a namespace named internal")
end

function M.namespaceTagsIgnoreWindowsLineEndings()
    local source = table.concat(
        {
            "--- Compiler facilities.",
            "--- @namespace nupp",
            "local nupp: {",
            "   --- Codec helpers.",
            "   codec: {",
            "      --- Encodes a value.",
            "      encode: function(value: any): string",
            "   }",
            "}",
        },
        "\r\n"
    ) .. "\r\n"
    local _, errors, extra = doc.extract(source, "prelude.d.nupp", "prelude")
    assert(not errors or #errors == 0, errors and errors[1] and errors[1].msg)
    assert(
        extra and extra[1] and extra[1].name == "nupp.codec",
        extra and extra[1] and extra[1].name or "namespace missing"
    )
end

function M.standardTypesApiMarksItsCompilerOnlyValues()
    local source = readFile(HERE .. "/../src/nupp/compiler/decls/prelude.d.nupp")
    local module, errors, extra = doc.extract(
        source,
        "src/nupp/compiler/decls/prelude.d.nupp",
        "nupp.compiler.decls.prelude"
    )
    assert(module, errors and errors[1] and errors[1].msg)

    local types
    for _, candidate in ipairs(extra or {}) do
        if candidate.name == "types" then
            types = candidate
        end
    end
    assert(types, "the prelude did not document the types namespace")

    local foundType, foundFunction = false, false
    for _, item in ipairs(types.items) do
        if item.name == "string" then
            foundType = item.comptimeKind == "type"
        elseif item.name == "optional" then
            foundFunction = item.comptimeKind == "function"
        end
    end
    assert(foundType, "types.string lost its @comptime type kind")
    assert(foundFunction, "types.optional lost its @comptime function kind")
end

function M.constModuleMembersProjectTheirOriginalAliasContracts()
    local dir = tempProject({
        [
            "src/facade.nupp"
        ] = [[
module facade
local implementation = require("private.implementation")
local api = {}
const api.make = implementation.make
const api._secret = implementation.make
local hidden = {}
const hidden.leak = implementation.make
api.mutable = implementation.make
export = api
]],
        [
            "src/private/implementation.nupp"
        ] = [[
@!internal
module private.implementation
--- Keeps its generic value and returns a count.
export function make<T>(value: T): (T, integer)
    return value, 7
end
]],
    })
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "json", output = "api.json"}) == 0)
    local model = require("testjson").decode(readFile(dir .. "/api.json"))
    local items = {}
    for _, module in ipairs(model.modules) do
        assert(module.name == "facade", "the private implementation became public")
        for _, item in ipairs(module.items) do
            items[item.path] = item
        end
    end
    local maker = assert(items["facade.make"], "the const member is absent")
    assert(maker.kind == "function", maker.kind)
    assert(maker.signature:has("make<T>"), maker.signature)
    assert(maker.params[1].name == "value" and #maker.returns == 2, "generic input and result pack were lost")
    assert(maker.doc.text:has("Keeps its generic value"), "the original declaration prose was lost")
    assert(not items["facade.api.make"] and not items["facade._secret"], "private or local table names leaked")
    assert(not items["facade.hidden.leak"] and not items["facade.mutable"], "an unrelated assignment was projected")
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "site", output = "site"}) == 0)
    local facade = readFile(dir .. "/site/modules/facade/index.html")
    local make = assert(MAKEPATTERN:find(facade)?.:get(1))
    assert(make:has("Read-only binding"), "the public const alias lost its restriction")
    os.execute("rm -rf '" .. dir .. "'")
end

function M.standardTypesPageCombinesBuildersAndRuntimeExports()
    local dir = tempProject({
        ["src/prelude.d.nupp"] = readFile(HERE .. "/../src/nupp/compiler/decls/prelude.d.nupp"),
        ["src/types/init.nupp"] = readFile(HERE .. "/../src/types/init.nupp"),
        ["src/nupp/util/internal/store.nupp"] = readFile(HERE .. "/../src/nupp/util/internal/store.nupp"),
        ["src/types/derive.nupp"] = readFile(HERE .. "/../src/types/derive.nupp"),
        ["src/types/reflect.nupp"] = readFile(HERE .. "/../src/types/reflect.nupp"),
    })
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "markdown", output = "api.md"}) == 0)
    local api = readFile(dir .. "/api.md")
    for _, name in ipairs({
        "types.string",
        "types.optional",
        "types.Store.create",
        "types.derive.implement",
        "types.reflect.runtime"
    }) do
        assert(api:has('<a id="' .. name .. '"></a>'), name .. " is absent from the generated reference")
    end
    assert(not api:has("id=\"types.__"), "private compiler members leaked into the reference")
    os.execute("rm -rf '" .. dir .. "'")
end

-- Every item of a public module, with each of its arguments and results, says what
-- it is.
local function assertItemsDocumented(module, name)
    for _, item in ipairs(module.items) do
        local prefix = name .. "." .. item.name
        assert(item.doc.text ~= "", prefix .. " has no documentation")
        for _, param in ipairs(item.params) do
            assert(param.text ~= "", prefix .. " parameter " .. param.name .. " has no documentation")
        end
        for index, result in ipairs(item.returns) do
            assert(result.text ~= "", prefix .. " return " .. index .. " has no documentation")
        end
    end
end

-- The public JSON module documents its own complete surface; the host declaration is
-- only an implementation boundary.
function M.standardJsonApiHasCompleteDocumentation()
    local path = "src/serde/json/init.nupp"
    local source = readFile(HERE .. "/../" .. path)
    local module, errors = doc.extract(source, path, "serde.json")
    assert(module, errors and errors[1] and errors[1].msg)

    local expected = {
        EncodedValue = true,
        EncodedString = true,
        JSONEncodable = true,
        Writer = true,
        decodevalue = true,
        pull = true,
        arrayof = true,
        asarray = true,
        asobject = true,
        isarray = true,
        encodevalue = true,
        encoded = true,
        encodedstring = true,
        numbertoken = true,
        verified = true,
        verifiedstring = true,
        NULL = true,
        EMPTY_ARRAY = true,
        EMPTY_OBJECT = true,
    }
    local callable = {
        decodevalue = true,
        pull = true,
        arrayof = true,
        asarray = true,
        asobject = true,
        isarray = true,
        encodevalue = true,
        encoded = true,
        encodedstring = true,
        numbertoken = true,
        verified = true,
        verifiedstring = true,
    }
    local writer
    for _, item in ipairs(module.items) do
        local prefix = "serde.json." .. item.name
        local valueMember = expected[item.name]
        expected[item.name] = nil
        if valueMember then
            assert(item.doc.text ~= "", prefix .. " has no documentation")
        end
        if valueMember and callable[item.name] then
            assert(item.doc.text:has("```nupp"), prefix .. " has no source example")
        end
        for _, param in ipairs(item.params or {}) do
            assert(param.text ~= "", prefix .. " parameter " .. param.name .. " has no documentation")
        end
        if item.name == "Writer" then
            writer = item
        end
    end
    assert(next(expected) == nil, "the JSON module is missing a documented API item")
    assert(writer, "the JSON module did not document serde.json.Writer")
    local valuesPath = "src/serde/json/internal/contracts.nupp"
    local values = assert(
        doc.extract(readFile(HERE .. "/../" .. valuesPath), valuesPath, "serde.json.internal.contracts")
    )
    for _, item in ipairs(values.items) do
        if item.name == "Writer" then
            writer = item
        end
    end
    assert(writer.members and #writer.members > 0, "the Writer contract has no documented members")
    for _, member in ipairs(writer.members or {}) do
        local prefix = "serde.json.Writer." .. member.name
        assert(member.text ~= "", prefix .. " has no documentation")
        assert(member.text:has("```nupp"), prefix .. " has no source example")
        for _, param in ipairs(member.params or {}) do
            assert(param.text ~= "", prefix .. " parameter " .. param.name .. " has no documentation")
        end
    end
end

function M.standardTaskApiHasModuleExamples()
    local path = "src/nupp/tasks.nupp"
    local source = readFile(HERE .. "/../" .. path)
    local module, errors = doc.extract(source, path, "nupp.tasks")
    assert(module, errors and errors[1] and errors[1].msg)

    local examples = module.text:count("```nupp")
    assert(examples >= 2, "nupp.tasks needs structured-work and deadline examples")
end

-- Public I/O, UTF-8 and digest overviews and their implementation declarations
-- document the same API even when the implementation module is private.
function M.standardIOApiHasCompleteDocumentation()
    local modules = {
        ["src/utf8.nupp"] = {types = {}, functions = {}},
        ["src/nupp/digest/digest.nupp"] = {types = {}, functions = {}},
        [
            "src/nupp/io.nupp"
        ] = {types = {Reader = true, Writer = true, ScalarReader = true, ScalarWriter = true,}, functions = {},},
        [
            "src/io/internal/pathtypes.nupp"
        ] = {types = {Path = true,}, functions = {}, overview = "src/nupp/runtime/standardio.nupp",},
        [
            "src/io/internal/uritypes.nupp"
        ] = {types = {URI = true,}, functions = {}, overview = "src/nupp/runtime/standardio.nupp",},
        [
            "src/nupp/runtime/standardos.nupp"
        ] = {
            types = {TemporaryPath = true, FileKind = true, FsCaps = true, Path = true,},
            functions = {stat = true, exists = true, list = true, glob = true, writeatomic = true,},
        },
    }
    for relative, expected in pairs(modules) do
        local source = assert(readFile(HERE .. "/../" .. relative), "no module at " .. relative)
        local name = ((NAMEPATTERN:find(relative)?.:get(1)):replace("/", ".")):cutsuffix(".init")
        local module, errors = doc.extract(source, relative, name)
        assert(module, errors and errors[1] and errors[1].msg)
        local overview = module
        if expected.overview then
            overview = assert(
                doc.extract(readFile(HERE .. "/../" .. expected.overview), expected.overview, "nupp.runtime.standardio")
            )
        end
        assert(overview.text ~= "", name .. " has no public overview documentation")
        assertItemsDocumented(module, name)
        local foundTypes, foundFunctions = {}, {}
        for _, item in ipairs(module.items) do
            if expected.types[item.name] then
                foundTypes[item.name] = true
            end
            if expected.functions[item.name] then
                foundFunctions[item.name] = true
            end
        end
        for member in pairs(expected.types) do
            assert(foundTypes[member], name .. " did not document " .. member)
        end
        for member in pairs(expected.functions) do
            assert(foundFunctions[member], name .. " did not document " .. member)
        end
    end

    local bytesModule = assert(doc.extract(readFile(HERE .. "/../src/bytes/init.nupp"), "src/bytes/init.nupp", "bytes"))
    for _, name in ipairs({"Buffer", "BufferWriteLease", "SharedBytes"}) do
        local documented = false
        for _, item in ipairs(bytesModule.items) do
            documented = documented or item.name == name and item.doc.text ~= ""
        end
        assert(documented, "bytes did not document " .. name)
    end

    -- The declarations own their factory documentation.
    for _, entry in ipairs({
        {"src/io/internal/pathtypes.nupp", "io.internal.pathtypes", "Path", 'io.Path.of("src", "main.nupp")'},
        {"src/io/internal/uritypes.nupp", "io.internal.uritypes", "URI", 'io.URI.of("https://example.com/a?b=1")'},
    }) do
        local source = assert(readFile(HERE .. "/../" .. entry[1]))
        local module = assert(doc.extract(source, entry[1], entry[2]))
        local factory
        for _, item in ipairs(module.items) do
            if item.name == entry[3] then
                for _, method in ipairs(item.members or {}) do
                    if method.name == "of" then
                        factory = method
                    end
                end
            end
        end
        assert(factory, entry[3] .. " did not document of")
        assert(factory.text:has(entry[4]), entry[3] .. ".of has no example")
    end
end

function M.standardReflectApiKeepsItsGraphAndMaterializerTogether()
    local source = readFile(HERE .. "/../src/nupp/compiler/decls/prelude.d.nupp")
    local module, errors = doc.extract(source, "src/nupp/compiler/decls/prelude.d.nupp", "nupp.compiler.decls.prelude")
    assert(module, errors and errors[1] and errors[1].msg)

    local reflect
    for _, item in ipairs(module.items) do
        if item.name == "reflect" then
            reflect = item
        end
    end
    assert(reflect, "the prelude did not document types.reflect")

    local expected = {
        AnnotationArgument = true,
        Annotation = true,
        Field = true,
        Entry = true,
        Node = true,
        SoAField = true,
        SoAInfo = true,
        Info = true,
        FieldCodecBlueprint = true,
        FieldCodec = true,
        fieldcodec = true,
    }
    local examples = {
        AnnotationArgument = true,
        Field = true,
        Node = true,
        SoAInfo = true,
        Info = true,
        FieldCodec = true,
        fieldcodec = true,
    }
    local moduleExamples = reflect.doc.text:count("```nupp")
    assert(moduleExamples >= 2, "types.reflect needs root and graph examples")
    for _, member in ipairs(reflect.members) do
        if expected[member.name] then
            assert(member.text ~= "", "types.reflect." .. member.name .. " has no documentation")
            expected[member.name] = nil
        end
        if examples[member.name] then
            assert(member.text:has("```nupp"), "types.reflect." .. member.name .. " has no source example")
            examples[member.name] = nil
        end
        if member.name == "fieldcodec" then
            assert(member.comptimeKind == "function", "types.reflect.fieldcodec must document its comptime-only phase")
        end
    end
    for name in pairs(expected) do
        error("the prelude did not document types.reflect." .. name)
    end
    for name in pairs(examples) do
        error("the prelude did not keep the types.reflect." .. name .. " example")
    end
end

-- A host boundary is an implementation detail of the module that stands on it, so it
-- must never reach the documented surface. These used to be invisible by sitting
-- under nupp.compiler.decls, where the internal root hid them. They sit beside their
-- modules now, inside the namespace a reader browses, so each has to say so itself.
function M.hostBoundariesDeclareThemselvesInternal()
    local boundaries = {
        "src/nupp/workers/native.d.nupp",
        "src/bytes/_representation.nupp",
        "src/io/internal/files/messages.nupp",
    }
    for _, relative in ipairs(boundaries) do
        local source = readFile(HERE .. "/../" .. relative)
        assert(source, "no boundary at " .. relative)
        assert(source:has("@!internal"), relative .. " would be documented as part of the namespace it sits in")
    end
end

function M.standardLibraryBackingRecordsStayInternal()
    local source = readFile(HERE .. "/../src/nupp/compiler/decls/prelude.d.nupp")
    local module, errors, extra = doc.extract(
        source,
        "src/nupp/compiler/decls/prelude.d.nupp",
        "nupp.compiler.decls.prelude"
    )
    assert(module, errors and errors[1] and errors[1].msg)

    local expected = {["math.vec2"] = "add", ["math.quat"] = "mul",}
    for _, child in ipairs(extra or {}) do
        local member = expected[child.name]
        if member then
            local found = false
            for _, item in ipairs(child.items) do
                if item.name == member then
                    found = true
                end
            end
            assert(found, child.name .. " did not inherit " .. member)
            expected[child.name] = nil
        end
    end
    for name in pairs(expected) do
        error("the prelude did not synthesize " .. name)
    end

    for _, item in ipairs(module.items) do
        assert(not item.name:endswith("Library"), "nupp." .. item.name .. " leaked its backing record")
    end

    local closeable
    for _, item in ipairs(module.items) do
        if item.name == "Closeable" then
            closeable = item
        end
    end
    assert(closeable, "the prelude did not document Closeable")
    assert(closeable.module == "own", "Closeable is not owned by the own module")
    assert(
        closeable.signature:has("interface own.Closeable is own.Affine<self.close>"),
        "Closeable lost its qualified declaration"
    )

    local private = assert(
        doc.extract(source, "src/nupp/compiler/decls/prelude.d.nupp", "nupp.compiler.decls.prelude", {
            includePrivate = true
        })
    )
    local topLevelLibraries, nestedLibraries = 0, 0
    for _, item in ipairs(private.items) do
        if item.name:endswith("Library") then
            topLevelLibraries = topLevelLibraries + 1
        end
        for _, member in ipairs(item.members) do
            if member.name == "Library" then
                nestedLibraries = nestedLibraries + 1
            end
            for _, sub in ipairs(member.members or {}) do
                if sub.name == "Library" then
                    nestedLibraries = nestedLibraries + 1
                end
            end
        end
    end
    -- Math, Vec2, Quat and the four fixed-width namespaces retain private top-level
    -- backing records. Nothing nests one any more: Files.Library was the last, and it
    -- left with io.
    assert(topLevelLibraries == 7, "private docs lost top-level backing records")
    assert(nestedLibraries == 0, "private docs grew a nested backing record")
end

function M.namedNamespaceProjectsAPrivateDeclarationContract()
    local source = [[
--- Shared operations.
--- @internal
--- @namespace sample
record PrivateLibrary
    --- Produces the next value.
    --- @param value the input
    --- @return the next value
    next: function(value: integer): integer
end
]]
    local module, errors, namespaces = doc.extract(source, "sample.d.nupp", "private")
    assert(module, errors and errors[1] and errors[1].msg)
    assert(#module.items == 0, "the backing record stays private")
    assert(#namespaces == 1 and namespaces[1].name == "sample")
    local item = namespaces[1].items[1]
    assert(item.name == "next" and item.path == "sample.next")
    assert(item.signature == "local next: function(value: integer): integer", item.signature)
    assert(item.params[1].text == "the input")
    assert(item.returns[1].text == "the next value")
    local private = assert(doc.extract(source, "sample.d.nupp", "private", {includePrivate = true}))
    assert(private.items[1].name == "PrivateLibrary")
end

function M.namedNamespaceProjectsAHostTableWithoutPublishingItsImplementation()
    local source = [[
@!internal
--- @namespace console
module package.internal.console
local implementation = {}
--- A message.
record implementation.Message text: string end
--- Writes a message.
function implementation.write(message: implementation.Message): nil end
--- The private host value.
--- @internal
implementation.value = {}
export = implementation
]]
    for _, includePrivate in ipairs({false, true}) do
        local original, errors, extra = doc.extract(source, "console.nupp", "package.internal.console", {
            includePrivate = includePrivate
        })
        assert(original and #errors == 0 and original.documentationInternal)
        assert(#extra == 1 and extra[1].name == "console" and not extra[1].documentationInternal)
        local listed = {}
        for _, item in ipairs(extra[1].items) do
            listed[item.name] = item
        end
        assert(
            listed.Message and listed.write and not listed.value,
            "only the existing public declarations project onto the host table"
        )
        assert(listed.write.path == "console.write")
        assert(listed.write.signature:has("console.write"), listed.write.signature)
        assert(listed.write.params[1].type == "console.Message", listed.write.params[1].type)
        assert(not listed.Message.signature:has("implementation."), listed.Message.signature)
    end
end

function M.eventsDocumentOperationsOnlyOnTheBus()
    local source = readFile(HERE .. "/../src/events.nupp")
    local module = assert(doc.extract(source, "src/events.nupp", "events"))
    local public = {}
    for _, item in ipairs(module.items) do
        public[item.name] = item
    end
    for _, name in ipairs({"event", "Emittable", "Observer", "Allocator", "id", "name", "MessageBus"}) do
        assert(public[name], "public event declaration missing: " .. name)
    end
    for _, name in ipairs({"Source", "Observers", "State", "clear", "reset", "emit", "setallocator"}) do
        assert(not public[name], "event implementation exposed at module level: " .. name)
    end
    local methods = {}
    for _, member in ipairs(public.MessageBus.members) do
        methods[member.name] = member
    end
    assert(not methods.state and not methods.observers, "bus state must stay private")
    for _, name in ipairs({
        "observe",
        "once",
        "stop",
        "contains",
        "emit",
        "deliver",
        "clear",
        "reset",
        "setallocator",
        "count"
    }) do
        local method = assert(methods[name], "bus method missing: " .. name)
        assert(method.text ~= "", "bus method documentation missing: " .. name)
    end
end

function M.hostExtensionPagesKeepTheirContractsAndClockLinks()
    local fixture = {['guide.md'] = '# Extensions\n\nThe clock is [](os.monotonic).\n'}
    for _, name in ipairs({
        "nupp/runtime/standardio.nupp",
        "nupp/runtime/standardos.nupp",
        "nupp/runtime/systeminfo.nupp",
        "io/internal/files/messages.nupp",
        "io/cli.nupp",
        "nupp/cli/internal/terminal.nupp",
        "nupp/cli/internal/tablebuilder.nupp",
    }) do
        fixture["src/" .. name] = readFile(HERE .. "/../src/" .. name)
    end
    local dir = tempProject(fixture)
    local config = {include = {"src"}}
    local settings = {sources = {"src"}, pages = {{path = "guide", source = "guide.md", title = "Extensions"}}}
    assert(doc.build(dir, config, settings, {format = "json", output = "api.json"}) == 0)
    local model = require("testjson").decode(readFile(dir .. "/api.json"))
    local modules = {}
    for _, module in ipairs(model.modules) do
        assert(not module.name:has("nupp.runtime.standard"), "the implementation remains private")
        modules[module.name] = module
    end
    local publicIO, publicOS = assert(modules.io, "io has no public page"), assert(modules.os, "os has no public page")
    local ioItems, osItems, terminalItems = {}, {}, {}
    for _, item in ipairs(publicIO.items) do
        ioItems[item.name] = item
    end
    for _, item in ipairs(publicOS.items) do
        osItems[item.name] = item
    end
    for _, item in ipairs(assert(modules["io.cli"], "terminal has no public page").items) do
        terminalItems[item.name] = item
    end
    for _, name in ipairs({"ColorMode", "Style", "Table"}) do
        assert(terminalItems[name], "the terminal type is missing: " .. name)
    end
    for _, name in ipairs({
        "style",
        "table",
        "severity",
        "setcolormode",
        "withcolormode",
        "colorenabled",
        "isterminal",
        "columns"
    }) do
        assert(terminalItems[name], "the terminal member is missing: " .. name)
        assert(
            terminalItems[name].signature:has("function io.cli.")
            and not terminalItems[name].signature:has("terminalTypes.")
            and not terminalItems[name].signature:has("tables."),
            terminalItems[name].signature
        )
    end
    assert(
        #terminalItems.Style.members > 0 and #terminalItems.Table.members > 0,
        "public type aliases retain their source contract members"
    )
    for _, name in ipairs({
        "writetable",
        "cell",
        "paintedcell",
        "annotatedcell",
        "Cell",
        "Column",
        "TableOptions",
        "Alignment"
    }) do
        assert(not terminalItems[name], "retired table API remains documented: " .. name)
    end
    local methods = {}
    for _, item in ipairs(terminalItems.Table.members) do
        methods[item.name] = true
    end
    for _, name in ipairs({
        "column",
        "row",
        "cell",
        "style",
        "headings",
        "gap",
        "indent",
        "width",
        "clear",
        "tostring",
        "write"
    }) do
        assert(methods[name], "builder method missing from docs: " .. name)
    end
    assert(not ioItems.value and not osItems.value, "private host-table values do not become public API")
    for _, name in ipairs({"Info", "info", "monotonic", "walltime", "uuid"}) do
        assert(osItems[name], "the system member is missing: " .. name)
    end
    assert(not osItems.uuid4 and not osItems.uuid7, "retired UUID names stay out of the API")
    assert(not osItems.lstat and not osItems.fscaps, "consolidated filesystem queries stay out of the API")
    local fields = {}
    for _, field in ipairs(osItems.Info.members) do
        fields[field.name] = true
    end
    for _, name in ipairs({"platform", "arch", "endianness", "pointerbits", "parallelism", "fs"}) do
        assert(fields[name], "os.Info lost its field: " .. name)
    end
    assert(doc.build(dir, config, settings, {format = "site", output = "site"}) == 0)
    local guide = readFile(dir .. "/site/guide/index.html")
    assert(guide:has("modules/os/index.html#os.monotonic"), "the clock links to its public declaration")
    local osPage = readFile(dir .. "/site/modules/os/index.html")
    assert(osPage:has("id=\"os.monotonic\""), "the public clock anchor is missing")
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.mathDocumentsRandomWithoutItsBackingTable()
    local sources = {
        "src/nupp/compiler/decls/prelude.d.nupp",
        "src/math/internal/random.nupp",
        "src/nupp/runtime/standardmath.nupp"
    }
    local output = os.tmpname()
    local options = {format = "json", output = output}
    assert(doc.build(HERE .. "/..", {include = {"src"}}, {sources = sources}, options) == 0)
    local model = require("testjson").decode(readFile(output))
    os.remove(output)

    local random
    for _, module in ipairs(model.modules) do
        assert(module.name ~= "math.internal.random")
        for _, item in ipairs(module.items) do
            assert(item.path ~= "math.value", "the host table is private")
            if item.path == "math.Random" then
                random = item
            end
        end
    end
    assert(random, "the math namespace lost its random generator")
    local methods = {}
    for _, member in ipairs(random.members) do
        assert(member.path == "math.Random." .. member.name)
        methods[member.name] = true
    end
    for _, name in ipairs({"constructor", "integer", "next", "range", "reseed", "setstate", "shuffle", "state"}) do
        assert(methods[name], "missing math.Random member: " .. name)
        methods[name] = nil
    end
    assert(not next(methods), "the generator state is private")
end

function M.standardMathApiHasCompleteDocumentation()
    local source = readFile(HERE .. "/../src/nupp/compiler/decls/prelude.d.nupp")
    local module, errors, extra = doc.extract(
        source,
        "src/nupp/compiler/decls/prelude.d.nupp",
        "nupp.compiler.decls.prelude"
    )
    assert(module, errors and errors[1] and errors[1].msg)

    local mathModule, vec2Module, quatModule
    for _, candidate in ipairs(extra or {}) do
        if candidate.name == "math" then
            mathModule = candidate
        end
        if candidate.name == "math.vec2" then
            vec2Module = candidate
        end
        if candidate.name == "math.quat" then
            quatModule = candidate
        end
    end
    assert(mathModule, "the prelude did not synthesize math")
    assert(vec2Module, "the prelude did not synthesize math.vec2")
    assert(#vec2Module.items > 0, "math.vec2 has no operations")
    assert(quatModule, "the prelude did not synthesize math.quat")
    assert(#quatModule.items > 0, "math.quat has no operations")

    for _, documented in ipairs({mathModule, vec2Module, quatModule}) do
        assertItemsDocumented(documented, documented.name)
    end
    for _, item in ipairs(mathModule.items) do
        assert(item.name ~= "vec2", "vec2 must be a nested module, not a value")
        assert(item.name ~= "quat", "quat must be a nested module, not a value")
    end
    for _, item in ipairs(module.items) do
        assert(
            item.name ~= "MathLibrary" and item.name ~= "Vec2Library" and item.name ~= "QuatLibrary",
            "math implementation library types must stay out of public docs"
        )
    end
end

-- Public modules claim to document exactly their public surface and may not leak
-- private storage into it.
local function assertDocumentedSurface(relativePath, moduleName, expected, recordCheck)
    local source = readFile(HERE .. "/../" .. relativePath)
    local module, errors = doc.extract(source, relativePath, moduleName)
    assert(module, errors and errors[1] and errors[1].msg)
    assert(#errors == 0)
    assert(module.text ~= "", moduleName .. " has no module documentation")

    local wanted = 0
    for _ in pairs(expected) do
        wanted = wanted + 1
    end
    assert(#module.items == wanted, moduleName .. " must document exactly its public surface")
    for _, item in ipairs(module.items) do
        local prefix = item.path
        local want = expected[item.name]
        assert(want, prefix .. " is not part of the public API")
        expected[item.name] = nil
        local kind = want == "record" and "record" or "function"
        assert(item.kind == kind, prefix .. " is not documented as a " .. kind)
        assert(item.doc.text ~= "", prefix .. " has no documentation")
        for _, param in ipairs(item.params) do
            assert(param.text ~= "", prefix .. " parameter " .. param.name .. " has no documentation")
        end
        for index, result in ipairs(item.returns) do
            assert(result.text ~= "", prefix .. " return " .. index .. " has no documentation")
        end
        if want == "raises" then
            assert(#item.raises > 0, prefix .. " has no documented failure condition")
        end
        if want == "record" and recordCheck then
            recordCheck(item)
        end
    end
    assert(next(expected) == nil, moduleName .. " is missing part of its public API")
end

function M.documentsACdefOnlyWhereItReachesAReader()
    local plumbing = table.concat(
        {
            "local m = {}",
            "",
            "--- Allocates.",
            "cdef function malloc(size: uint64): voidptr",
            "",
            "cdef struct Header",
            "   size: uint64",
            "end",
            "",
            "--- Reserves a block.",
            "function m.reserve(size: uint64): voidptr",
            "   return malloc(size)",
            "end",
            "",
            "return m",
        },
        "\n"
    )
    local module = assert(doc.extract(plumbing, "src/m.nupp", "m"))
    local listed = {}
    for _, item in ipairs(module.items) do
        listed[item.name] = item
    end
    assert(listed.reserve and listed.reserve.path == "m.reserve", "the module's own function must stay listed")
    assert(
        not listed["malloc"] and not listed["Header"],
        "a cdef this module only calls is not part of what it publishes"
    )
    local complete = assert(doc.extract(plumbing, "src/m.nupp", "m", {includePrivate = true}))
    local everything = {}
    for _, item in ipairs(complete.items) do
        everything[item.name] = true
    end
    assert(everything["malloc"] and everything["Header"], "--all must still show them")

    -- A generated binding module hands its declarations straight back, which is the
    -- one way a name bound by `cdef` reaches whoever requires the module.
    local bindings = table.concat(
        {
            "--- Absolute value.",
            "cdef function labs(n: int32): int32",
            "",
            "cdef struct Point",
            "   x: float",
            "end",
            "",
            "return { labs = labs, Point = Point }",
        },
        "\n"
    )
    local published = assert(doc.extract(bindings, "src/libm.nupp", "libm"))
    local exported = {}
    for _, item in ipairs(published.items) do
        exported[item.name] = item.kind
    end
    assert(exported["labs"] == "function", "a returned cdef function must document")
    assert(exported["Point"] == "struct", "a returned cdef struct must document")

    -- A declaration file states what exists elsewhere, so every cdef in one is the
    -- surface it was written to describe.
    local declared = assert(doc.extract(plumbing, "src/m.d.nupp", "m"))
    local stated = {}
    for _, item in ipairs(declared.items) do
        stated[item.name] = true
    end
    assert(stated["malloc"] and stated["Header"], "a declaration file publishes its cdefs")
end

function M.hidesPrivateMembersFromTheRenderedDeclaration()
    local source = table.concat(
        {
            "record Public",
            "   visible: number",
            "   --- The cached total.",
            "   _secret: number",
            "   function _calculate(): number",
            "      return 1",
            "   end",
            "   --- @internal",
            "   spare: number",
            "   record _Backing",
            "      slot: number",
            "   end",
            "   type _Key = string",
            "end",
        },
        "\n"
    )

    local function renderedNames(options)
        local module = assert(doc.extract(source, "src/public.nupp", "public", options))
        local names = {}
        for _, item in ipairs(module.items) do
            if item.name == "Public" then
                for _, member in ipairs(item.members) do
                    names[member.name] = true
                end
            end
        end

        return names
    end

    local public = renderedNames(nil)
    assert(public.visible, "an ordinary member was dropped")
    for _, hidden in ipairs({"_secret", "_calculate", "_Backing", "_Key", "spare"}) do
        assert(not public[hidden], hidden .. " leaked into the rendered declaration")
    end
    local complete = renderedNames({includePrivate = true})
    for _, shown in ipairs({"_secret", "_calculate", "_Backing", "_Key", "spare"}) do
        assert(complete[shown], "private docs lost " .. shown)
    end
end

function M.documentsMetamethodsDespiteTheirUnderscoredNames()
    local source = table.concat(
        {
            "--- A point.",
            "record Point",
            "   x: number",
            "   _scratch: number",
            "   --- Compares two points.",
            "   metamethod __eq: function(self, other: Point): boolean",
            "   --- @internal",
            "   metamethod __len: function(self): number",
            "end",
        },
        "\n"
    )
    local module = assert(doc.extract(source, "src/point.nupp", "point"))
    local record
    for _, item in ipairs(module.items) do
        if item.name == "Point" then
            record = item
        end
    end
    local byName = {}
    for _, member in ipairs(record.members) do
        byName[member.name] = member
    end
    assert(byName.x, "an ordinary field was dropped")
    assert(not byName._scratch, "a private field leaked")
    assert(byName.__eq, "a metamethod was hidden by the underscore rule")
    assert(byName.__eq.isMetamethod, "__eq was not marked as a metamethod")
    assert(byName.__eq.text == "Compares two points.", byName.__eq.text)
    assert(not byName.__len, "an @internal metamethod leaked")
    assert(record.signature == "record Point", record.signature)
end

-- A module is private by its path: a file or directory named `internal` or led by
-- `_`, or anything beneath an `@!internal` init. Each is documented only on request.
function M.hidesPrivateModulesUnlessExplicitlyIncluded()
    local dir = tempProject({
        ["src/visible.nupp"] = "function visible(): number return 1 end\n",
        ["src/internal.nupp"] = "function secret(): number return 2 end\n",
        ["src/lib/internal/cache.nupp"] = "function cache(): number return 3 end\n",
        ["src/_hidden.nupp"] = "function hidden(): number return 2 end\n",
        ["src/nupp/compiler/init.nupp"] = "@!internal\nreturn {}\n",
        ["src/nupp/compiler/syntax/parser.nupp"] = "function parse(): number return 1 end\n",
    })
    local private = {"internal", "lib.internal.cache", "_hidden", "nupp.compiler", "nupp.compiler.syntax.parser"}
    local config = {include = {"src"}}
    assert(doc.build(dir, config, {sources = {"src"}}, {format = "markdown", output = "public.md"}) == 0)
    local public = readFile(dir .. "/public.md")
    assert(public:has("# `visible`"), public)
    for _, name in ipairs(private) do
        assert(not public:has("# `" .. name .. "`"), name .. "\n" .. public)
    end

    assert(
        doc.build(dir, config, {sources = {"src"}, includePrivate = true}, {
            format = "markdown",
            output = "complete.md"
        }) == 0
    )
    local complete = readFile(dir .. "/complete.md")
    for _, name in ipairs(private) do
        assert(complete:has("# `" .. name .. "`"), name .. "\n" .. complete)
    end
    os.execute("rm -rf '" .. dir .. "'")
end

function M.markdownMatchesTheNuppdocShape()
    local module = assert(doc.extract(SOURCE, "src/math.nupp", "math"))
    local markdown = doc.markdown({module}, "Example API")
    assert(markdown:has("# `math`"))
    assert(markdown:has("```nupp\nfunction("))
    -- the declaration is the first thing under the member heading
    assert(markdown:has("```nupp\nfunction(left: number, right: number): number\n```\n\nArithmetic helpers."), markdown)
    assert(markdown:has("#### Arguments"))
    assert(markdown:has("#### Type parameters"))
    assert(markdown:has("<a id=\"math.Point\"></a>"))
end

function M.highlightsLjppWithTheNativeLexer()
    local html = doc.highlight(
        table.concat(
            {
                "--- Construct a point.",
                "local record Box",
                "   @readonly point: Point",
                "   @writeonly replacement: Point",
                "   point: Point",
                "end",
                "do",
                "   local box = openBox()",
                "   inspect(box)",
                "end",
                "local function make(point: Point): Point",
                "   return point ?? Point(x = 1)",
                "end",
            },
            "\n"
        )
    )
    assert(html:has("nuppdoc-token-comment"))
    assert(html:has("nuppdoc-token-keyword"))
    assert(html:has("nuppdoc-token-function"))
    assert(html:has("nuppdoc-token-type"))
    assert(html:has("nuppdoc-token-number"))
    assert(html:has("nuppdoc-token-operator"))
    assert(html:has("keyword-record"), html)
    assert(html:has("nuppdoc-token-meta\">readonly<"), html)
    assert(html:has("nuppdoc-token-meta\">writeonly<"), html)
    assert(html:has("keyword-local"), html)
    assert(not html:has("<a "), html)
end

function M.highlightsCurrentNuppSyntaxWithTheParser()
    assert(require("nupp.tools.syntaxstyle").spans("local =", "broken.nupp") == nil)
    local html = doc.highlight(
        table.concat(
            {
                "@!internal",
                "local interface Factory<P...>",
                "   constructor(self, ...: P...)",
                "   end",
                "   satisfies |self| -> self.ready",
                "end",
                "local function worker()",
                "   yields (number) resumes (boolean): const unknown & Serializable",
                "   return Factory()",
                "end",
            },
            "\n"
        )
    )
    assert(html:has("nuppdoc-token-meta"), html)
    assert(html:has(">internal</span>"), html)
    assert(html:has("keyword-constructor"), html)
    assert(html:has("keyword-satisfies"), html)
    assert(html:has("keyword-yields"), html)
    assert(html:has("keyword-resumes"), html)
    assert(not html:has("keyword-new"), html)
    assert(html:has("nuppdoc-token-type"), html)
end

function M.generatedApiPointersResolveWithoutInventingASourceFile()
    local page = {source = "docs/learn/language/annotations.md", path = "learn/language/annotations"}
    local pages = {page, {path = "api", title = "API reference", api = true}}
    local markdown = "[`@aot`](../../api.md#annotation-aot)"
    local rewritten = urls.rewriteConfiguredPageLinks(markdown, page, pages, "learn/language/annotations/index.html")
    assert(rewritten == "[`@aot`](../../../api/index.html#annotation-aot)", rewritten)
    assert(not pages[2].source, "a generated API pointer pretended to be a handwritten file")
end

function M.highlightsAssociatedTypeAndDirectiveKeywordsWithTheParser()
    local html = doc.highlight(
        table.concat(
            {
                "interface Matcher",
                "    associated type Result = R",
                "end",
                "local compiled = comptime do return 1 end",
                "@nosuspend do end",
            },
            "\n"
        )
    )
    assert(html:has("keyword-associated"), html)
    assert(html:has("keyword-type"), html)
    -- `comptime`/`@nosuspend` get the directive colour, not the ordinary keyword one.
    assert(html:has("class=\"token directive nuppdoc-token-meta\">comptime<"), html)
    assert(
        html:has(
            "class=\"token directive nuppdoc-token-meta\">@</span><span class=\"token directive nuppdoc-token-meta\">nosuspend<"
        ),
        html
    )
    assert(not html:has("keyword-comptime"), html)
    assert(not html:has("keyword-nosuspend"), html)
end

function M.codeExamplesStayHighlightedWithoutAutomaticLinks()
    local markdown = table.concat({"```nupp", "local item: Widget = createWidget()", "```", "", "[](Widget)",}, "\n")
    local html = require("nupp.tools.doc.html").markdownHtml(markdown, {Widget = "#widget", createWidget = "#create"})
    local code = assert(CODEPATTERN3:find(html)?.:get(1), html)
    assert(code:has("nuppdoc-token-"), code)
    assert(not code:has("<a "), code)
    assert(html:has("href=\"#widget\""), "explicit symbol link is missing")

    local details = require(
        "nupp.tools.doc.html"
    ).markdownHtml("#### Arguments\n\n`item` - `Widget`\n:   a widget\n", {Widget = "#widget"}, 0, "example")
    local term = assert(TERMPATTERN:find(details)?.:get(1), details)
    assert(term:has("nuppdoc-token-"), term)
    assert(not term:has("<a "), term)
end

-- Lua goes through the compiler's own lexer, which reads it exactly; nothing in
-- it links, since a Lua name is not a Nupp declaration.
function M.luaFencesAreHighlightedByTheNuppLexer()
    local html = highlight.codeHtml("local count = 1 -- note\nreturn count .. 'x'", "lua")
    assert(html:has("nuppdoc-token-keyword\">local<"), html)
    assert(html:has("nuppdoc-token-comment\">-- note<"), html)
    assert(html:has("nuppdoc-token-number\">1<"), html)
    assert(html:has("nuppdoc-token-string\">&#39;x&#39;<"), html)
    assert(not html:has("<a "), html)
end

-- The other languages a document fences are small tables of delimiters and
-- keywords: enough to colour comments, strings and keywords, and nothing that
-- would need a grammar. Anything else is escaped text.
function M.tableDrivenFencesColourTheirTokens()
    local shell = highlight.codeHtml('# build it\nif [ -n "$ROOT" ]; then ./bin/nupp build; fi', "bash")
    assert(shell:has("nuppdoc-token-comment\"># build it<"), shell)
    assert(shell:has("keyword-if nuppdoc-token-keyword\">if<"), shell)
    assert(shell:has("nuppdoc-token-string\">&quot;$ROOT&quot;<"), shell)
    assert(shell:has("nuppdoc-token-function\">./bin/nupp<"), shell)
    local json = highlight.codeHtml('{"name": "x", "ok": true, "n": 3}', "json")
    assert(json:has("nuppdoc-token-property\">&quot;name&quot;<"), json)
    assert(json:has("nuppdoc-token-string\">&quot;x&quot;<"), json)
    assert(json:has("nuppdoc-token-boolean\">true<"), json)
    assert(json:has("nuppdoc-token-number\">3<"), json)
    local c = highlight.codeHtml("#include <stdio.h>\nint main(void) { return 0; } /* done */", "c")
    assert(c:has("nuppdoc-token-meta\">#include &lt;stdio.h&gt;<"), c)
    assert(c:has("nuppdoc-token-type\">int<"), c)
    assert(c:has("keyword-return nuppdoc-token-keyword\">return<"), c)
    assert(c:has("nuppdoc-token-comment\">/* done */<"), c)
    local diff = highlight.codeHtml("@@ -1 +1 @@\n-old\n+new", "diff")
    assert(diff:has("nuppdoc-token-meta\">@@ -1 +1 @@<"), diff)
    assert(diff:has("nuppdoc-token-string\">+new<"), diff)
    local plain = highlight.codeHtml("<b>bold</b>", "llvm")
    assert(plain == "&lt;b&gt;bold&lt;/b&gt;", plain)
end

function M.documentsDeclarationFilesWithoutAskingForEverything()
    local declarations = table.concat(
        {
            "--- The shared limit.",
            "--- @return The limit.",
            "local limit: function(): number",
            "",
            "--- An implementation detail.",
            "--- @local",
            "local hidden: function(): number",
        },
        "\n"
    ) .. "\n"
    local module = assert(doc.extract(declarations, "src/lib.d.nupp", "lib"))
    local names = {}
    for _, item in ipairs(module.items) do
        names[item.name] = true
    end
    assert(names.limit, "a declaration file must document without --include-private")
    assert(not names.hidden, "@local must still opt a declaration out")
    local plain = assert(doc.extract(declarations, "src/lib.nupp", "lib"))
    assert(#plain.items == 0, "an ordinary module must keep its locals private")
end

function M.documentsTheProjectSourcesRatherThanTheWholeTree()
    local dir = tempProject({
        ["nupp.lua"] = "return { include = {\"src\"} }\n",
        ["src/math.nupp"] = SOURCE,
        ["src/.worktree/copy.nupp"] = "--- A hidden copy.\nfunction copied(): number return 1 end\n",
        ["scratch/extra.nupp"] = "--- Outside the include list.\nfunction extra(): number return 2 end\n",
    })
    local output = nupp(dir, "doc --kind markdown -o api.md")
    assert(output == "", output)
    local api = readFile(dir .. "/api.md")
    assert(api:has("# `math`"), api)
    assert(not api:has("copied"), "documented a hidden directory")
    assert(not api:has("extra"), "documented outside the include list")
    os.execute("rm -rf '" .. dir .. "'")
end

-- `scope:spawn(arguments..., f)` is what a caller writes, and the compiler rotates it
-- into the declaration's callable-first order. The reference prints the call.
function M.literalComptimeShapesDocumentTheirActualMemberTypes()
    local source = [[
module contract
const types = require("types")
@comptime
local function Handle(F: type): type
    if types.kind(F) ~= "function" then
        return types.error("a handle needs a function")
    end
    return types.shape({
        --- Returns the complete body result pack.
        {name = "await", read = types.functiontype(types.pack({types.any}), types.results(F))},
        {name = "done", read = types.functiontype(types.pack({types.any}), types.pack({types.bool}))},
        {name = "label", read = types.literal("types.Reader")},
    })
end
export type Task<G> = Handle(G)
]]
    local module = assert(doc.extract(source, "src/contract.nupp", "contract"))
    local task = assert(module.items[1])
    local members = {}
    for _, member in ipairs(task.members) do
        members[member.name] = member
    end
    assert(members.await and members.await.isFunction, "the actual shape declares await")
    assert(members.await.type == "function(any): unpackof types.results(G)", members.await.type)
    assert(members.await.returns[1].type == "unpackof types.results(G)")
    assert(members.await.text == "Returns the complete body result pack.")
    assert(members.done.returns[1].type == "boolean", members.done.type)
    assert(members.label.type == '"types.Reader"', members.label.type)

    for _, unknown in ipairs({
        TYPESSHAPEPATTERN:replace(source, "types.shape(descriptors or {", 1),
        source:replace("require(\"types\")", "require(\"other\")", 1),
        source:replace("local function Handle(F: type)", "local function Handle(F: type, types: table)", 1),
        RETURNTYPESPATTERN:replace(source, "F = types.integer\n    return types.shape", 1),
        RETURNTYPESPATTERN:replace(source, "local F = types.integer\n    return types.shape", 1),
        RETURNTYPESPATTERN:replace(source, "types.shape = other\n    return types.shape", 1),
        RETURNTYPESPATTERN:replace(source, "types[\"functiontype\"] = other\n    return types.shape", 1),
        source:replace("@comptime\n", "types.shape = other\n@comptime\n", 1),
        (source:replace("@comptime\n", "", 1)),
    }) do
        local opaque = assert(doc.extract(unknown, "src/contract.nupp", "contract"))
        assert(#opaque.items[1].members == 0, "unknown or shadowed builders stay opaque")
    end
end

function M.coroutineWorkerDocsRetainScopesAndTaskResultPacks()
    local dir = tempProject({["nupp.lua"] = "return {}\n"})
    local root = HERE .. "/.."
    local ok, problem = doc.build(
        root,
        {include = {"src"}},
        {
            sources = {
                "src/nupp/tasks.nupp",
                "src/nupp/workers/contracts.nupp",
                "src/nupp/runtime/standardcoroutine.nupp",
            },
        },
        {format = "json", output = dir .. "/api.json"}
    )
    assert(ok == 0, tostring(problem))
    local json = require("serde.json")
    local model = assert(json.decodevalue(readFile(dir .. "/api.json")))
    local modules = {}
    for _, module in ipairs(model.modules) do
        modules[module.name] = module
    end
    local items = {}
    for _, item in ipairs(assert(modules.coroutine).items) do
        items[item.name] = item
    end
    local scope = {}
    for _, member in ipairs(assert(items.Scope).members) do
        scope[member.name] = member
    end
    assert(scope.work and scope.spawn and scope.cancel and scope.close, "scope owns worker creation and settlement")
    assert(not scope.fork, "the preceding public worker-creation name is absent")
    local task = {}
    for _, member in ipairs(assert(items.Task).members) do
        task[member.name] = member
    end
    assert(task.await and task.isdone and task.status and task.cancel, "task methods come from the actual type builder")
    assert(task.inspect and task.inspect.type:has("TaskSnapshot"), "inspect returns the bound snapshot type")
    assert(task.await.type:has("unpackof types.results(F)"), task.await.type)
    assert(task.status.type:has("\"cancelled\""), task.status.type)
    assert(items.Worker, "the sendable worker body type belongs to coroutine")
    assert(items.Nullary and items.Parameters, "spawn signature types belong to coroutine")
    assert(not scope.spawn.type:has("nupp."), "spawn types must use their public names")
    assert(items.Submitted and items.Submitted.comptimeKind == "function", "the signature helper belongs to coroutine")
    assert(scope.work.type:has("Submitted(F)"), scope.work.type)
    assert(not scope.work.type:has("nupp."), "public work signatures must use their exported type names")
    assert(not modules["coroutine.workers"], "the retired worker module is absent")
    assert(not modules["nupp.tasks"] and not modules["nupp.workers.contracts"], "implementation modules stay private")
    os.execute("rm -rf '" .. dir .. "'")
end

function M.reloadDocsDescribeThePublicWatchBoundary()
    local page = assert(require("nupp.tools.doc.stdlib").page({path = "api"}))
    local reload, debugModule
    for _, module in ipairs(page.modules) do
        if module.name == "debug" then
            debugModule = module
        end
        if module.name == "debug.reload" then
            reload = module
        end
        assert(module.name ~= "nupp.hotreload", "the retired public route is absent")
    end
    assert(reload and #reload.items == 3, "reload publishes generation, poll, and its result type")
    local names = {}
    for _, item in ipairs(reload.items) do
        names[item.name] = item.kind
    end
    assert(names.generation == "function" and names.poll == "function")
    local pollType
    for _, item in ipairs(reload.items) do
        if item.path == "debug.reload.ReloadPoll" then
            pollType = item
        end
    end
    assert(pollType and #pollType.members == 6, "the poll result has one documented public contract")
    for _, item in ipairs(assert(debugModule).items) do
        assert(item.name ~= "ReloadPoll", "the poll result belongs to debug.reload")
    end
end

function M.aRotatedCallSurfaceIsPrintedInCallOrder()
    local path = HERE .. "/../src/nupp/tasks.nupp"
    local module = assert(doc.extract(readFile(path), path, "nupp.tasks"))
    local members = {}
    for _, item in ipairs(module.items) do
        for _, member in ipairs(item.members or {}) do
            members[member.path] = member
        end
    end
    local spawn = assert(members["nupp.tasks.Scope.spawn"], "Scope:spawn is documented")
    assert(
        spawn.type:has(
            "(borrows self: nupp.tasks.Scope, ...: unpackof nupp.workers.contracts.Parameters(F), takes body: F)"
        ),
        "the body comes after its arguments: " .. spawn.type
    )
    assert(
        spawn.type:has("(borrows self: nupp.tasks.Scope, name: string, takes body: F)"),
        "and after the name in the named overload: " .. spawn.type
    )
    assert(spawn.params[#spawn.params].name == "body", "the parameter table follows the same order")
    local work = assert(members["nupp.tasks.Scope.work"], "Scope:work is documented")
    assert(work.type:has("Submitted(F), F)"), "work takes its callable last: " .. work.type)
    local cancel = assert(members["nupp.tasks.Scope.cancel"], "Scope:cancel is documented")
    assert(
        cancel.type:has("(borrows self: nupp.tasks.Scope, reason: string?)"),
        "an ordinary member keeps its order: " .. cancel.type
    )
end

-- What to produce is `--kind`, so every argument is a source path: a leading word
-- that happens to name a format is a path like any other.
function M.theKindIsAnOptionAndEveryArgumentIsAPath()
    local dir = tempProject({["nupp.lua"] = "return { include = {\"src\"} }\n", ["src/math.nupp"] = SOURCE})
    local output = nupp(dir, "doc --kind json -o api.json src")
    assert(output == "", output)
    assert(readFile(dir .. "/api.json"):has("\"modules\""), "--kind json writes the JSON model")

    local function status(arguments)
        return nupp(dir, "doc " .. arguments, true)
    end

    local positional = status("json -o other.json")
    assert(positional:has("rc=1"), "json is a source path now, and there is none: " .. positional)
    assert(positional:has("no source file or directory named json"), "and says so: " .. positional)
    assert(not io.open(dir .. "/other.json", "rb"), "and no document was written")
    local alias = status("--kind md -o api.md")
    assert(alias:has("rc=2"), "md is not a kind: " .. alias)
    os.execute("rm -rf '" .. dir .. "'")
end

-- A manifest that is there and does not load is an error, as it is for every other
-- command, not the same thing as having none: read as absent, it documented the whole
-- tree under the wrong module names and exited 0.
function M.aManifestThatDoesNotLoadStopsTheRun()
    for _, manifest in ipairs({"return { include = { \"src\" }, build = 5\n", "return 5\n", "error('boom')\n",}) do
        local dir = tempProject({["nupp.lua"] = manifest, ["src/math.nupp"] = SOURCE})
        local output = nupp(dir, "doc --kind markdown -o api.md", true)
        assert(output:has("rc=1"), manifest .. output)
        assert(output:has("nupp.lua"), output)
        assert(not output:has("nupp: nupp:"), output)
        assert(not io.open(dir .. "/api.md", "rb"), "a broken manifest still wrote documentation")
        os.execute("rm -rf '" .. dir .. "'")
    end
end

-- `doc --all` selected unexported declarations while the manifest's
-- `includePrivate` selected internal modules, and neither reached the other.
-- One flag now covers both.
function M.includePrivateCoversUnexportedDeclarationsAndInternalModules()
    local dir = tempProject({
        ["nupp.lua"] = "return {include = {\"src\"}}\n",
        [
            "src/shown.nupp"
        ] = "module shown\nexport function visible(): number return 1 end\n"
        .. "local function unexported(): number return 2 end\n",
        ["src/internal/secret.nupp"] = "function secret(): number return 3 end\n",
    })
    local public = nupp(dir, "doc --kind markdown -o public.md src")
    local publicText = readFile(dir .. "/public.md")
    assert(publicText:has("visible"), public .. publicText)
    assert(not publicText:has("unexported"), publicText)
    assert(not publicText:has("internal.secret"), publicText)
    local complete = nupp(dir, "doc --kind markdown --include-private -o complete.md src")
    local completeText = readFile(dir .. "/complete.md")
    assert(completeText:has("unexported"), complete .. completeText)
    assert(completeText:has("internal.secret"), completeText)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.hoistsQualifiedTypesOutOfHiddenDeclarationModules()
    local dir = tempProject({
        [
            "src/nupp/init.nupp"
        ] = table.concat(
            {"--[[", "The public namespace.", "]]", "", "--- Makes a codec.", "function newJSON(): nupp.JSON end",},
            "\n"
        ) .. "\n",
        ["src/nupp/compiler/init.nupp"] = "@!internal\nreturn {}\n",
        [
            "src/nupp/compiler/prelude.d.nupp"
        ] = table.concat(
            {"--- One JSON codec.", "interface nupp.JSON", "   encode: function(value: any): string", "end",},
            "\n"
        ) .. "\n",
    })
    local config = {include = {"src"}}
    assert(doc.build(dir, config, {sources = {"src"}}, {format = "site", output = "site"}) == 0)
    local public = readFile(dir .. "/site/modules/nupp/index.html")
    assert(public:has("<section class=\"nuppdoc-api-item\" id=\"nupp.JSON\">"), public)
    assert(not public:has("nuppdoc-code-link"), "qualified return type was automatically linked")
    assert(
        not io.open(dir .. "/site/modules/nupp/compiler/prelude/index.html", "rb"),
        "the hidden declaration module was documented"
    )
    os.execute("rm -rf '" .. dir .. "'")
end

function M.aNamingConventionIsNotAConstructor()
    -- A `constructor` declaration documents inside the
    -- record it belongs to. A module function is a function whatever it is named,
    -- so nothing reads `newEngine` as a kind of its own.
    local files = {
        [
            "src/engine.nupp"
        ] = table.concat(
            {
                "--[[",
                "The engine.",
                "]]",
                "",
                "--- Starts one.",
                "function newEngine(): nil end",
                "",
                "--- Builds one.",
                "function makeEngine(): nil end",
            },
            "\n"
        ) .. "\n",
    }
    local dir = tempProject(files)
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "site", output = "site"}) == 0)
    local page = readFile(dir .. "/site/modules/engine/index.html")
    local markdown = readFile(dir .. "/site/modules/engine.md")
    os.execute("rm -rf '" .. dir .. "'")

    assert(not page:has("Constructors"), page)
    assert(not markdown:has("Constructors"), markdown)
    assert(not page:has("nuppdoc-kind-constructor"), page)
    local functionsAt = assert(page:index("<h2 id=\"functions\">Functions"))
    assert(page:index("id=\"engine.newEngine\"><h3>", functionsAt), page)
    assert(page:index("id=\"engine.makeEngine\"><h3>", functionsAt), page)
    assert(markdown:has("### `newEngine` _function_"), markdown)
    assert(markdown:has("### `makeEngine` _function_"), markdown)
end

function M.markdownLinksNestedModulesAndReferences()
    local dir = tempProject({
        [
            "src/engine/init.nupp"
        ] = table.concat(
            {
                "--[[",
                "The engine. Sound comes out of [](engine.audio), and a run holds one",
                "[](engine.Engine).",
                "]]",
                "",
                "--- Starts the engine.",
                "function start(): nil end",
                "",
                "--- A running engine.",
                "record Engine",
                "   running: boolean",
                "end",
            },
            "\n"
        ) .. "\n",
        ["src/engine/audio.nupp"] = "--[[\nAudio helpers.\n]]\nfunction play(): nil end\n",
    })
    local config = {include = {"src"}}
    assert(doc.build(dir, config, {sources = {"src"}}, {format = "markdown", output = "api.md"}) == 0)
    local api = readFile(dir .. "/api.md")
    -- one document holds every module, so every reference in it resolves
    assert(api:has("<a id=\"engine\"></a>"), api)
    assert(api:has("**submodules**"), api)
    assert(not api:has("<abbr"), "module overview still includes kind badges")
    assert(
        assert(api:index("**functions**")) < assert(api:index("**submodules**")),
        "functions must precede submodules in the module overview"
    )
    assert(api:has("[`audio`](#engine.audio)"), api)
    assert(api:has("[`engine.audio`](#engine.audio), and a run holds one"), api)
    assert(api:has("[`engine.Engine`](#engine.Engine)"), api)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.namespaceBackedDeclarationsBelongOnlyToTheirSubmodule()
    local dir = tempProject({
        [
            "src/nupp.nupp"
        ] = table.concat(
            {
                "--- @namespace nupp",
                "--- @export",
                "local nupp: {",
                "   --- Widget construction.",
                "   --- @namespace",
                "   widgets: nupp.widgets",
                "}",
                "",
                "--- Constructs widgets.",
                "record nupp.widgets",
                "   --- Selects the widget size.",
                "   type Mode = 'small' | 'large'",
                "",
                "   --- Constructs a widget.",
                "   create: function(source: string): nupp.widgets.Widget<any>",
                "",
                "   --- A configured widget.",
                "   record Widget<T>",
                "      --- Reads a value.",
                "      read: function(self, subject: string): T?",
                "   end",
                "end",
            },
            "\n"
        ) .. "\n",
    })
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "markdown", output = "api.md"}) == 0)
    local api = readFile(dir .. "/api.md")
    local nestedAt = assert(api:index("<a id=\"nupp.widgets\"></a>"), api)
    local parent = api:sub(1, nestedAt - 1)
    local nested = api:sub(nestedAt)
    assert(parent:has("**submodules**"), parent)
    assert(parent:has("[`widgets`](#nupp.widgets)"), parent)
    assert(not parent:has("### `widgets` _record_"), parent)
    assert(not parent:has("record nupp.widgets"), parent)
    assert(nested:has("Constructs widgets."), nested)
    assert(nested:has("### `Mode` _type_"), nested)
    assert(nested:has("### `Widget` _record_"), nested)
    assert(nested:has("### `create` _function_"), nested)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.aNamespaceAndTheModuleImplementingItShareOnePage()
    local dir = tempProject({
        [
            "src/types.nupp"
        ] = table.concat(
            {
                "--- @namespace types",
                "--- @export",
                "local types: {",
                "   --- Generates checked members on a declaration.",
                "   --- @namespace",
                "   derive: types.derive",
                "}",
                "",
                "record types.derive",
                "   --- Declares what a provider generates.",
                "   implement: function(): boolean",
                "",
                "   --- Renders the declaration fields.",
                "   Debug: function(): boolean",
                "end",
            },
            "\n"
        ) .. "\n",
        [
            "src/types/derive.nupp"
        ] = table.concat(
            {
                "local derive = {}",
                "",
                "function derive.Debug(): boolean",
                "   return true",
                "end",
                "",
                "return derive",
            },
            "\n"
        ) .. "\n",
    })
    local config, settings = {include = {"src"}}, {sources = {"src"}}
    assert(doc.build(dir, config, settings, {format = "site", output = "site"}) == 0)
    local page = readFile(dir .. "/site/modules/types/derive/index.html")
    assert(page:has("Generates checked members on a declaration."), page)
    assert(page:has("id=\"types.derive.implement\""), page)
    local anchors = page:count("id=\"types.derive.Debug\"")
    assert(anchors == 1, page)
    assert(page:has("Renders the declaration fields."), page)
    assert(doc.build(dir, config, settings, {format = "markdown", output = "api.md"}) == 0)
    local api = readFile(dir .. "/api.md")
    local sections = api:count("<a id=\"types.derive\"></a>")
    assert(sections == 1, api)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.docsBuildTargetWritesSiteAndMarkdown()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[return {
   include = {"src"},
   build = {default = "docs", targets = {
      docs = {kind = "docs", sources = {"src"}, format = "both",
         outDir = "site", title = "Example API"},
   }},
}
]],
        ["src/math.nupp"] = SOURCE,
    })
    local checked = nupp(dir, "check --target docs")
    assert(checked == "", checked)
    assert(not io.open(dir .. "/site/index.html", "rb"), "checking a docs target must not write output")
    local output = nupp(dir, "build")
    assert(output == "", output)
    local html = readFile(dir .. "/site/modules/math/index.html")
    assert(html:has("nuppdoc-shell"), "Nuppdoc layout class missing")
    assert(html:has("<span class=\"nuppdoc-mark\">++</span>"), "default header mark missing")
    assert(html:has("id=\"math.add\""), "API anchor missing")
    assert(html:has("<a href=\"../guide.html\">guide</a>"), "Markdown link missing")
    assert(html:has("nuppdoc-token-keyword"), "NUPP syntax highlighting missing")
    assert(readFile(dir .. "/site/api.md"):has("# `math`"))
    assert(readFile(dir .. "/site/assets/style.css"):has("--nuppdoc-dark-accent"), "Nuppdoc theme tokens missing")
    os.execute("rm -rf '" .. dir .. "'")
end

function M.jsonDocumentationExposesTheParseOnlyModel()
    local json = require("testjson")
    local dir = tempProject({["src/math.nupp"] = SOURCE})
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "json", output = "api.json"}) == 0)
    local model = json.decode(readFile(dir .. "/api.json"))
    assert(model.schemaVersion == 3, "documentation model version missing")
    assert(model.modules[1].name == "math", "module name missing from JSON model")
    assert(model.modules[1].items[1].name == "add", "declaration missing from JSON model")
    assert(model.modules[1].items[1].params[1].name == "left", "parameter missing from JSON model")
    os.execute("rm -rf '" .. dir .. "'")
end

-- A manifest's outDir says where its own format goes. Asking for another format
-- used to write there anyway, so `nupp doc json` wrote one file over the site
-- directory and the next docs build could not recreate it.
function M.anotherFormatDoesNotWriteOverTheConfiguredSite()
    local dir = tempProject({["src/math.nupp"] = SOURCE})
    local settings = {sources = {"src"}, format = "site", outDir = "site"}
    assert(doc.build(dir, {include = {"src"}}, settings, {}) == 0)
    assert(readFile(dir .. "/site/index.html"), "the configured site was not written")
    assert(doc.build(dir, {include = {"src"}}, settings, {format = "json"}) == 0)
    assert(readFile(dir .. "/build/docs.json"), "json did not go to its own default")
    assert(readFile(dir .. "/site/index.html"), "json replaced the configured site")
    os.execute("rm -rf '" .. dir .. "'")
end

local ALIASED_PHASES = table.concat(
    {
        "module game.internal.phases",
        "",
        "--[[",
        "The frame order.",
        "]]",
        "",
        "--- A phase name.",
        "export type Phase = string",
        "",
        "--- Names the first phase.",
        "export const First: Phase = \"First\"",
        "",
        "--- Returns a phase by its position.",
        "--- @param index the one-based position",
        "--- @return the phase, or nil past the last one",
        "export function at(index: integer): Phase?",
        "   if index == 1 then",
        "      return First",
        "   end",
        "",
        "   return nil",
        "end",
    },
    "\n"
) .. "\n"

local function aliasModel(files)
    local json = require("testjson")
    local dir = tempProject(files)
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "json", output = "api.json"}) == 0)
    local model = json.decode(readFile(dir .. "/api.json"))
    os.execute("rm -rf '" .. dir .. "'")
    local byName = {}
    for _, module in ipairs(model.modules) do
        byName[module.name] = module
    end

    return byName
end

function M.affineAliasesLinkToTheGenericWrappedType()
    local modules = aliasModel({
        [
            "src/bytes/span.nupp"
        ] = [[
module bytes.span
local source = require("internal.span")
export type Span<T> = source.Span<T>
export type Writable<T> = source.Writable<T>
]],
        [
            "src/internal/span.nupp"
        ] = [[
@!internal
module internal.span
export interface Span<T>
    get: function(self: Span<T>, index: integer): T
end
export type Writable<T> = affine(Span<T>)
]],
    })
    local module = assert(modules["bytes.span"])
    local writable
    for _, item in ipairs(module.items) do
        if item.name == "Writable" then
            writable = item
        end
    end
    assert(writable and writable.signature:has("affine(Span<T>)"), writable and writable.signature)
    local rendered = doc.markdown({module})
    assert(rendered:has("See [`Span`](#bytes.span.Span) for the wrapped type's operations."), rendered)
end

function M.directRequireMemberAliasesKeepFunctionContracts()
    local modules = aliasModel({
        [
            "src/encoding.nupp"
        ] = [[
module encoding
--- Encodes bytes as text.
export const encode = require("internal.encoding").encode
]],
        [
            "src/internal/encoding.nupp"
        ] = [[
@!internal
module internal.encoding
export function encode(bytes: string): string
    return bytes
end
]],
    })
    local item = assert(modules.encoding.items[1])
    assert(item.kind == "function", "a direct require member retains its callable category")
    assert(item.params[1].name == "bytes" and item.params[1].type == "string")
    assert(item.returns[1].type == "string")
    assert(item.doc.text == "Encodes bytes as text.")
end

function M.ambientNamespaceSelfAliasesKeepTheirDeclarations()
    local modules = aliasModel({
        ["src/schema/reflect.nupp"] = [[
module schema.reflect
export type Node = schema.reflect.Node
]],
        [
            "src/internal/prelude.d.nupp"
        ] = [[
--- @namespace schema
local schema: {
    --- Describes schema types.
    --- @namespace schema.reflect
    reflect: schema.Reflection
}
record schema.Reflection
    --- A node in the schema graph.
    record Node
        --- The node category.
        kind: string
    end
end
]],
    })
    local item = assert(modules["schema.reflect"].items[1])
    assert(item.kind == "record", "an ambient record replaces the facade's self-alias")
    assert(item.name == "Node" and item.path == "schema.reflect.Node")
    assert(item.members[1].name == "kind" and item.members[1].type == "string")
    assert(item.doc.text == "A node in the schema graph.")
end

-- `export const phases = phasevalues` publishes `game.phases.First`, which the checker
-- resolves and a parse of the aliasing file alone cannot describe. The values behind
-- the name have to reach the reader through it, because the module they are written in
-- is internal and has no page.
function M.aModuleAliasConstDocumentsTheNamespaceItPublishes()
    local byName = aliasModel({
        ["src/game/internal/phases.nupp"] = ALIASED_PHASES,
        [
            "src/game/init.nupp"
        ] = table.concat(
            {
                "module game",
                "",
                'local phasevalues = require("game.internal.phases")',
                "",
                "--- A frame phase.",
                "export type Phase = phasevalues.Phase",
                "",
                "--- The ordered frame phase constants.",
                "export const phases = phasevalues",
            },
            "\n"
        ) .. "\n",
    })
    assert(byName["game"], "the aliasing module is missing")
    assert(not byName["game.internal.phases"], "an internal module must stay off the site")
    for _, item in ipairs(byName["game"].items) do
        assert(item.name ~= "phases", "the bare alias declaration outlived the module it published")
    end
    local namespace = byName["game.phases"]
    assert(namespace, "the alias published no module")
    assert(namespace.text == "The ordered frame phase constants.", namespace.text)
    local byItem = {}
    for _, item in ipairs(namespace.items) do
        byItem[item.name] = item
    end
    assert(byItem.First and byItem.First.kind == "variable", "an aliased constant is missing")
    assert(byItem.First.doc.text == "Names the first phase.", "an aliased constant lost its documentation")
    assert(byItem.at and byItem.at.kind == "function", "an aliased function is missing")
    assert(byItem.at.params[1].name == "index", "an aliased function lost its parameters")
    -- A value binding carries no types, so `game.phases.Phase` is a spelling the
    -- checker rejects. The type the module means to re-export is its own `export type`
    -- alias.
    assert(not byItem.Phase, "a type reached the page through a value binding")
    local aliasedType = nil
    for _, item in ipairs(byName["game"].items) do
        if item.name == "Phase" then
            aliasedType = item
        end
    end
    assert(aliasedType and aliasedType.kind == "type", "the exported type alias is missing")
end

function M.privateExportTablesDoNotPublishTypesOnMatchingPublicRoots()
    local byName = aliasModel({
        [
            "src/widget/init.nupp"
        ] = [[
module widget
local model = require("widget.internal.model")
--- A visible value.
export type Value = model.Value
]],
        [
            "src/widget/internal/model.nupp"
        ] = [[
@!internal
module widget.internal.model
local widget = {}
--- A value shared with the public facade.
record widget.Value
    --- The stored number.
    count: integer
end
--- A provider-only handle.
record widget.Hidden
    --- The private integration hook.
    integration: function(): nil
end
export = widget
]],
    })
    local module = assert(byName.widget, "the public facade is missing")
    assert(not byName["widget.internal.model"], "the private implementation has a public page")
    assert(#module.items == 1, "a matching local table published private declarations")
    local value = module.items[1]
    assert(value.name == "Value" and value.path == "widget.Value", "the explicit alias is missing")
    assert(#value.members == 1 and value.members[1].name == "count", "the explicit alias lost its contract")
end

-- An aliased module the site already shows keeps its one page. The declaration says
-- what it holds by naming it, which the symbol index links, rather than by being
-- copied.
function M.aModuleAliasNamesATargetTheSiteAlreadyDocuments()
    local byName = aliasModel({
        [
            "src/game/phasevalues.nupp"
        ] = ALIASED_PHASES:replace("module game.internal.phases", "module game.phasevalues", 1),
        [
            "src/game/init.nupp"
        ] = table.concat(
            {
                "module game",
                "",
                'local phasevalues = require("game.phasevalues")',
                "",
                "--- The ordered frame phase constants.",
                "export const phases = phasevalues",
            },
            "\n"
        ) .. "\n",
    })
    assert(byName["game.phasevalues"], "the aliased module lost its own page")
    assert(not byName["game.phases"], "a documented module was copied onto a second page")
    local alias = nil
    for _, item in ipairs(byName["game"].items) do
        if item.name == "phases" then
            alias = item
        end
    end
    assert(alias, "the alias declaration is missing")
    assert(alias.signature == "const phases = game.phasevalues", alias.signature)
end

function M.aPageDirectoryPublishesEveryDocumentAndGeneratesItsIndex()
    local dir = tempProject({
        ["src/math.nupp"] = SOURCE,
        [
            "docs/adrs/index.md"
        ] = table.concat(
            {"---", 'title: "ADR 0: Index"', "---", "", "# ADR 0: Index", "", "Why things are the way they are.",},
            "\n"
        ) .. "\n",
        [
            "docs/adrs/0001-process.md"
        ] = table.concat(
            {
                "---",
                "title: Proposal process",
                "status: Active",
                "created: 2026-08-19",
                "---",
                "",
                "## Summary",
                "",
                "How to write one. See [the other](0002-widgets.md).",
            },
            "\n"
        ) .. "\n",
        -- Written second and numbered second, and never named anywhere but here:
        -- a document is published by existing, which is the whole point of a
        -- directory entry over a list of pages.
        [
            "docs/adrs/0002-widgets.md"
        ] = table.concat(
            {"---", "title: Widgets", "status: Draft", "---", "", "## Summary", "", "Widgets.",},
            "\n"
        ) .. "\n",
    })
    local config = {include = {"src"}}
    local settings = {sources = {"src"}, pages = {{path = "adrs", title = "ADRs", directory = "docs/adrs"},}}
    assert(doc.build(dir, config, settings, {format = "site", output = "site"}) == 0)

    local index = readFile(dir .. "/site/adrs/index.html")
    assert(index:has("Why things are the way they are."), "the index lost the prose it was written with")
    assert(
        index:has("<a href=\"../adrs/0001-process/index.html\">Proposal process</a>"),
        "the generated index did not list and link a document"
    )
    assert(index:has(">Widgets</a>"), "a document nothing named was left out of the index")
    assert(index:has(">Draft<"), "the index lost a status")
    assert(
        not index:has("0002-widgets/index.html\">Widgets</a></li>"),
        "a collection document was listed in the sidebar beside its index"
    )

    local first = readFile(dir .. "/site/adrs/0001-process/index.html")
    assert(first:has(">ADR 1: Proposal process<"), "the number and title were not generated into the heading")
    assert(first:has("Status:") and first:has("Active"), "the frontmatter status was not rendered")
    assert(
        first:has("href=\"../../adrs/0002-widgets/index.html\""),
        "a link between two documents was not rewritten to its route"
    )
    assert(not first:has("title: Proposal process"), "the frontmatter block was rendered as prose")
    os.execute("rm -rf '" .. dir .. "'")
end

-- A tree of pages, published by being written rather than by being listed. The
-- manifest names the pattern; every route, title, and place in the navigation is
-- the file's own, which is what keeps a page added on a Tuesday from being a page
-- the site quietly never shows.
function M.aPageTreePublishesEveryFileAtTheRouteItSitsAt()
    local dir = tempProject({
        ["src/math.nupp"] = SOURCE,
        ["docs/index.md"] = "---\norder: 0\n---\n\n# Welcome\n\nThe front page.\n",
        [
            "docs/guides/build.md"
        ] = table.concat(
            {
                "---",
                "order: 20",
                "title: Build system",
                "redirects: guides/building",
                "---",
                "",
                "# Project builds",
                "",
                "See [the tour](../tour.md).",
            },
            "\n"
        ) .. "\n",
        -- No order, so it follows the pages that name one.
        ["docs/guides/zzz.md"] = "# Last of all\n",
        ["docs/tour.md"] = "---\norder: 10\n---\n\n# Tour\n",
        -- Written for whoever writes the docs, and excluded by the entry.
        ["docs/style.md"] = "# House style\n",
    })
    local config = {include = {"src"}}
    local settings = {sources = {"src"}, pages = {{glob = "docs/**.md", exclude = {"docs/style.md"}},}}
    assert(doc.build(dir, config, settings, {format = "site", output = "site"}) == 0)

    local home = readFile(dir .. "/site/index.html")
    assert(home:has("The front page."), "index.md is the route the tree is named from")
    local build = readFile(dir .. "/site/guides/build/index.html")
    assert(build:has("Project builds"), "a page publishes at the path it sits at")
    assert(build:has("href=\"../../tour/index.html\""), "a relative link between two swept pages resolves to a route")
    assert(not io.open(dir .. "/site/style/index.html", "rb"), "an excluded file was published anyway")
    local moved = readFile(dir .. "/site/guides/building/index.html")
    assert(moved:has("guides/build/index.html"), "a frontmatter redirect left no stub: " .. moved)

    -- Navigation is `order`, and a page that names none follows the ones that do.
    -- The sidebar titles a page by its frontmatter where it has one, and by its
    -- heading where it does not.
    local sidebar = SIDEBARPATTERN:find(build)?.text
    assert(sidebar, "the page has a sidebar")
    assert(sidebar:has(">Build system<"), "frontmatter titles the navigation entry: " .. sidebar)
    assert(not sidebar:has(">Project builds<"), "the heading titled it anyway: " .. sidebar)
    assert(
        sidebar:index(">Build system<") < sidebar:index(">Last of all<"),
        "an unordered page came before an ordered one"
    )
    local tour = readFile(dir .. "/site/tour/index.html")
    assert(
        tour:has("Next") and tour:has("Build system"),
        "the page order follows `order` rather than the directory listing"
    )
    os.execute("rm -rf '" .. dir .. "'")
end

-- A collection is a tree the manifest already publishes another way, and a sweep
-- over the directory holding it must not publish every document a second time at
-- a route of its own.
function M.aPageTreeLeavesACollectionToItsOwnEntry()
    local dir = tempProject({
        ["src/math.nupp"] = SOURCE,
        ["docs/index.md"] = "# Welcome\n",
        ["docs/adrs/index.md"] = "# Proposals\n",
        ["docs/adrs/0001-process.md"] = "---\ntitle: Process\n---\n\n## Summary\n",
    })
    local config = {include = {"src"}}
    local settings = {
        sources = {"src"},
        pages = {{glob = "docs/**.md"}, {path = "reference/adrs", title = "ADRs", directory = "docs/adrs"},}
    }
    assert(doc.build(dir, config, settings, {format = "site", output = "site"}) == 0)

    assert(
        io.open(dir .. "/site/reference/adrs/0001-process/index.html", "rb"),
        "the collection publishes its documents"
    )
        :close()
    assert(
        not io.open(dir .. "/site/adrs/0001-process/index.html", "rb"),
        "the sweep published a collection document a second time"
    )
    os.execute("rm -rf '" .. dir .. "'")
end

-- A directory names a sidebar section and a page inside it is a link in that
-- section. The page's own last path segment names the page, so a directory of
-- four guides must not read as four sections holding one link each -- which is
-- what it read as while every segment of a route opened a section of its own.
function M.aPageTreeSectionsDirectoriesRatherThanPages()
    local dir = tempProject({
        ["src/math.nupp"] = SOURCE,
        ["docs/index.md"] = "# Welcome\n",
        ["docs/getting-started/installation.md"] = "---\norder: 10\n---\n\n# Installation\n",
        ["docs/getting-started/tour.md"] = "---\norder: 20\n---\n\n# Tour\n",
        ["docs/guides/integrations/index.md"] = "---\norder: 30\n---\n\n# Integrations\n",
        ["docs/guides/integrations/love.md"] = "---\norder: 40\n---\n\n# LOVE\n",
    })
    local config = {include = {"src"}}
    local settings = {sources = {"src"}, pages = {{glob = "docs/**.md"}}}
    assert(doc.build(dir, config, settings, {format = "site", output = "site"}) == 0)

    local page = readFile(dir .. "/site/getting-started/tour/index.html")
    local sidebar = assert(SIDEBARPATTERN:find(page)?.text, "the page has a sidebar")
    assert(sidebar:has("<summary>Getting started</summary>"), "a directory did not name a section: " .. sidebar)
    assert(not sidebar:has("<summary>Tour</summary>"), "a page opened a section of its own: " .. sidebar)
    assert(not sidebar:has("<summary>Installation</summary>"), "a page opened a section of its own: " .. sidebar)
    assert(
        sidebar:has(">Installation</a>") and sidebar:has(">Tour</a>"),
        "the directory's pages are links in its section: " .. sidebar
    )

    -- A directory holding other pages still names a section, and its own index is
    -- what that name links to rather than an entry repeated inside it.
    local nested = assert(NESTEDPATTERN:find(sidebar)?.text, sidebar)
    assert(
        nested:has("<summary class=\"nuppdoc-sidebar-section-link\">"),
        "a directory below a directory lost its section: " .. sidebar
    )
    assert(
        nested:index(">Integrations</a>") < nested:index(">LOVE</a>"),
        "the section is not named by its own page: " .. sidebar
    )
    assert(nested:count(">Integrations</a>") == 1, "the section index was repeated as an entry inside it: " .. sidebar)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.siteBuildRemovesFilesItNoLongerProduces()
    local dir = tempProject({["src/math.nupp"] = SOURCE, ["docs/guide.md"] = "# Guide\n",})
    local config = {include = {"src"}}
    local first = {sources = {"src"}, pages = {{path = "guide/old", title = "Old guide", source = "docs/guide.md"},}}
    assert(doc.build(dir, config, first, {format = "site", output = "site"}) == 0)
    -- Closed explicitly: Windows refuses to delete a file a handle is still open on,
    -- and an unclosed one here would still be waiting on the garbage collector when
    -- the next build tries to remove this exact file below.
    local firstRoute = assert(io.open(dir .. "/site/guide/old/index.html", "rb"), "first route missing")
    firstRoute:close()

    assert(doc.build(dir, config, {sources = {"src"}}, {format = "site", output = "site"}) == 0)
    assert(
        not io.open(dir .. "/site/guide/old/index.html", "rb"),
        "a route omitted by the next successful build survived"
    )
    assert(not io.open(dir .. "/site/guide/old", "rb"), "the empty route directory survived")
    local currentOutput = assert(
        io.open(dir .. "/site/modules/math/index.html", "rb"),
        "the new site lost a current output"
    )
    currentOutput:close()
    os.execute("rm -rf '" .. dir .. "'")
end

-- The record of the last build's files is read back from the output directory, which
-- may have been committed or unpacked from somewhere else. Only its entries strictly
-- below the output are the site's to remove: not a sibling, not a directory whose name
-- merely starts with the output's, and not one that climbs back out through `..`.
function M.siteRemovalStaysInsideItsOutputDirectory()
    local dir = tempProject({
        ["src/math.nupp"] = SOURCE,
        ["victim.txt"] = "SENTINEL\n",
        ["site2/victim.txt"] = "SENTINEL\n",
        ["site/keep/victim.txt"] = "SENTINEL\n",
    })
    local config = {include = {"src"}}
    local record = assert(io.open(dir .. "/site/.nupp-doc-files.json", "wb"))
    record:write(
        '["'
        .. dir
        .. '/site/../victim.txt", "'
        .. dir
        .. '/victim.txt", "'
        .. dir
        .. '/site2/victim.txt", "'
        .. dir
        .. '/site/keep/../../victim.txt", "'
        .. dir
        .. '/site/./keep/..", 5, "site/../victim.txt"]\n'
    )
    record:close()
    assert(doc.build(dir, config, {sources = {"src"}}, {format = "site", output = "site"}) == 0)
    for _, name in ipairs({"victim.txt", "site2/victim.txt", "site/keep/victim.txt"}) do
        local handle = io.open(dir .. "/" .. name, "rb")
        assert(handle, "a recorded path outside the site removed " .. name)
        handle:close()
    end
    os.execute("rm -rf '" .. dir .. "'")
end

function M.siteMatchesTheNuppdocPageModel()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[return {
   include = {"src"},
   build = {default = "docs", targets = {
      docs = {kind = "docs", sources = {"src"}, format = "site",
         outDir = "site", title = "Example API", name = "Example",
         description = "A small documented project.",
         public = "docs/public",
         customCss = "docs/site.css",
         logo = "images/project.svg",
         github = "https://github.com/example/project",
         pages = {
            {path = "", title = "Example", source = "docs/index.md",
               layout = "home"},
            {path = "guide", title = "Guide", source = "docs/guide.md"},
            {path = "reference/details", title = "Details",
               source = "docs/details.md"},
            {path = "modules/math", title = "Arithmetic",
               source = "docs/math-overview.md"},
         },
      },
   }},
}
]],
        -- The hero and the showcase are the page's own Markdown, between markers,
        -- rather than tables in the manifest beside it.
        [
            "docs/index.md"
        ] = table.concat(
            {
                "<!-- nupp:hero -->",
                "",
                "# Build with Nupp",
                "",
                "Typed LuaJIT programs without ceremony.",
                "",
                "A brief welcome.",
                "",
                "[Get started](guide)",
                "",
                "![Example project icon](images/project.svg)",
                "",
                "<!-- /nupp:hero -->",
                "",
                "Welcome to the project.",
                "",
                "<!-- nupp:features -->",
                "",
                "## Fast",
                "",
                "Parse-only docs.",
                "",
                "```nupp",
                "local speed: number = 1",
                "```",
                "",
                "<!-- /nupp:features -->",
                "",
                "## More details",
            },
            "\n"
        ) .. "\n",
        [
            "docs/math-overview.md"
        ] = table.concat(
            {
                "Hand-written prose above the generated API.",
                "",
                "## Where to start",
                "",
                "With [](math.add), and then the [guide](guide.md).",
                "",
                "See [guide.md](guide.md) for the setup instructions.",
            },
            "\n"
        ) .. "\n",
        ["docs/public/images/project.svg"] = "<svg><title>Example</title></svg>\n",
        ["docs/site.css"] = ":root{--example-project-accent:#315f58}\n",
        [
            "docs/guide.md"
        ] = table.concat(
            {
                "# Guide",
                "",
                "Human-readable setup instructions.",
                "",
                "Start from [](math.add), or from [the engine](engine).",
                "",
                "A reference in a code span is shown rather than made: `[](math.add)`.",
                "",
                "````",
                "```nupp",
                "local x = 1",
                "```",
                "<<< @docs/snippet.abnf",
                "````",
                "",
                "## After the fence",
                "",
                "Still part of the page.",
                "",
                "::: note Before you begin",
                "Use **Markdown** inside this callout.",
                ":::",
                "",
                "## Checked workflows",
                "",
                "Build and run the example.",
                "Read the [details](details.md).",
                "",
                "```lua",
                "local answer = 42 -- highlighted Lua",
                "```",
                "",
                "```nupp",
                "local point: Point",
                "```",
                "",
                "```nupp",
                "local record Resource end",
                "do",
                "   local resource = openResource()",
                "   inspect(resource)",
                "end",
                "```",
                "",
                "```lua:line-numbers",
                "local first = 1",
                "local second = 2",
                "```",
                "",
                "```lua:line-numbers=41 [Excerpt]",
                "local offset = true",
                "```",
                "",
                "```glsl",
                "uniform vec4 color;",
                "```",
                "",
                "::: code-group",
                "```nupp [Nupp]",
                "local record Resource end",
                "do",
                "   local resource = openResource()",
                "   inspect(resource)",
                "end",
                "```",
                "",
                "```lua [Generated Lua]",
                "local resource = openResource()",
                "own.drop(resource)",
                "```",
                ":::",
                "",
            },
            "\n"
        ),
        ["docs/details.md"] = "# Details\n\nA deeper reference.\n\n" .. "<<< @docs/snippet.abnf\n",
        ["docs/snippet.abnf"] = 'rule = "literal" / other\n',
        ["src/math.nupp"] = SOURCE,
        ["src/config.d.nupp"] = NESTED_DECLARATIONS,
        [
            "src/engine/init.nupp"
        ] = table.concat(
            {
                "--[[",
                "Engine entry point.",
                "",
                "Sound comes out of [audio](engine.audio).",
                "]]",
                "",
                "--- A running engine.",
                "record Engine",
                "   running: boolean",
                "end",
                "",
                "--- Starts an engine. Hands back an [](engine.Engine) whose",
                "--- [](engine.Engine.running) is already true, and never [](nothing.at.all).",
                "function newEngine(): Engine end",
                "",
                "--- Boots the engine.",
                "function boot(): nil end",
            },
            "\n"
        ) .. "\n",
        ["src/engine/audio.nupp"] = "--[[\nAudio helpers.\n]]\nfunction play(): nil end\n",
        ["src/engine/render.nupp"] = "--- Rendering helpers.\nfunction draw(): nil end\n",
        -- no engine/gpu module of its own, so that name documents as a namespace
        ["src/engine/gpu/vulkan.nupp"] = "--[[\nThe Vulkan backend.\n]]\n" .. "function submit(): nil end\n",
    })
    local output = nupp(dir, "build")
    assert(output == "", output)

    local home = readFile(dir .. "/site/index.html")
    assert(home:has("nuppdoc-home-hero"), home)
    assert(home:has("Build with Nupp"), home)
    assert(home:index("Typed LuaJIT programs") < home:index("A brief welcome."), "hero content must follow the tagline")
    assert(
        home:index("A brief welcome.") < home:index("class=\"nuppdoc-hero-image\""),
        "hero content must remain beside the image"
    )
    assert(
        home:index("class=\"nuppdoc-hero-image\"") < home:index("Welcome to the project"),
        "home Markdown must follow the hero"
    )
    assert(home:has("nuppdoc-feature-showcase"), home)
    assert(home:has("language-nupp"), home)
    -- The showcase sits where the marker was, so it follows the introduction above
    -- it and precedes whatever the page wrote below. It supplies no heading of its
    -- own: a home page titles its own sections.
    assert(not home:has("Nupp Features"), "the showcase must not emit a heading of its own")
    assert(
        home:index("Welcome to the project") < home:index("nuppdoc-feature-showcase"),
        "features must follow the marked home introduction"
    )
    assert(
        home:index("nuppdoc-feature-showcase") < home:index("More details"),
        "features must precede the rest of the page"
    )
    assert(home:has("class=\"nuppdoc-logo\" src=\"images/project.svg\""), home)
    assert(home:has("src=\"images/project.svg\""), home)
    assert(readFile(dir .. "/site/images/project.svg"):has("Example"))
    assert(home:has("href=\"https://github.com/example/project\""), home)
    assert(home:has("href=\"llms.txt\""), home)
    assert(home:has("class=\"nuppdoc-search-button\""), home)
    assert(home:has("data-nuppdoc-search-index=\"assets/search-index.js\""), home)
    assert(home:has("<a href=\"modules/config/index.html\">API</a>"), home)
    assert(not home:has("<h2 id=\"modules\">Modules</h2>"), home)
    assert(not home:has("class=\"nuppdoc-module-grid\""), home)

    local guide = readFile(dir .. "/site/guide/index.html")
    assert(guide:has("class=\"nuppdoc-logo\" src=\"../images/project.svg\""), guide)
    assert(guide:has("<span class=\"nuppdoc-brand-name\">Example</span>"), guide)
    assert(guide:has("class=\"nuppdoc-breadcrumbs\""), guide)
    assert(guide:has("class=\"nuppdoc-breadcrumb-home\""), guide)
    assert(guide:has("aria-current=\"page\">Guide"), guide)
    assert(guide:has("data-panel-toggle=\"sidebar\""), guide)
    assert(guide:has("data-panel-toggle=\"outline\""), guide)
    assert(guide:has("data-mobile-nav-toggle"), guide)
    local searchAt = assert(guide:index("data-nuppdoc-search"))
    local outlineAt = assert(guide:index("data-mobile-outline-toggle"))
    assert(searchAt < outlineAt, guide)
    assert(guide:index("M8 6.5h12M8 12h12M8 17.5h12", outlineAt), guide)
    assert(guide:has("aria-controls=\"nuppdoc-sidebar\""), guide)
    -- a route naming nothing below it is a link rather than a section that opens
    -- onto itself, and the sidebar opens the section holding the page being read
    -- and leaves the rest shut, so its sections are what a reader sees first
    assert(guide:has("<li><a aria-current=\"page\" href=\"../guide/index.html\">Guide</a>"), guide)
    assert(guide:has("<details><summary>Reference</summary>"), guide)
    assert(guide:has("<details><summary>API reference</summary>"), guide)
    -- API library branches start collapsed, including the current branch.
    assert(
        guide:match(
            '<details><summary class="nuppdoc%-module%-branch%-link">' .. '<a href="[^"]*" aria%-label="engine">'
        ),
        "a top-level module branch must start collapsed"
    )
    assert(
        guide:match(
            '<details><summary class="nuppdoc%-module%-branch%-link">' .. '<a href="[^"]*" aria%-label="engine%.gpu">'
        ),
        "a nested module branch away from the page must stay shut"
    )
    assert(guide:has("class=\"nuppdoc-page-nav\""), guide)
    assert(guide:has("Previous"), guide)
    assert(guide:has("Next"), guide)
    assert(guide:has("nuppdoc-token-keyword"), "the Lua fence was not highlighted")
    assert(guide:has("class=\"nuppdoc-code-group\" role=\"radiogroup\""), "code tabs missing")
    assert(guide:has("class=\"nuppdoc-admonition nuppdoc-admonition-note\""), "admonition missing")
    assert(guide:has("<p class=\"nuppdoc-admonition-title\">Before you begin</p>"), guide)
    assert(guide:has("Use <strong>Markdown</strong> inside this callout."), guide)
    assert(guide:has("class=\"nuppdoc-code-tab\""), "code-tab labels missing")
    assert(guide:has("class=\"nuppdoc-code-block has-line-numbers\""), guide)
    assert(
        guide:has('<span class="nuppdoc-line-numbers" aria-hidden="true">' .. "<span>1</span><span>2</span></span>"),
        guide
    )
    -- an excerpt numbers from where it was cut, and still takes a caption
    assert(guide:has("<span>41</span></span>"), guide)
    assert(guide:has("<figcaption>Excerpt</figcaption>"), guide)
    -- a fence without the option is left alone
    assert(guide:has("<div class=\"nuppdoc-code-block\" data-lang=\"glsl\">"), guide)
    assert(guide:has(">Nupp</label>"), guide)
    assert(guide:has(">Generated Lua</label>"), guide)
    -- every Nupp fence, including the tab inside the code group, is text
    assert(guide:has("<div class=\"nuppdoc-code-block\" data-lang=\"nupp\"><pre>"), guide)
    assert(not guide:has("<iframe"), guide)
    assert(guide:has("keyword-local"), guide)
    assert(guide:has(">Point</span>"), "custom-page example lost its type highlighting")
    assert(not guide:has("nuppdoc-code-link"), "custom-page example was automatically linked")
    assert(
        guide:has("href=\"../reference/details/index.html\""),
        "configured Markdown page link was not rewritten to its public route"
    )
    assert(guide:has("href=\"llms.txt\""), guide)
    assert(readFile(dir .. "/site/guide/llms.txt"):has("# Guide"))

    -- `<<< @path` fetches another file's bytes at build time rather than a page
    -- carrying a copy that can drift from it
    local details = readFile(dir .. "/site/reference/details/index.html")
    assert(details:has("<div class=\"nuppdoc-code-block\" data-lang=\"abnf\">"), details)
    assert(details:has("nuppdoc-token-property\">rule</span>"), details)
    assert(details:has("nuppdoc-token-string\">&quot;literal&quot;</span>"), details)
    assert(not details:has("<<<"), "embed directive was left in the rendered page")

    local module = readFile(dir .. "/site/modules/math/index.html")
    assert(module:has("nuppdoc-overview"), module)
    -- A module page opens its API reference and the path to the current module.
    assert(module:has("<details open><summary>API reference</summary>"), module)
    assert(module:has("<li><a href=\"../../guide/index.html\">Guide</a></li>"), module)
    assert(
        module:match(
            '<details><summary class="nuppdoc%-module%-branch%-link">' .. '<a href="[^"]*" aria%-label="engine">'
        ),
        "a top-level module branch must start collapsed"
    )
    assert(
        module:match(
            '<details><summary class="nuppdoc%-module%-branch%-link">' .. '<a href="[^"]*" aria%-label="engine%.gpu">'
        ),
        "an unrelated nested module branch was left open"
    )
    -- Tealdoc-style category headings group the detailed declarations, and each
    -- declaration is one heading level beneath its group. The fragment still names the
    -- whole entry, so a link lands on the declaration heading.
    local typesAt = assert(module:index("<section class=\"nuppdoc-api-group\"><h2 id=\"types\">Types"))
    local functionsAt = assert(module:index("<section class=\"nuppdoc-api-group\"><h2 id=\"functions\">Functions"))
    local pointAt = assert(module:index("<section class=\"nuppdoc-api-item\" id=\"math.Point\"><h3>", typesAt))
    local addAt = assert(module:index("<section class=\"nuppdoc-api-item\" id=\"math.add\"><h3>", functionsAt))
    assert(functionsAt < addAt and addAt < typesAt and typesAt < pointAt, module)
    assert(module:index("<strong>functions</strong>") < module:index("<strong>types</strong>"), module)
    assert(not module:has("<section class=\"nuppdoc-api-item\" id=\"math.add\"><h2>"), module)
    assert(
        module:has("<a href=\"#math.Point.x\"><code>x</code></a>"),
        "the member overview must link each member to its own section"
    )
    -- A declaration that documents members is a section of the outline in its own
    -- right, closed until the reader is inside it, so a record's fields and methods
    -- are reachable from the contents rather than only by scrolling.
    assert(
        module:has(
            '<li class="nuppdoc-outline-section"><details open><summary>'
            .. '<a href="#types" title="Types">Types</a></summary><ol>'
            .. '<li class="nuppdoc-outline-section"><details><summary>'
            .. '<a href="#math.Point" title="Point">Point</a></summary><ol>'
            .. '<li><a href="#math.Point.x" title="x">x</a></li>'
        ),
        module
    )
    local config = readFile(dir .. "/site/modules/config/index.html")
    assert(
        config:has(
            '<a href="#config.Config.Settings.apply" title="apply">apply</a></li>'
            .. '<li class="nuppdoc-outline-function">'
            .. '<a href="#config.Config.Settings.reset" title="reset">reset</a>'
        ),
        config
    )
    assert(
        module:has(
            '<li class="nuppdoc-outline-section"><details open><summary>'
            .. '<a href="#functions" title="Functions">Functions</a></summary><ol>'
            .. '<li class="nuppdoc-outline-function">'
            .. '<a href="#math.add" title="add">add</a>'
        ),
        module
    )
    assert(module:has("id=\"nuppdoc-outline\" aria-label=\"On this page\""), module)
    local outline = assert(OUTLINEPATTERN:find(module)?.:get(1))
    assert(outline:index("href=\"#functions\"") < outline:index("href=\"#types\""), outline)
    local moduleMarkdown = readFile(dir .. "/site/modules/math.md")
    local markdownFunctionsAt = assert(moduleMarkdown:index("\n## Functions\n"))
    local markdownTypesAt = assert(moduleMarkdown:index("\n## Types\n", markdownFunctionsAt))
    assert(moduleMarkdown:index("\n### `add`", markdownFunctionsAt) < markdownTypesAt, moduleMarkdown)
    assert(moduleMarkdown:index("\n### `Point`", markdownTypesAt), moduleMarkdown)
    assert(not moduleMarkdown:has("\n## Records\n"), moduleMarkdown)
    assert(not moduleMarkdown:has("\n## Variables\n"), moduleMarkdown)
    assert(module:has("Functions"), module)
    assert(module:has("Types"), module)
    assert(module:has("nuppdoc-kind-badge"), module)
    assert(module:has("Previous"), module)

    -- a configured page whose path is a module's route is that module's
    -- overview: prose above the generated API rather than a second page beside it
    assert(module:has("<h1 id=\"math\"><code>math</code>"), module)
    assert(module:has("Hand-written prose above the generated API."), module)
    assert(module:has("<h2 id=\"where-to-start\">Where to start"), module)
    -- it is ordinary page markdown, so both kinds of link still resolve
    assert(module:has('<a href="../../modules/math/index.html#math.add">' .. "<code>math.add</code></a>"), module)
    assert(module:has("<a href=\"../../guide/index.html\">guide</a>"), module)
    -- a link that names the file it points at is titled by the page it reaches,
    -- so prose never sends the reader to a filename
    assert(module:has("<a href=\"../../guide/index.html\">Guide</a>"), module)
    -- the prose comes before the generated contents, and its headings are in the
    -- outline above them
    assert(module:index("Where to start") < module:index("nuppdoc-overview"), "the overview must open the page")
    assert(module:has("<a href=\"#where-to-start\" title=\"Where to start\">"), module)
    -- and there is one page at that route, not two
    assert(not io.open(dir .. "/site/modules/math/index.html/index.html"))
    local homePage = readFile(dir .. "/site/index.html")
    assert(not homePage:has(">Arithmetic</a>"), "the overview was also listed as a standalone page")
    assert(readFile(dir .. "/site/modules/math/llms.txt"):has("Hand-written prose above the generated API."))
    local nestedModule = readFile(dir .. "/site/modules/engine/render/index.html")
    assert(nestedModule:has("class=\"nuppdoc-module-branch\""), nestedModule)
    assert(nestedModule:has("<code>render</code>"), nestedModule)
    assert(
        nestedModule:has(
            '<details open><summary class="nuppdoc-module-branch-link">'
            .. '<a href="../../../modules/engine/index.html" aria-label="engine">'
            .. "<code>engine</code></a></summary>"
        ),
        nestedModule
    )
    assert(not nestedModule:has("nuppdoc-module-overview"), "the module tree still renders an overview entry")
    local branchModule = readFile(dir .. "/site/modules/engine/index.html")
    assert(
        branchModule:has(
            '<details open><summary class="nuppdoc-module-branch-link">'
            .. '<a aria-current="page" href="../../modules/engine/index.html"'
        ),
        branchModule
    )

    -- The Markdown overview links directly to each child module.
    assert(branchModule:has("href=\"../../modules/engine/audio/index.html\""), branchModule)
    assert(branchModule:has("href=\"../../modules/engine/render/index.html\""), branchModule)
    assert(branchModule:has("href=\"../../modules/engine/gpu/index.html\""), branchModule)
    assert(branchModule:has("<a href=\"#overview\" title=\"Overview\">"), branchModule)

    local namespace = readFile(dir .. "/site/modules/engine/gpu/index.html")
    assert(namespace:has("<h1 id=\"engine.gpu\"><code>engine.gpu</code>"), namespace)
    assert(namespace:has("Nothing is required by this name itself"), namespace)
    assert(namespace:has("href=\"../../../modules/engine/gpu/vulkan/index.html\""), namespace)
    -- it holds no declarations, and nothing ever suggested it would
    assert(not namespace:has("No public declarations"), namespace)
    assert(not namespace:has("Module contents"), namespace)
    -- and no page gets a redirect stub from a former URL
    local stub = io.open(dir .. "/site/modules/engine/gpu.html")
    if stub then
        stub:close()
    end
    assert(not stub, "a namespace was given a legacy redirect")

    -- a function that hands back an instance is a function, whatever it is named
    assert(not branchModule:has("<h3>Constructors</h3>"), branchModule)
    assert(branchModule:has("<strong>functions</strong>"), branchModule)
    assert(branchModule:has("<a href=\"#engine.newEngine\"><code>newEngine</code></a>"), branchModule)
    assert(branchModule:has("<a href=\"#engine.boot\"><code>boot</code></a>"), branchModule)

    -- a markdown link whose target names a module, a declaration, or a member is
    -- resolved to whatever documents it, so a reference is written as the name
    assert(branchModule:has("<a href=\"../../modules/engine/audio/index.html\">audio</a>"), branchModule)
    assert(
        branchModule:has(
            '<a href="../../modules/engine/index.html#engine.Engine">' .. "<code>engine.Engine</code></a>"
        ),
        branchModule
    )
    assert(
        branchModule:has(
            '<a href="../../modules/engine/index.html#engine.Engine.running">'
            .. "<code>engine.Engine.running</code></a>"
        ),
        branchModule
    )
    -- a name nothing documents still renders, rather than becoming an empty link
    assert(branchModule:has("never <code>nothing.at.all</code>"), branchModule)
    assert(guide:has('<a href="../modules/math/index.html#math.add">' .. "<code>math.add</code></a>"), guide)
    assert(guide:has("<a href=\"../modules/engine/index.html\">the engine</a>"), guide)
    -- a reference inside a code span is a page showing the syntax, not using it
    assert(guide:has("<code>[](math.add)</code>"), guide)

    -- a fence longer than the ones it holds keeps them, so a page can show a fenced
    -- block and an embed directive without either being acted on
    assert(guide:has("```nupp\nlocal x = 1\n```\n&lt;&lt;&lt; @docs/snippet.abnf"), guide)
    assert(not guide:has("literal&quot; / other"), "an embed directive inside a fence was expanded")
    -- and everything after the fence is still on the page
    assert(guide:has("id=\"after-the-fence\""), "the four-backtick fence swallowed the rest of the page")

    assert(readFile(dir .. "/site/modules/math/llms.txt"):has("# `math`"))
    local engineMarkdown = readFile(dir .. "/site/modules/engine/llms.txt")
    assert(engineMarkdown:has("**submodules**"), engineMarkdown)
    assert(engineMarkdown:has("[`gpu`](../../modules/engine/gpu/index.html)"), engineMarkdown)
    assert(readFile(dir .. "/site/modules/engine/gpu/llms.txt"):has("# `engine.gpu`"))
    -- The downloadable Markdown retains the same navigable references as the site.
    assert(engineMarkdown:has("[`engine.Engine`](../../modules/engine/index.html#engine.Engine)"), engineMarkdown)
    assert(engineMarkdown:has("[audio](../../modules/engine/audio/index.html)"), engineMarkdown)
    assert(readFile(dir .. "/site/llms.txt"):has("Complete documentation"))
    assert(readFile(dir .. "/site/llms-full.txt"):has("Guide"))
    local search = readFile(dir .. "/site/assets/search-index.js")
    assert(search:has("Guide › Checked workflows"), search)
    assert(search:has("Human-readable setup instructions"), search)
    assert(search:has("API › add"), search)
    assert(search:has("API › Point.x"), search)
    local script = readFile(dir .. "/site/assets/site.js")
    assert(script:has("Search pages, headings, functions, and types."), script)
    assert(script:has("event.key.toLowerCase() === \"k\""), script)
    assert(script:has("sidebar?.querySelector('a[aria-current=\"page\"]')"), script)
    assert(script:has("sidebar.scrollTop +="), script)
    assert(script:has("outlinePanel?.querySelectorAll(\"details\")"), script)
    assert(script:has("const mobileNavHistoryKey = \"nuppMobileNavOpen\""), script)
    assert(script:has("history.pushState("), script)
    assert(script:has("addEventListener(\"popstate\""), script)
    local css = readFile(dir .. "/site/assets/style.css")
    -- theme.css is a plain, hand-editable stylesheet now (see
    -- nupp.tools.doc.assets), so these check for the rules themselves rather
    -- than for one exact whitespace style: `compact` collapses the incidental
    -- spacing a formatter adds around punctuation, leaving selectors, properties,
    -- and values comparable to the minified strings below either way.
    local compact = SPACESPATTERN:replace(COMPACTPATTERN:replace(css, "${1}"), " ")
    assert(compact:has("is-mobile-nav-open"), css)
    assert(compact:has("--nuppdoc-hero-glow-color"), css)
    assert(compact:has("color-mix(in srgb,var(--nuppdoc-hero-glow-color)"), css)
    assert(compact:has("nuppdoc-code-tab-input:checked"), css)
    assert(compact:has("nuppdoc-admonition-warning"), css)
    assert(compact:has("@media print"), css)
    assert(compact:has("--example-project-accent:#315f58"), css)
    assert(compact:has("clip-path:circle(50% at 50% 50%)"), css)
    assert(compact:has("filter:drop-shadow"), css)
    assert(compact:has("nuppdoc-mobile-outline-toggle"), css)
    assert(compact:has("is-mobile-outline-open"), css)
    assert(compact:has("html{font-size:16px}"), "the root defines the prose size")
    local contentRules, explicitSize = 0, false
    for declarationsmatch in DECLARATIONSPATTERN:each(compact) do
        local declarations = declarationsmatch:get(1)
        contentRules = contentRules + 1
        if declarations:has("font-size:") then
            assert(declarations:has("font-size:1rem"), "prose uses the root font size")
            explicitSize = true
        end
    end
    assert(contentRules > 0 and explicitSize, "the content size was checked")
    -- one mechanism clears the sticky header; two would stack into twice the gap
    assert(SCROLLMARGINPATTERN:test(compact), css)
    assert(not compact:has("scroll-padding-top"), css)
    -- The spaces around that `+` are load-bearing: `calc(a+b)` is not valid CSS.
    -- `compact` closes up the one before the operator and leaves the one after it,
    -- so it cannot say whether the declaration a browser receives is well formed,
    -- and the source is what answers that.
    assert(css:has("calc(var(--nuppdoc-header-height) + 1.4rem)"), css)

    -- The site is pre-release, so a module page leaves no stub at a former URL.
    local legacy = io.open(dir .. "/site/modules/math.html", "rb")
    if legacy then
        legacy:close()
    end
    assert(not legacy, "a module was given a redirect stub")
    os.execute("rm -rf '" .. dir .. "'")
end

-- A generated page heads each declaration with its name and then the one word that
-- says what it is. The word is a badge beside the name, the way a module page renders
-- one, rather than trailing italics: italics are part of the heading's text, and the
-- outline and the search index beside the page were listing every declaration as its
-- name followed by its kind.
function M.headingKindsRenderAsBadgesAndStayOutOfTheOutline()
    local html = require("nupp.tools.doc.html")

    local rendered = html.markdownHtml("### `string.format` _function_", {})
    assert(rendered:has("<span class=\"nuppdoc-kind-badge nuppdoc-kind-function\">function</span>"), rendered)
    assert(not rendered:has("<em>"), "the kind rendered as emphasis inside the heading")
    -- The slug still carries the kind: a generated page anchors its declarations by the
    -- name alone already, and the two would collide.
    assert(rendered:has("id=\"stringformat-function\""), rendered)
    assert(rendered:has("aria-label=\"Link to string.format\""), rendered)

    local outline = html.markdownOutline("### `string.format` _function_")
    assert(#outline == 1, "one heading")
    assert(outline[1].name == "string.format", outline[1].name)
    assert(outline[1].path == "stringformat-function", outline[1].path)

    -- A comptime kind is two words, and a badge is what a member heading gets too.
    local comptime = html.markdownHtml("#### `sizeof` _comptime function_", {})
    assert(comptime:has("nuppdoc-kind-comptime-function"), comptime)
    assert(comptime:has(">comptime</span>"), comptime)

    -- Nothing else loses its emphasis. A heading has to name a declaration in code
    -- before its trailing emphasis reads as a kind at all.
    local prose = html.markdownHtml("## Why _this_ matters", {})
    assert(prose:has("<em>this</em>"), prose)
    local trailing = html.markdownHtml("## Reading the output _carefully_", {})
    assert(trailing:has("<em>carefully</em>"), trailing)
    assert(html.markdownOutline("## Why _this_ matters")[1].name == "Why this matters")
end

-- Markdown is CommonMark, rendered by the VM's provider. These are the cases the
-- pattern-based renderer before it got wrong, so they are the ones worth pinning.
function M.markdownIsRenderedAsCommonMark()
    local html = require("nupp.tools.doc.html")
    local cases = {
        {"**a *nested* b**", "<strong>a <em>nested</em> b</strong>"},
        {"a \\*escaped\\* b", "a *escaped* b"},
        {"[l](http://x.com/a(b))", '<a href="http://x.com/a(b)">l</a>'},
        {"a * b * c * d", "a * b * c * d"},
        {"use `a * b` here", "<code>a * b</code>"},
    }
    for _, case in ipairs(cases) do
        local out = html.markdownHtml(case[1], {})
        assert(out:has(case[2]), ("%s\n  want: %s\n  got:  %s"):format(case[1], case[2], out))
    end
    -- Every block wraps the same way whether or not the source ended in a blank
    -- line; a table cell full of summaries depends on it.
    assert(html.markdownHtml("one\n\ntwo", {}):has("<p>two</p>"))
    -- A Windows checkout presents Markdown with CRLF endings. Fences and the
    -- following block must survive the same parser path as an LF-only page.
    local windows = html.markdownHtml("## Try Nupp\r\n\r\n```lua\r\nprint(1)\r\n```\r\n\r\nafter", {})
    assert(windows:has("data-lang=\"lua\""), windows)
    assert(windows:has("<p>after</p>"), windows)
    -- A summary is a sentence, so the one paragraph around it goes.
    assert(html.inlineHtml("a **bold** one") == "a <strong>bold</strong> one")

    local entities = html.markdownHtml("&#x20AC; &copy;", {})
    assert(entities:has("€ ©"), entities)

    local asciiReference = html.markdownHtml("[label][TAG]\n\n[tag]: /ascii", {})
    assert(asciiReference:has("href=\"/ascii\""), asciiReference)
    local exactUnicode = html.markdownHtml("[label][CAFÉ]\n\n[CAFÉ]: /exact", {})
    assert(exactUnicode:has("href=\"/exact\""), exactUnicode)
    -- CommonMark folds case in reference labels, Unicode letters included.
    local foldedUnicode = html.markdownHtml("[label][CAFÉ]\n\n[café]: /folded", {})
    assert(foldedUnicode:has("href=\"/folded\""), foldedUnicode)
end

-- Fenced regions are lifted out before the renderer sees them, which is what keeps
-- the fence options working: an info string is not something markdown parses.
function M.fencedBlocksKeepTheirOptions()
    local html = require("nupp.tools.doc.html")
    local labeled = html.markdownHtml("```lua [example.lua] :line-numbers=12\nprint(1)\n```", {})
    assert(labeled:has("nuppdoc-labeled-code"), labeled)
    assert(labeled:has("<figcaption>example.lua</figcaption>"), labeled)
    assert(labeled:has("has-line-numbers"), labeled)
    assert(labeled:has("<span>12</span>"), labeled)

    local group = html.markdownHtml(
        table.concat(
            {
                "::: code-group",
                "",
                "```lua [one]",
                "print(1)",
                "```",
                "",
                "```sh [two]",
                "echo",
                "```",
                "",
                "```text",
                "uncaptioned",
                "```",
                "",
                ":::",
                "",
                "after",
            },
            "\n"
        ),
        {}
    )
    assert(group:has("nuppdoc-code-group"), group)
    assert(group:has(">one</label>"), group)
    assert(group:has(">two</label>"), group)
    -- a fence without a caption still tabs, under its language
    assert(group:has(">text</label>"), group)
    assert(group:has("uncaptioned"), group)
    local panels = group:count("nuppdoc-code-panel")
    assert(panels == 3, "every fence in the group renders: " .. group)
    -- and the prose on the far side of the block is still prose
    assert(group:has("<p>after</p>"), group)

    local tilde = html.markdownHtml("~~~lua [tilde.lua] :line-numbers=7\nprint(7)\n~~~", {})
    assert(tilde:has("<figcaption>tilde.lua</figcaption>"), tilde)
    assert(tilde:has("<span>7</span>"), tilde)

    local nearMiss = html.markdownHtml("```lua :line-numbers-extra\nprint(1)\n```", {})
    assert(not nearMiss:has("has-line-numbers"), nearMiss)
    local missingStart = html.markdownHtml("```lua :line-numbers=\nprint(1)\n```", {})
    assert(not missingStart:has("has-line-numbers"), missingStart)
    local invalidStart = html.markdownHtml("```lua :line-numbers=first\nprint(1)\n```", {})
    assert(not invalidStart:has("has-line-numbers"), invalidStart)
    local laterOption = html.markdownHtml("```lua [] [good.lua] :line-numbers-extra :line-numbers=9\nprint(1)\n```", {})
    assert(laterOption:has("<figcaption>good.lua</figcaption>"), laterOption)
    assert(laterOption:has("<span>9</span>"), laterOption)
end

-- The tab inputs live in their own row, so the panel is no longer its input's
-- next sibling; the theme has to pair each panel with the input at the same
-- position, or a tabbed group renders its tabs above nothing at all.
function M.themePairsCodeGroupPanelsWithTheirTabs()
    local doc = require("nupp.tools.doc")
    assert(
        doc.theme:has(
            ".nuppdoc-code-group:has(.nuppdoc-code-tabs>input:nth-of-type(1):checked)"
            .. " .nuppdoc-code-panel:nth-of-type(1)"
        ),
        "panels are not re-paired"
    )
    assert(
        not doc.theme:has(".nuppdoc-code-tab-input:checked+.nuppdoc-code-tab+.nuppdoc-code-panel"),
        "the stale adjacent-sibling pairing is still in the theme"
    )
end

-- Documentation Markdown remains platform-spelled in .gitattributes, so a
-- Windows checkout hands every page over with CRLF endings. The block is
-- recognized by exact `---` lines, and a stray carriage return must not cost a
-- page its route, title, order, and redirects.
function M.frontmatterSurvivesWindowsLineEndings()
    local frontmatter = require("nupp.tools.doc.frontmatter")
    local fields, body = frontmatter.parse("---\r\ntitle: Guide\r\nredirects: old/guide\r\n---\r\n\r\nBody\r\n")
    assert(fields.title == "Guide", tostring(fields.title))
    assert(fields.redirects == "old/guide", tostring(fields.redirects))
    assert(body == "Body\n", ("%q"):format(body))
end

-- The home page's feature cards come through the same endings and keep their fence
-- language.
function M.homeFeatureFencesSurviveWindowsLineEndings()
    local parsed = require(
        "nupp.tools.doc.home"
    ).features(
        table.concat(
            {
                "## Portable",
                "",
                "The checkout decides its line endings.",
                "",
                "```nupp",
                "local answer: number = 42",
                "```",
            },
            "\r\n"
        )
    )
    assert(#parsed == 1)
    assert(parsed[1].codeLanguage == "nupp", parsed[1].codeLanguage)
    assert(parsed[1].code == "local answer: number = 42", parsed[1].code)
end

-- CommonMark has no `:::` containers. The container is lifted out, while its body
-- goes through the same renderer as the surrounding page.
function M.aDeepDiveAdmonitionRendersCollapsed()
    local html = require("nupp.tools.doc.html")
    local out = html.markdownHtml("::: deepdive\nBecause **of this**.\n:::", {})
    assert(out:has("<details class=\"nuppdoc-admonition nuppdoc-admonition-deepdive\">"), out)
    assert(out:has("<summary class=\"nuppdoc-admonition-title\">Dive deeper</summary>"), out)
    assert(not out:has("<details open"), "a deep dive must arrive collapsed")
    assert(out:has("<strong>of this</strong>"), out)

    -- The other kinds keep their always-open aside.
    local note = html.markdownHtml("::: note\nSeen.\n:::", {})
    assert(note:has("<aside class="), note)
    assert(not note:has("<details"), note)

    local seeAlso = html.markdownHtml("::: seealso\nElsewhere.\n:::", {})
    assert(seeAlso:has("<aside class=\"nuppdoc-admonition nuppdoc-admonition-seealso\""), seeAlso)
    assert(seeAlso:has(">See also</p>"), seeAlso)

    local titled = html.markdownHtml("::: deepdive Why the floor is a file name\nBecause.\n:::", {})
    assert(titled:has(">Why the floor is a file name</summary>"), titled)
end

function M.admonitionsKeepTheirMarkdown()
    local html = require("nupp.tools.doc.html")
    local out = html.markdownHtml(
        table.concat(
            {
                "::: warning Check this <title>",
                "Use **strong text**, [a link](https://example.com), and a list:",
                "",
                "- first",
                "- second",
                ":::",
                "",
                "after",
            },
            "\n"
        ),
        {}
    )
    assert(out:has("class=\"nuppdoc-admonition nuppdoc-admonition-warning\""), out)
    assert(out:has("aria-label=\"Check this &lt;title&gt;\""), out)
    assert(out:has("<strong>strong text</strong>"), out)
    assert(out:has("<a href=\"https://example.com\">a link</a>"), out)
    assert(out:has("<li>first</li>"), out)
    assert(out:has("<p>after</p>"), out)

    local default = html.markdownHtml("::: tip\nUseful.\n:::", {})
    assert(default:has(">Tip</p>"), default)

    local nested = html.markdownHtml(
        table.concat(
            {"::: note", "Outside.", "", "::: tip", "Inside.", ":::", "", "```text", ":::", "```", ":::",},
            "\n"
        ),
        {}
    )
    assert(nested:has("nuppdoc-admonition-note"), nested)
    assert(nested:has("nuppdoc-admonition-tip"), nested)
    assert(nested:has("nuppdoc-code-block"), nested)
    assert(nested:has(":::<"), nested)
end

-- The id is Nupp's slug rather than the renderer's, and each heading keeps the
-- anchor the stylesheet draws.
function M.outlinesFollowExplicitHeadingAnchors()
    local html = require("nupp.tools.doc.html")
    local source = [[<a id="old-name"></a>
<a id="stable-name"></a>

## New name

## New name

<a id="unrelated"></a>
Body text ends the pending anchor.

## Plain

```nupp
-- ## Not a heading
```

## Last
]]
    local outline = html.markdownOutline(source)
    local rendered = html.markdownHtml(source, {}, 0)
    local expected = {"stable-name", "new-name", "plain", "last"}
    assert(#outline == #expected)
    for index, id in ipairs(expected) do
        assert(outline[index].path == id, outline[index].path)
        assert(rendered:has('id="' .. id .. '"'), rendered)
    end
    assert(rendered:has("id=\"old-name\""), "historical anchors stay available")
end

function M.headingsKeepTheirAnchors()
    local html = require("nupp.tools.doc.html")
    local out = html.markdownHtml("# One `two`\n\nbody", {})
    assert(out:has("id=\"one-two\""), out)
    assert(out:has("class=\"nuppdoc-header-anchor\""), out)
    assert(out:has("<h2 "), out) -- shifted by one by default
    assert(html.markdownHtml("# One", {}, 0):has("<h1 "))
end

-- The diagnostic index is generated from the compiler's own table, so it holds a
-- section for exactly the codes `nupp explain` can answer for and no manifest
-- lists them.
function M.diagnosticIndexCoversEveryDocumentedCode()
    local diagnostics = require("nupp.tools.doc.diagnostics")
    local explain = require("nupp.tools.explain")

    assert(diagnostics.page(nil) == nil)

    local page = assert(diagnostics.page({path = "diagnostics"}))
    assert(page.path == "diagnostics")
    assert(page.title == "Diagnostic index")

    local codes = explain.documented()
    assert(#codes > 0)
    local sections = 0
    for eachmatch in NUPPPATTERN:each(page.markdown) do
        sections = sections + 1
    end
    assert(sections == #codes, sections .. " sections for " .. #codes .. " codes")
    for _, code in ipairs(codes) do
        assert(page.markdown:has("#### " .. code .. "\n"), "no section for " .. code)
    end
end

-- A code with an example pair shows the program that reports it before the rule and
-- the correction after it, as highlighted text rather than an editor: an index is
-- searched, and text inside an editor frame is not findable.
function M.diagnosticSectionsShowBothProgramsAsText()
    local diagnostics = require("nupp.tools.doc.diagnostics")
    local page = assert(diagnostics.page({path = "diagnostics"}, {["docs/reference/lints.md"] = true}))

    local at = assert(page.markdown:index("#### NUPP2107\n"))
    local body = page.markdown:sub(at, (page.markdown:index("\n#### ", at + 5)))
    local reported = assert(body:index("```nupp [Reported]"))
    local accepted = assert(body:index("```nupp [Accepted]"))
    assert(reported < accepted)
    assert(body:has("`exhaustiveness` lint"), body)
    assert(body:has("](docs/reference/lints.md#exhaustiveness)"), body)
end

-- Every link the page writes has somewhere to land: a related code that has no
-- section is named rather than anchored, and so is a reference the site does not
-- publish.
function M.diagnosticIndexOnlyLinksWhatExists()
    local diagnostics = require("nupp.tools.doc.diagnostics")
    local page = assert(diagnostics.page({path = "diagnostics"}))

    assert(not page.markdown:has("](docs/"), "linked an unpublished page")
    local anchors = {}
    for codematch4 in CODEPATTERN4:each(page.markdown) do
        local code = codematch4:get(1)
        anchors["#" .. code:lower()] = true
    end
    local seen = 0
    for targetmatch in TARGETPATTERN:each(page.markdown) do
        local target = targetmatch:get(1)
        assert(anchors[target], "link to missing section " .. target)
        seen = seen + 1
    end
    assert(seen > 0, "no related code was linked at all")
end

-- The standard library page is generated from the declarations the checker itself
-- loads, so it holds a section for every library the compiler carries without a
-- manifest naming one of them.
function M.annotationsUseTheRegistryAndTheCommonDeclarationModel()
    local annotationapi = require("nupp.tools.doc.annotationapi")
    local registry = require("nupp.compiler.annotations").new()
    local stdlib = require("nupp.tools.doc.stdlib")
    local json = require("testjson")
    local items, count = {}, 0
    local declarations = annotationapi.items()
    for _, item in ipairs(declarations) do
        items[item.name] = item
        assert(item.kind == "annotation", item.name)
    end
    for name, definition in pairs(registry.byname) do
        local item = assert(items["@" .. name], name)
        assert(item.annotation.arguments == definition.arguments, name)
        assert(table.concat(item.annotation.targets, ",") == table.concat(definition.targets, ","), name)
        assert(definition.docsPath == "docs/api.md#" .. item.path, name)
        count = count + 1
    end
    assert(#declarations == count + 2, "only the real registry and two file directives are published")
    assert(items["@!internal"].annotation.fileDirective and items["@!nofmt"].annotation.fileDirective)
    assert(not registry:get("internal") and not registry:get("nofmt"), "file directives reserved user annotation names")
    assert(items["@cli"].annotation.singleValue == "name")
    local members = {}
    for _, member in ipairs(items["@cli"].members) do
        members[member.name] = member
    end
    assert(members.complete.type == "type?" and members.complete.annotationMember.reference)
    assert(members.name.type == "string | nil" and members.name.annotationMember.optional)
    assert(items["@syntax"].members[1].name == "value" and items["@syntax"].members[1].type == "string")
    assert(require("nupp.tools.doc.api").displaySignature(items["@aot"]) == "@aot(...)")
    assert(not items["@syntax"].members[1].annotationMember.optional)
    local page = assert(stdlib.page({}))
    assert(#page.navigation.annotations == #declarations)
    assert(page.markdown:has("<a id=\"annotation-aot\"></a>"))
    assert(page.markdown:has("## Annotations"))
    assert(page.markdown:has("### `@aot` _annotation_"))
    assert(page.markdown:has("#### Values"))
    assert(not page.markdown:has("@aot ..."), "annotation schemas were printed as record members")
    assert(
        page.markdown:has("required whole-function ahead-of-time compilation contract"),
        "the AOT contract prose was lost"
    )
    local model = json.decode(doc.json({}, declarations))
    assert(#model.annotations == #declarations)
    assert(model.annotations[1].annotation.fileDirective)
    assert(doc.markdown({}, nil, nil, nil, declarations):has("## `@aot` _annotation_"))
    local rendered = require("nupp.tools.doc.html").markdownHtml(page.markdown, {})
    assert(rendered:has("nuppdoc-kind-annotation\">Annotation</span>"), rendered)
    local matchingIds = rendered:count("id=\"annotation-annotation\"")
    assert(matchingIds == 1, "the canonical annotation anchor collides with its heading")
    assert(rendered:has("id=\"annotation-aot\""), "a distinct explicit declaration anchor was removed")
end

function M.userAnnotationDefinitionsHaveTheSameDeclarationKind()
    local module, errors = doc.extract(
        table.concat(
            {
                "module metadata",
                "--- Retries a request.",
                '@annotation(targets = {"function"})',
                "record retry",
                "    @annotationvalue",
                "    attempts: integer",
                "end",
                "@nosuspend",
                "function metadata.run(): nil end",
                "export = metadata",
            },
            "\n"
        ),
        "metadata.nupp",
        "metadata"
    )
    assert(module and #errors == 0, errors and errors[1] and errors[1].msg)
    local definition, run
    for _, item in ipairs(module.items) do
        if item.name == "retry" then
            definition = item
        end
        if item.name == "run" then
            run = item
        end
    end
    assert(definition and definition.kind == "annotation")
    assert(definition.annotation.targets[1] == "function")
    assert(definition.annotation.singleValue == "attempts")
    assert(run and run.kind == "function", "an application became a definition")
    assert(doc.markdown({module}):has("`retry` _annotation_"))
end

function M.exportedTablesUseCanonicalPublicNamesInEveryOutput()
    local examples = {{path = "src/io/cli.nupp", name = "io.cli", member = "application", hidden = "cliModule."},}
    for _, example in ipairs(examples) do
        local source = readFile(HERE .. "/../" .. example.path)
        local module, errors = doc.extract(source, example.path, example.name)
        assert(module and #errors == 0, errors and errors[1] and errors[1].msg)
        local found
        for _, item in ipairs(module.items) do
            if item.name == example.member then
                found = item
            end
            assert(not item.name:has(example.hidden), item.name)
        end
        assert(found, example.name .. "." .. example.member)
        assert(found.path == example.name .. "." .. example.member, found.path)
        local markdown = doc.markdown({module})
        assert(markdown:has('<a id="' .. found.path .. '"></a>'))
        assert(found.signature:has("function " .. found.path), found.signature)
        assert(not markdown:has("cliModule."), "a private export alias leaked")
    end
end

function M.annotationReferencePointersUseGeneratedItemsAndProse()
    local reference = require("nupp.tools.reference")
    local annotationapi = require("nupp.tools.doc.annotationapi")
    for _, item in ipairs(annotationapi.items()) do
        local pointer = "docs/api.md#" .. item.path
        local sections = reference.pointerSections(pointer)
        assert(#sections == 1 and sections[1].section.title == item.name, pointer)
        assert(sections[1].section.body:has(item.doc.text), pointer)
    end
    assert(
        #reference.pointerSections("docs/reference/annotations.md#aot", HERE .. "/..") == 0,
        "the removed reference route remains an alias"
    )
end

function M.generatedDeriveExampleUsesThePublicProvider()
    local annotationapi = require("nupp.tools.doc.annotationapi")
    local parser = require("nupp.compiler.syntax.parser")
    local check = require("helpers.fragment")
    local env = require("nupp.compiler.project.env").new(HERE .. "/..")
    local example
    for _, item in ipairs(annotationapi.items()) do
        if item.name == "@derive" then
            example = CODEPATTERN2:find(item.doc.text)?.:get(1)
        end
    end
    assert(example, "the generated derive reference has no runnable example")
    local filename = "derive_documentation.nupp"
    local parsed = parser.parse(
        example .. "\nlocal point: types.Debug = Point(x = 1, y = 2)\nreturn point:debug()\n",
        filename
    )
    assert(#parsed.errors == 0, parsed.errors[1] and parsed.errors[1].msg)
    local diagnostics = check.check(parsed, filename, env)
    for _, diagnostic in ipairs(diagnostics) do
        assert(
            diagnostic.severity == "warning" or diagnostic.severity == "note",
            diagnostic.code .. ": " .. diagnostic.msg
        )
    end
end

function M.stdlibIndexHoldsTheLibrariesTheCompilerDeclares()
    local stdlib = require("nupp.tools.doc.stdlib")

    assert(stdlib.page(nil) == nil)

    local page = assert(stdlib.page({path = "luajit"}))
    assert(page.path == "luajit")
    assert(page.title == "API reference")
    local sections = {"Functions", "Globals", "Annotations"}
    for _, section in ipairs(sections) do
        assert(page.markdown:has("\n## " .. section .. "\n"), "no section for " .. section)
    end
    assert(page.markdown:has("**modules**"), "no modules overview")
    assert(not page.markdown:has("<abbr"), "main API overview still includes kind badges")
    assert(
        assert(page.markdown:index("**functions**")) < assert(page.markdown:index("**modules**")),
        "functions must precede modules in the main API overview"
    )
    -- Library declarations live on their module page; this page retains index links.
    assert(page.markdown:has("[`string`](../modules/string/index.html)"))
    assert(not page.markdown:has("### `string.format`"), "library documentation duplicated in its index")
    local libraries = {}
    for _, module in ipairs(page.modules) do
        libraries[module.name] = module
    end
    assert(libraries.string.items[1] and libraries.string.path == nil, "no real virtual library module")
    local format
    for _, item in ipairs(libraries.string.items) do
        if item.name == "format" then
            format = item
        end
    end
    assert(format and format.kind == "function" and format.params[1].name == "fmt")
    assert(format.signature:has("@nosuspend function<Format is string>"))
    assert(format.doc.text ~= "" and format.returns[1].type == "string")
    local rendered = doc.markdown({libraries.string})
    assert(
        rendered:has(require("nupp.tools.doc.api").displaySignature(format)) and rendered:has(format.doc.text),
        "the module page lost the builtin signature or documentation"
    )
    assert(page.markdown:has("### `print`"), "no ambient global")
    local functions = assert(FUNCTIONSPATTERN:find(page.markdown)?.:get(1))
    local globalsSection = assert(GLOBALSSECTIONPATTERN:find(page.markdown)?.:get(1))
    assert(functions:has("### `print`") and not functions:has("### `_G`"))
    assert(functions:has("### `assert`"), "a callable global is missing from functions")
    assert(globalsSection:has("### `_G`") and globalsSection:has("### `_VERSION`"))
    assert(not globalsSection:has("### `print`"))
    assert(not globalsSection:has("### `assert`"))
    local globals = {}
    for _, item in ipairs(page.globalItems) do
        globals[item.name] = item
    end
    local api = require("nupp.tools.doc.api")
    assert(api.displaySignature(globals.dofile) == "function(path: string?): any")
    assert(not globals.dofile.readOnly, "a mutable global was marked read-only")
    assert(globals.ipairs.readOnly, "the const global lost its read-only status")
    assert(api.displaySignature(globals.ipairs):has("@nosuspend function"))
    assert(page.markdown:has("**Read-only binding.**"), "the Markdown reference lost the const restriction")
    assert(not page.markdown:has("### `io.File`"), "file type leaked into the root index")
    -- A global's anchor is the name a program writes, never the file declaring it.
    assert(page.markdown:has("<a id=\"print\"></a>"), "print anchored as a member")
    assert(not page.markdown:has("<a id=\"globals."), "anchored a global to its file")
    -- What the prelude declares for the compiler rather than a program stays off the
    -- page: `nupp` has module pages of its own, and the aliases behind
    -- `string.format`'s parameter pack are private vocabulary.
    assert(not page.markdown:has("### `__Nupp"), "documented private vocabulary")
    assert(not page.markdown:has("<a id=\"__Nupp"), "anchored private vocabulary")
    assert(not page.markdown:has("\n## `nupp`"), "documented the nupp namespace")
    assert(not page.markdown:has("### `nupp."), "documented a nupp declaration")
end

function M.callableTypesExposeCallsWithoutTheReceiver()
    local extract = require("nupp.tools.doc.extract")
    assert(extract.callSignature("function<A...>(self, A...): A...") == "function<A...>(A...): A...")
    assert(
        extract.callSignature(
            "function(self: function(number): number, value: string): string"
        ) == "function(value: string): string"
    )
    assert(
        extract.callSignature(
            "function(self): number & function(self, upper: number): number"
        ) == "function(): number & function(upper: number): number"
    )
    local page = assert(require("nupp.tools.doc.stdlib").page({path = "api"}))
    local overview = assert(OVERVIEWPATTERN3:find(page.markdown)?.:get(1))
    assert(overview:index("[`assert`]") < overview:index("[`collectgarbage`]"), overview)
    for _, item in ipairs(page.globalItems) do
        if item.name == "assert" then
            assert(item.kind == "function", item.kind)
            assert(item.signature == "function<A...>(A...): A...", item.signature)
            return
        end
    end
    error("callable assert is missing")
end

function M.callableModuleExportsShowTheirPublicCall()
    local module, errors = doc.extract(
        [=[
module counter
local api = {}
export = setmetatable(api, {
    __call = function(self: any, value: number): number
        return value
    end,
})
]=],
        "src/counter.nupp",
        "counter"
    )
    assert(module, errors and errors[1] and errors[1].msg)
    local markdown = doc.markdown({module})
    assert(markdown:has("### `counter` _function_"), markdown)
    assert(markdown:has("function(value: number): number"), markdown)
    assert(not markdown:has("self: any"), markdown)

    module.name = "parent.counter"
    module.items[1].path = "parent.counter"
    local parent = {name = "parent", text = "", items = {}}
    local stdlib = require("nupp.tools.doc.stdlib")
    stdlib.merge({parent, module}, assert(stdlib.page({path = "api"})))
    assert(parent.items[1] and parent.items[1].name == "counter", "parent is missing the callable module")
end

function M.builtinMethodDescriptorsFoldIntoTheirCanonicalPublicType()
    local stdlib = require("nupp.tools.doc.stdlib")
    local module = assert(
        doc.extract(
            [[
--- @namespace io
module fixture.io
export type File = io.File
export interface FileMethods
    reader: function(self: io.File): any
    writer: function(self: io.File): any
end
export interface OtherMethods is Named
    method: function(self: OtherMethods): nil
end
]],
            "src/file.nupp",
            "io"
        )
    )
    local page = assert(stdlib.page({path = "api"}))
    stdlib.merge({module}, page)
    stdlib.merge({module}, page)
    local file, other
    local declarations = 0
    for _, item in ipairs(module.items) do
        if item.path == "io.File" then
            file = item
            declarations = declarations + 1
        elseif item.path == "io.OtherMethods" then
            other = item
        end
        assert(item.path ~= "io.FileMethods", "the implementation descriptor must remain hidden")
    end
    assert(declarations == 1 and file, "File must remain one merged declaration")
    assert(INTERFACEPATTERN:test(file.signature), file.signature)
    assert(not file.supertypes or #file.supertypes == 0)
    assert(other and other.supertypes[1] == "Named", "unrelated public interfaces must remain intact")
    assert(#file.members == 9, "all Lua methods and both byte views must remain")
    local members, badges = {}, 0
    for _, member in ipairs(file.members) do
        members[member.name] = member
        assert(member.path == "io.File." .. member.name, member.path)
        if member.lua then
            badges = badges + 1
        end
    end
    for _, name in ipairs({"close", "flush", "lines", "read", "seek", "setvbuf", "write"}) do
        assert(members[name] and members[name].lua, "missing Lua method or badge: " .. name)
    end
    assert(members.reader and not members.reader.lua)
    assert(members.writer and not members.writer.lua)
    assert(badges == 7, "only the seven Lua methods get Lua badges")
    local markdown = doc.markdown({module})
    local anchors = markdown:count("<a id=\"io.File\"></a>")
    assert(anchors == 1, markdown)
    assert(not markdown:has("FileMethods"), markdown)
    assert(not markdown:has("is io.File"), markdown)
    local source = readFile(HERE .. "/../src/nupp/runtime/standardio.nupp")
    local actual = assert(doc.extract(source, "src/nupp/runtime/standardio.nupp", "io"))
    local descriptor
    for _, item in ipairs(actual.items) do
        if item.path == "io.FileMethods" then
            descriptor = item
        end
    end
    assert(descriptor and #descriptor.members == 2, "the actual File methods must reach the merge")
    stdlib.merge({actual}, assert(stdlib.page({path = "api"})))
    for _, item in ipairs(actual.items) do
        assert(item.path ~= "io.FileMethods", "the actual descriptor must remain hidden")
        if item.path == "io.File" then
            assert(#item.members == 9, "the actual File must keep all Lua and byte-view methods")
        end
    end
end

function M.callableNestedModulesKeepTheirFunctionAndModuleEntries()
    local stdlib = require("nupp.tools.doc.stdlib")
    local page = assert(stdlib.page({path = "api"}))
    local modules = {{name = "math", text = "", items = {}}, {name = "math.random", text = "", items = {}},}
    stdlib.merge(modules, page)
    local random
    for _, module in ipairs(modules) do
        if module.name == "math.random" then
            random = module
        end
    end
    assert(random, "callable module is missing")
    local rendered = doc.markdown({random})
    assert(rendered:has("### `random` _function_"), rendered)
    assert(rendered:has("function(m: integer, n: integer): integer"), rendered)
    assert(page.markdown:has("[`math.random`](../modules/math/random/index.html)"), page.markdown)
end

function M.publicFunctionSignaturesDoNotExposeImplementationBindings()
    local module = assert(
        doc.extract(
            [[
module example
const implementation: function(value: string): string = function(value: string): string return value end
export = {call = implementation}
]],
            "src/example.nupp",
            "example"
        )
    )
    local item = assert(module.items[1])
    local signature = require("nupp.tools.doc.api").displaySignature(item)
    assert(signature == "function(value: string): string", signature)
    assert(not item.readOnly, "a const implementation does not make the exported field read-only")
end

function M.tableBuiltinsUseFunctionCategoriesAndLuaBadges()
    local page = assert(require("nupp.tools.doc.stdlib").page({path = "api"}))
    local library
    for _, module in ipairs(page.modules) do
        if module.name == "table" then
            library = module
        end
    end
    assert(library, "the table module is missing")
    local items = {}
    for _, item in ipairs(library.items) do
        items[item.name] = item
        if item.name ~= "Set" then
            assert(item.kind == "function", item.name .. " was grouped as a value")
        end
    end
    assert(items.Set and items.Set.kind == "record", "missing table.Set record")
    for _, name in ipairs({"insert", "move"}) do
        local item = assert(items[name], "missing table." .. name)
        assert(item.lua and item.kind == "function", "table." .. name .. " lost its Lua function badge")
        assert(item.signature:has("&"), "the overloads were lost")
    end
    assert(#items.insert.params == 3 and items.insert.params[2].name == "pos")
    assert(#items.move.params == 5 and items.move.params[5].name == "destination")
    assert(items.move.returns[1].type == "{V}" and items.move.returns[1].text == "the destination table")
    local summary = doc.markdown({library})
    assert(summary:has("**functions**"), summary)
    assert(summary:has("**types**"), summary)
    assert(not summary:has("**values**"), "table acquired a bogus Values category")
    local model = require("testjson").decode(doc.json({library}))
    local found = {}
    for _, item in ipairs(model.modules[1].items) do
        found[item.name] = item
    end
    assert(found.insert.kind == "function" and found.insert.lua)
    assert(found.move.kind == "function" and found.move.lua)
    local dir = tempProject({["src/demo.nupp"] = "module demo\nexport const ready = true\n"})
    assert(
        doc.build(dir, {include = {"src"}}, {sources = {"src"}, stdlib = {path = "api"}}, {
            format = "site",
            output = "site"
        }) == 0
    )
    local rendered = readFile(dir .. "/site/modules/table/index.html")
    assert(rendered:has("id=\"table.insert\"") and rendered:has("id=\"table.move\""))
    assert(rendered:has("id=\"table.Set\""))
    assert(not rendered:has(">Values</h3>"), "the rendered table page has a bogus Values category")
    os.execute("rm -rf '" .. dir .. "'")
end

-- Public descriptor types belong to their library pages.
function M.stdlibTypesBelongToTheirNamespaces()
    local stdlib = require("nupp.tools.doc.stdlib")
    local page = assert(stdlib.page({path = "api"}))
    assert(not page.markdown:has("\n## Reflection\n"), "retired reflection section")
    local libraries = {}
    for _, module in ipairs(page.modules) do
        libraries[module.name] = module
    end
    for _, contract in ipairs({
        {"types", "types.Layout", "types.Layout.Field"},
        {"io", "io.File"},
        {"os", "os.DateFields"},
    }) do
        local rendered = require("nupp.tools.doc").markdown({assert(libraries[contract[1]])})
        for index = 2, #contract do
            assert(rendered:has('<a id="' .. contract[index] .. '"></a>'), "missing " .. contract[index])
        end
    end
    if libraries.assert then
        local rendered = require("nupp.tools.doc").markdown({libraries.assert})
        assert(not rendered:has("id=\"assert.Assertion\""), "assertion type is internal")
    end
    for _, name in ipairs({"Layout", "LayoutField", "LuaFile", "Assertion", "DateFields"}) do
        assert(not page.symbols[name], "retired global type " .. name)
    end
end

-- A manifest that asks for the page gets it at the route it named.
function M.stdlibIndexIsWrittenWhereTheManifestAsked()
    local linkedSource = SOURCE .. table.concat(
        {
            "--- An owned handle.",
            "record Handle is own.Closeable",
            "   --- Its backing Lua stream.",
            "   file: io.File",
            "   --- Closes it.",
            "   function close(takes self): nil",
            "   end",
            "end",
        },
        "\n"
    ) .. "\n"
    local dir = tempProject({
        ["src/math.nupp"] = linkedSource,
        ["src/own.nupp"] = "--[[\nOwnership contracts.\n]]\n",
        [
            "src/nupp/compiler/prelude.d.nupp"
        ] = table.concat(
            {
                "@!internal",
                "--- A deterministic resource.",
                "interface own.Affine<const cleanup: function> end",
                "interface own.Closeable is own.Affine<self.close>",
                "   close: @nosuspend function(takes self: own.Closeable): nil",
                "end",
            },
            "\n"
        ) .. "\n",
    })
    local config = {include = {"src"}}
    assert(
        doc.build(dir, config, {sources = {"src"}, stdlib = {path = "reference/luajit"}}, {
            format = "site",
            output = "site"
        }) == 0
    )
    local page = readFile(dir .. "/site/reference/luajit/index.html")
    assert(page:has("API reference"), page:sub(1, 400))
    assert(page:has("modules/string/index.html"), "the API index lost a builtin module")
    local dofile = assert(DOFILEPATTERN:find(page)?.:get(1))
    assert(not dofile:has("keyword-local"), "dofile is not a local binding")
    assert(not dofile:has("Read-only binding"), "dofile is not declared const")
    assert(dofile:has(">Arguments<a") and dofile:has("<dl class=\"nuppdoc-api-details\">"), dofile)
    assert(dofile:has(">Returns<a"), dofile)
    assert(dofile:has("the file to run") and dofile:has("whatever the chunk returns"), dofile)
    assert(page:has("id=\"dofile-function-lua\""), "the previous heading anchor was lost")
    assert(page:has("href=\"#dofile\""), "the outline must use the explicit public anchor")
    assert(page:has("id=\"g-variable\""), "the _G heading anchor was lost")
    assert(page:has("id=\"version-variable\""), "the _VERSION heading anchor was lost")
    local ipairs = assert(IPAIRSPATTERN:find(page)?.:get(1))
    assert(ipairs:has("Read-only binding"), "ipairs lost its const restriction")
    local markdown = readFile(dir .. "/site/reference/luajit/llms.txt")
    assert(markdown:has("### `dofile`"), "the Markdown reference lost dofile")
    local stringPage = readFile(dir .. "/site/modules/string/index.html")
    local format = assert(FORMATPATTERN:find(stringPage)?.:get(1))
    assert(not format:has("keyword-local"), "string.format is not a local binding")
    assert(not format:has("Read-only binding"), "string.format is not declared read-only")
    local packagePage = readFile(dir .. "/site/modules/package/index.html")
    assert(not packagePage:has("id=\"package.loadlib\""), "host loader leaked into the reference")
    local sidebar = assert(SIDEBARPATTERN:find(page)?.text, "the page has a sidebar")
    assert(
        sidebar:has(
            "<details open><summary><a aria-current=\"page\" href=\"../../reference/luajit/index.html\">API reference</a></summary>"
        ),
        sidebar
    )
    assert(not sidebar:has(">LuaJIT</a>"), sidebar)
    assert(not sidebar:has(">LuaJIT standard library</a>"), sidebar)
    local modulePage = readFile(dir .. "/site/modules/math/index.html")
    assert(not modulePage:has("nuppdoc-code-link"), "a module signature was automatically linked")
    assert(
        modulePage:has("href=\"../../modules/own/index.html#own.Closeable\""),
        "the implements overview did not link own.Closeable"
    )

    local dir2 = tempProject({["src/math.nupp"] = SOURCE})
    assert(doc.build(dir2, config, {sources = {"src"}}, {format = "site", output = "site"}) == 0)
    assert(not io.open(dir2 .. "/site/reference/luajit/index.html", "rb"), "a manifest that asked for no page got one")
    os.execute("rm -rf '" .. dir .. "' '" .. dir2 .. "'")
end

-- A declaration file whose bindings are globals documents each shape-typed one as the
-- library it is: `strings.format` is what a reader writes, and the file the binding was
-- declared in is no part of that name. A binding carrying `@namespace` is left alone,
-- because it names modules an ordinary run documents already.
function M.shapeTypedGlobalsDocumentAsTheirOwnLibraries()
    local source = table.concat(
        {
            "--- Text handling.",
            "local strings: {",
            "    --- Formats a value.",
            "    format: function(fmt: string): string",
            "}",
            "",
            "--- Prints a value.",
            "local say: function(v: any)",
            "",
            "--- Compiler facilities.",
            "--- @namespace demo",
            "local demo: {",
            "    --- Data handling.",
            "    data: {",
            "        --- Encodes a value.",
            "        encode: function(v: any): string",
            "    }",
            "}",
        },
        "\n"
    ) .. "\n"

    local module, errors, libraries = doc.extract(source, "prelude.d.nupp", "globals", {shapesAsModules = true})
    assert(module, errors and errors[1] and errors[1].msg)
    assert(#module.items == 1 and module.items[1].name == "say", "a global was consumed")
    assert(#libraries == 1, #libraries .. " libraries for one shape-typed global")
    assert(libraries[1].name == "strings", libraries[1].name)
    assert(libraries[1].text == "Text handling.", libraries[1].text)
    assert(#libraries[1].items == 1 and libraries[1].items[1].name == "format")
    assert(libraries[1].items[1].path == "strings.format", libraries[1].items[1].path)

    local plain, _, namespaces = doc.extract(source, "prelude.d.nupp", "globals")
    assert(plain, "the same file must still document as one module")
    assert(#namespaces == 1 and namespaces[1].name == "demo.data", "@namespace stopped working")
end

function M.builtinNavigationKeepsEveryDeclaredGlobalAndLibrary()
    local page = assert(require("nupp.tools.doc.stdlib").page({path = "reference/lua"}))
    local catalog = assert(page.navigation)
    local globals, libraries = {}, {}
    for _, entry in ipairs(catalog.globals) do
        globals[entry.name] = entry
    end
    for _, entry in ipairs(catalog.libraries) do
        libraries[entry.name] = entry
    end
    local source = readFile(HERE .. "/../src/nupp/compiler/decls/lua.d.nupp")
    local module, errors, shapes = doc.extract(source, "lua.d.nupp", "globals", {shapesAsModules = true})
    assert(module, errors and errors[1] and errors[1].msg)
    for _, item in ipairs(module.items) do
        if not item.module and (item.kind == "function" or item.kind == "variable") then
            assert(globals[item.name], "missing runtime global " .. item.name)
        end
    end
    for _, library in ipairs(shapes) do
        assert(libraries[library.name], "missing library " .. library.name)
    end
    assert(not libraries.bit, "private bit operations in the public reference")
    assert(libraries.ffi, "missing required builtin ffi")
    for _, name in ipairs({"jit", "jit.util", "jit.profile", "jit.zone", "jit.vmdef"}) do
        assert(not libraries[name], "host module in the public reference: " .. name)
    end
    for _, name in ipairs({
        "print",
        "type",
        "tostring",
        "tonumber",
        "pairs",
        "ipairs",
        "next",
        "select",
        "rawget",
        "rawset",
        "rawequal",
        "rawlen",
        "setmetatable",
        "getmetatable",
        "assert",
        "error",
        "pcall",
        "xpcall",
        "unpack",
        "require",
        "collectgarbage",
        "load",
        "loadstring",
        "loadfile",
        "dofile",
        "_G",
        "_VERSION",
        "warn"
    }) do
        assert(globals[name], "lost a callable, array, value or function global: " .. name)
    end
    for _, name in ipairs({"bit", "gcinfo", "getfenv", "setfenv", "newproxy"}) do
        assert(not globals[name], "unavailable global in the reference: " .. name)
    end
    assert(not globals.arg, "raw host argv became a checked public global")
    assert(not globals.__nuppCloseFile, "compiler helper became a public global")
    assert(not libraries.number and not libraries.int32, "primitive types became runtime namespaces")
    assert(not libraries.lpeg and not libraries.re, "third-party modules became Lua builtins")

    local function anchors(entries)
        for _, entry in ipairs(entries) do
            assert(page.markdown:has('<a id="' .. entry.path .. '"></a>'), "missing anchor " .. entry.path)
            anchors(entry.items or {})
        end
    end

    anchors(catalog.globals)
    anchors(catalog.types)
    for _, library in ipairs(catalog.libraries) do
        assert(page.markdown:has("[`" .. library.name .. "`]("), "missing module link " .. library.name)
    end
end

function M.builtinNavigationMergesOwnedRootsAndOpensCurrentBranch()
    local function library(name, members)
        local binding = BINDINGPATTERN:find(name)?.:get(1)
        local lines = {"module " .. name, "--[[Public operations.]]", "local " .. binding .. " = {}"}
        for _, member in ipairs(members) do
            lines[#lines + 1] = "--- Performs the operation."
            lines[#lines + 1] = "function " .. binding .. "." .. member .. "(): nil end"
        end
        lines[#lines + 1] = "return " .. binding

        return table.concat(lines, "\n")
    end

    local dir = tempProject({
        ["src/io/init.nupp"] = library("io", {
            "write",
            "style"
        }),
        ["src/io/example.nupp"] = library("io.example", {"join"}),
        ["src/assert.nupp"] = library("assert", {"equal"}),
        ["src/io/cli.nupp"] = library("io.cli", {"parse"}),
        ["src/warn.nupp"] = library("warn", {"emit"}),
        ["src/types/init.nupp"] = library("types", {"newStore"}),
        ["src/example/tools/widget.nupp"] = library("example.tools.widget", {"work"}),
        ["docs/guide.md"] = "# Guide\n\nRead the library.\n"
    })
    assert(
        doc.build(
            dir,
            {include = {"src"}},
            {
                sources = {"src"},
                stdlib = {path = "reference/lua"},
                pages = {{path = "guide", source = "docs/guide.md"}}
            },
            {format = "site", output = "site"}
        ) == 0
    )
    local nested = readFile(dir .. "/site/modules/io/example/index.html")
    local sidebar = assert(SIDEBARPATTERN:find(nested)?.text)
    assert(
        sidebar:has("<details open><summary><a href=\"../../../reference/lua/index.html\">API reference</a></summary>")
    )
    local api = assert(APIPATTERN:find(sidebar)?.:get(1))
    assert(api:has("data-module=\"io\"><details open>"), "the current module's parent must be open")
    assert(api:has("data-module=\"example\"><details>"), "an unrelated module branch starts open")
    local rootPage = readFile(dir .. "/site/modules/io/index.html")
    assert(rootPage:has("data-module=\"io\"><details open>"), "the current module must show its children")
    local deepPage = readFile(dir .. "/site/modules/example/tools/widget/index.html")
    for _, name in ipairs({"example", "example.tools"}) do
        assert(deepPage:has('data-module="' .. name .. '"><details open>'), "closed ancestor " .. name)
    end
    for _, name in ipairs({
        "io.cli",
        "assert",
        "warn",
        "io",
        "os",
        "math",
        "string",
        "table",
        "coroutine",
        "debug",
        "package",
        "ffi"
    }) do
        local _, count = api:gsub('data%-module="' .. name .. '"', '')
        assert(count == 1, name .. " has " .. count .. " roots")
    end
    assert(not api:has("data-module=\"jit"), "retired host module in the sidebar")
    assert(not api:has("data-module=\"bit\""), "retired bit module in the sidebar")
    assert(api:has(">functions</a>"), "global functions need their own group")
    assert(api:has(">globals</a>"), "global variables need their own group")
    assert(
        api:has("href=\"../../../reference/lua/index.html#types\">Intrinsic types</a>"),
        "the intrinsic type category needs its own group"
    )
    assert(not api:has(">Layout reflection</a>"), "retired root reflection category")
    assert(api:has("<code>types</code>"), "the public types root disappeared")
    for _, anchor in ipairs({"io.write", "io.style", "io.open", "_G", "print", "Set"}) do
        assert(not api:has("#" .. anchor .. '\"'), "a declaration became a left navigation leaf: " .. anchor)
    end
    assert(api:has("href=\"../../../modules/assert/index.html\""), "callable global lost its module page")
    assert(api:has("href=\"../../../modules/io/cli/index.html\""), "the CLI module lost its page")
    assert(not api:has("data-module=\"arg\""), "the retired argument library has a page")
    assert(api:has("data-module=\"io.example\""), "a submodule disappeared")
    assert(api:has("href=\"../../../modules/io/example/index.html\""), "a submodule lost its page link")
    for _, name in ipairs({"example", "example.tools", "example.tools.widget"}) do
        assert(api:has('data-module="' .. name .. '"'), "a qualified namespace disappeared: " .. name)
    end
    local sectionAnchors = {functions = true, globals = true, types = true, annotations = true}
    for anchormatch in ANCHORPATTERN:each(api) do
        local anchor = anchormatch:get(1)
        assert(sectionAnchors[anchor], "a declaration became a left navigation leaf: " .. anchor)
    end
    assert(api:has("href=\"../../../reference/lua/index.html#globals\""), "global content link missing")
    assert(api:has("href=\"../../../reference/lua/index.html#functions\""), "function content link missing")
    local tableNode = assert(TABLENODEPATTERN:find(api)?.:get(1), "a leaf module is not a plain link")
    assert(tableNode:has("href=\"../../../modules/table/index.html\""), "a leaf module lost its page")
    assert(not tableNode:has("<details"), "a leaf module has an empty expander")
    local outline = assert(OUTLINEPATTERN2:find(nested)?.text)
    assert(outline:has("#io.example.join"), "a declaration disappeared from the page outline")
    assert(nested:has("id=\"io.example.join\""), "a declaration disappeared from the body")
    assert(not api:has(">LuaJIT</a>"), "obsolete LuaJIT navigation entry")
    local aggregate = readFile(dir .. "/site/reference/lua/index.html")
    assert(aggregate:has("id=\"Set\""), "the Set type is missing from the API reference")
    for anchormatch2 in ANCHORPATTERN2:each(api) do
        local anchor = anchormatch2:get(1)
        assert(aggregate:has('id="' .. anchor .. '"'), "navigation target does not exist: " .. anchor)
    end
    local guide = readFile(dir .. "/site/guide/index.html")
    local guideSidebar = assert(SIDEBARPATTERN:find(guide)?.text)
    assert(not guideSidebar:has("<details open"), "unrelated API or page branch starts open")
    os.execute("rm -rf '" .. dir .. "'")
end

function M.builtinDeclarationsShareEveryModuleOutputWithOwnedMembers()
    local dir = tempProject({
        [
            "src/io/init.nupp"
        ] = [=[module io
--[[Owned input and output.]]
local io = {}
--- Writes through the owned contract.
function io.write(): string return "owned" end
--- Styles terminal output.
function io.style(): string return "styled" end
return io
]=],
        ["src/debug/bench.nupp"] = [=[module debug.bench
--[[Measures a workload.]]
export const ready = true
]=],
        [
            "src/string/extension.nupp"
        ] = [=[module string.extension
--[[Extends text handling.]]
export const ready = true
]=],
        [
            "src/assert.nupp"
        ] = [=[module assert
--[[Checks program results.]]
local assert = {}
--- Compares two values.
function assert.equal(): nil end
return assert
]=],
        [
            "src/io/cli.nupp"
        ] = [=[module io.cli
--[[Parses command arguments.]]
local cli = {}
--- Parses the arguments.
function cli.parse(): nil end
return cli
]=],
        [
            "src/warn.nupp"
        ] = [=[module warn
--[[Reports warnings.]]
local warn = {}
--- Emits a warning.
function warn.emit(): nil end
return warn
]=],
        [
            "src/debug/zone.nupp"
        ] = [=[module debug.zone
--[[Describes profiler zones.]]
record Zone
    --- A user extension.
    extra: string
end
]=],
    })
    local settings = {sources = {"src"}, stdlib = {path = "reference/lua"}}
    local stdlib = require("nupp.tools.doc.stdlib")
    local original, extractions = stdlib.page, 0
    stdlib.page = function(...)
        extractions = extractions + 1
        local page = original(...)
        -- Exercise projection and merging without exposing a host-only module.
        local zone = assert(
            doc.extract(
                [[
record Zone
    metamethod __call: function(z: Zone, name: string?): string?
    get: function(z: Zone): string?
end
local zone: Zone
return zone
]],
                "zone.nupp",
                "debug.zone",
                {returnedAsModule = true}
            )
        )
        page.modules[#page.modules + 1] = zone

        return page
    end
    local ok, result = pcall(doc.build, dir, {include = {"src"}}, settings, {format = "both", output = "site"})
    stdlib.page = original
    assert(ok and result == 0, tostring(result))
    assert(extractions == 1, "the index must reuse the module extraction")
    local ioPage = readFile(dir .. "/site/modules/io/index.html")
    assert(ioPage:has("id=\"io.open\""), "builtin io.open is absent from the owned page")
    assert(ioPage:has("id=\"io.style\""), "owned io.style disappeared")
    local writes = ioPage:count("id=\"io.write\"")
    assert(writes == 1, "a collided declaration has more than one anchor")
    local ioText = readFile(dir .. "/site/modules/io/llms.txt")
    assert(ioText:has("function(): string"), "builtin signature replaced the owned contract")
    assert(ioText:has("Writes through the owned contract."), "builtin prose replaced owned prose")
    assert(ioText:has("### `open`") and ioText:has("<a id=\"io.style\"></a>"))
    local debug = readFile(dir .. "/site/modules/debug/index.html")
    assert(debug:has("id=\"debug.getinfo\"") and debug:has("modules/debug/bench/index.html"))
    local stringPage = readFile(dir .. "/site/modules/string/index.html")
    assert(stringPage:has("id=\"string.format\""))
    assert(not stringPage:has("Nothing is required by this name"), "builtin kept a namespace placeholder")
    for _, name in ipairs({"assert", "warn"}) do
        local text = readFile(dir .. "/site/modules/" .. name .. "/llms.txt")
        assert(text:has('<a id="' .. name .. '"></a>'), "missing global declaration on " .. name)
        local _, anchors = text:gsub('<a id="' .. name .. '"></a>', '')
        assert(anchors == 1, "global and module headings duplicate their anchor")
        local rendered = readFile(dir .. "/site/modules/" .. name .. "/index.html")
        local _, renderedAnchors = rendered:gsub('id="' .. name .. '"', '')
        assert(renderedAnchors == 1, "rendered global and module anchors collide")
        assert(text:has("function"), "global signature missing from " .. name)
    end
    local assertText = readFile(dir .. "/site/modules/assert/llms.txt")
    assert(assertText:has("### `assert` _function_"), "callable module is not a function")
    assert(assertText:has("function<A...>(A...): A..."), "the call signature includes its receiver")
    assert(
        assertText:index("[`assert`](#assert)") < assertText:index("[`equal`](#assert.equal)"),
        "functions are not sorted"
    )
    local ffi = readFile(dir .. "/site/modules/ffi/index.html")
    assert(ffi:has("id=\"ffi.new\""), "returned record was not projected into the library")
    assert(not ffi:has("id=\"ffi.ffi\""), "private returned wrapper became public")
    local zone = readFile(dir .. "/site/modules/debug/zone/index.html")
    for _, anchor in ipairs({"debug.zone.__call", "debug.zone.Zone", "debug.zone.Zone.extra", "debug.zone.Zone.get"}) do
        assert(zone:has('id="' .. anchor .. '"'), "lost a returned callable/type member: " .. anchor)
    end
    local zoneText = readFile(dir .. "/site/modules/debug/zone/llms.txt")
    assert(zoneText:has("### `zone` _function_"), "module call was not promoted")
    assert(zoneText:has("function(name: string?): string?"), "module call retained its receiver")
    assert(not zoneText:has("### `__call` _function_"), "metamethod leaked into module functions")
    local debugText = readFile(dir .. "/site/modules/debug/llms.txt")
    assert(debugText:has("[`zone`](#debug.zone.__call)"), "parent module is missing the callable")
    local index = readFile(dir .. "/site/reference/lua/llms.txt")
    assert(not index:has("<a id=\"ffi.ffi.new\"></a>"), "obsolete wrapper anchor retained")
    for _, name in ipairs({"io", "debug.bench", "string.extension", "assert", "io.cli", "ffi"}) do
        assert(index:has("[`" .. name .. "`]("), "index misses module " .. name)
    end
    assert(not index:has("```nupp\nlocal open:"), "index duplicates library signatures")
    assert(not index:has("### `arg`"), "index duplicates the owned global declaration")
    assert(index:has("### `_G`") and index:has("### `_VERSION`"))
    local api = readFile(dir .. "/site/api.md")
    assert(api:has("<a id=\"io.open\"></a>") and api:has("<a id=\"io.style\"></a>"))
    assert(doc.build(dir, {include = {"src"}}, settings, {format = "json", output = "modules.json"}) == 0)
    local decoded = assert(require("testjson").decode(readFile(dir .. "/modules.json")))
    local modules = {}
    for _, module in ipairs(decoded.modules) do
        modules[module.name] = module
    end
    local names = {}
    for _, item in ipairs(modules.io.items) do
        names[item.path] = item
    end
    assert(names["io.open"] and names["io.style"] and names["io.write"].signature == "function io.write(): string")
    assert(names["io.write"].lua == true, "owned implementations must retain their Lua identity")
    assert(names["io.open"].lua == true and not names["io.style"].lua, "Lua identity is based on the exact public path")

    local function luaHeading(text, id)
        local section = text:match('id="' .. id:replace(".", "%.") .. '"[^>]*><h%d>(.-)</h%d>')
        return section and section:has(">Lua</span>")
    end

    assert(luaHeading(ioPage, "io.write"), "owned Lua function lacks its badge")
    assert(luaHeading(ioPage, "io.open"), "builtin Lua function lacks its badge")
    assert(not luaHeading(ioPage, "io.style"), "Nupp-only addition was labeled Lua")
    assert(not luaHeading(ffi, "ffi.new"), "LuaJIT-only extension was labeled standard Lua")
    local globalPage = readFile(dir .. "/site/reference/lua/index.html")
    assert(globalPage:has("nuppdoc-kind-Lua\">Lua</span>"), "global Lua function lacks its badge")
    assert(PRINTLUAPATTERN:test(index), "Markdown lost Lua provenance")
    local fileRead
    for _, item in ipairs(modules.io.items) do
        if item.path == "io.File" then
            for _, member in ipairs(item.members) do
                if member.name == "read" then
                    fileRead = member
                end
            end
        end
    end
    assert(fileRead and fileRead.lua == true, "Lua file methods lack provenance")
    local globalAssert
    for _, item in ipairs(modules.assert.items) do
        if item.path == "assert" then
            globalAssert = item
        end
    end
    assert(globalAssert and globalAssert.lua, "callable globals with named function types need Lua identity")

    assert(modules.ffi and not modules["string.buffer"] and not modules.jit and not modules["jit.vmdef"])
    assert(not modules.re and not modules.lpeg and not modules.number)
    os.execute("rm -rf '" .. dir .. "'")
end

-- A route a page used to answer at keeps answering, by way of a stub that names
-- where the page went. An overview's redirects have to survive being folded onto
-- the module's own page, which is the one that answers there afterwards.
function M.aMovedPageLeavesAStubWhereItUsedToAnswer()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[return {
   include = {"src"},
   build = {default = "docs", targets = {
      docs = {kind = "docs", sources = {"src"}, format = "site",
         outDir = "site", title = "Example", name = "Example",
         pages = {
            {path = "guide", title = "Guide", source = "docs/guide.md",
               redirects = {"tooling/guide", "/manual/guide/index.html"}},
            {path = "modules/math", title = "Arithmetic",
               source = "docs/math-overview.md", redirects = {"library/math"}},
         },
      },
   }},
}
]],
        ["docs/guide.md"] = "# Guide\n\nSetup instructions.\n",
        ["docs/math-overview.md"] = "Prose above the generated API.\n",
        [
            "src/math.nupp"
        ] = table.concat(
            {
                "--[[ Arithmetic. ]]",
                "local math = {}",
                "--- Adds two numbers.",
                "function math.add(left: number, right: number): number",
                "   return left + right",
                "end",
                "return math",
            },
            "\n"
        ) .. "\n",
    })
    nupp(dir, "build")

    local stub = readFile(dir .. "/site/tooling/guide/index.html")
    assert(stub:has("url=../../guide/index.html\""), stub)
    assert(stub:has("rel=\"canonical\" href=\"../../guide/index.html\""), stub)
    assert(stub:has(">Documentation moved</a>"), stub)

    -- a former route is cleaned the way `path` is, so this spelling lands too
    local rooted = readFile(dir .. "/site/manual/guide/index.html")
    assert(rooted:has("url=../../guide/index.html\""), rooted)

    -- an overview's former route follows it onto the module's own page
    local module = readFile(dir .. "/site/library/math/index.html")
    assert(module:has("url=../../modules/math/index.html\""), module)

    -- and the pages themselves still answer where they say they do
    assert(readFile(dir .. "/site/guide/index.html"):has("Setup instructions"))
    assert(readFile(dir .. "/site/modules/math/index.html"):has("Prose above the generated API"))
    os.execute("rm -rf '" .. dir .. "'")
end

function M.publicAliasesProjectPrivateDeclarations()
    local dir = tempProject({
        [
            "src/package/init.nupp"
        ] = [[
module package
const implementation = require("package.internal.model")
--- A public message.
export type Message = implementation.Message
]],
        [
            "src/package/internal/model.nupp"
        ] = [[
module package.internal.model
--- The one declaration behind the public name.
export record Message
    --- The message text.
    text: string
    @private token: integer
end
]],
    })
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "markdown", output = "api.md"}) == 0)
    local text = readFile(dir .. "/api.md")
    assert(text:has("A public message."), text)
    assert(text:has("The message text."), "a public alias must document its fields")
    assert(not text:has("private token"), "a projected alias must preserve member privacy")
    assert(not text:has("# `package.internal.model`"), "the declaration file remains private")
    assert(not text:has("implementation.Message"), "the public declaration must not expose the import alias")
    os.execute("rm -rf '" .. dir .. "'")
end

-- A projected declaration is published under the alias's name, so its signature has
-- to spell that name too, whichever way the declaring module wrote it. A declaration
-- file writes it qualified, and every mention of it inside the signature follows the
-- rename; an ordinary module writes it bare, and then only the declared name belongs
-- to the alias. The component here is the case that separates them: its type names a
-- second declaration spelled exactly the way the alias is, and that one keeps its own
-- name.
function M.publicAliasesRenameTheDeclarationHoweverItWasSpelled()
    local dir = tempProject({
        [
            "src/package/init.nupp"
        ] = [[
module package
const model = require("package.internal.model")
const declared = require("package.internal.declared")
--- The transform recorded last frame.
export const PreviousTransform2D = model.PreviousTransform2DComponent
--- One typed range.
export type Buffer = declared.Range
]],
        [
            "src/package/internal/model.nupp"
        ] = [[
module package.internal.model
const components = require("package.components")
--- A transform.
export record PreviousTransform2D
    --- Horizontal offset.
    x: number
end
--- The component describing it.
export const PreviousTransform2DComponent: components.FFIComponent<PreviousTransform2D> = components.make()
]],
        [
            "src/package/internal/declared.nupp"
        ] = [[
module package.internal.declared
local declared = {}

--- One typed range.
record declared.Range
    --- How many elements it holds.
    @readonly count: integer
    --- Narrows it to a shorter one.
    slice: function(borrows self: declared.Range, count: integer): declared.Range
end

return declared
]],
    })
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "markdown", output = "api.md"}) == 0)
    local text = readFile(dir .. "/api.md")
    -- bare: the binding takes the alias's name, while the type argument keeps the
    -- record's own
    assert(
        text:has("const PreviousTransform2D: components.FFIComponent<PreviousTransform2D>"),
        "a bare origin declaration kept a name the alias does not publish"
    )
    assert(
        not text:has("PreviousTransform2DComponent"),
        "the page names a declaration the aliasing module does not export"
    )
    -- qualified: the declaration and every mention of it lose the implementation
    -- qualifier together
    assert(text:has("record Buffer"), "a qualified origin declaration was not renamed")
    assert(
        text:has("function(borrows self: Buffer, count: integer): Buffer"),
        "a qualified mention of the projected declaration kept the implementation name"
    )
    assert(not text:has("record declared.Range"), "the projected declaration exposes the implementation name")
    os.execute("rm -rf '" .. dir .. "'")
end

function M.plainContractsUsePublicNamesForImportedTypes()
    local modules = aliasModel({
        [
            "src/api.nupp"
        ] = [[
module api
local source1 = require("api.internal.streams")
export type Reader = source1.Reader
export type Writer = source1.Writer
export interface File
    reader: function(exclusive self: File): affine(source1.Reader) borrows (self)
    writer: function(exclusive self: File): affine(source1.Writer) borrows (self)
end
]],
        [
            "src/api/internal/streams.nupp"
        ] = [[
module api.internal.streams
export interface Reader
    read: function(exclusive self: Reader): string
end
export interface Writer
    write: function(exclusive self: Writer, value: string): nil
end
]],
    })
    local api = assert(modules.api)
    local file
    for _, item in ipairs(api.items) do
        if item.name == "File" then
            file = item
        end
    end
    assert(file, "the plain interface was omitted")
    for _, member in ipairs(file.members) do
        assert(not member.type:has("source1"), member.type)
        assert(not member.returns[1].type:has("source1"), member.returns[1].type)
    end
    local markdown = doc.markdown({api})
    assert(not markdown:has("source1"), markdown)
    local html = require("nupp.tools.doc.html").markdownHtml(markdown)
    for _, name in ipairs({"Reader", "Writer"}) do
        assert(html:has('href="#api.' .. name .. '"'), "the public type is not linked: " .. name)
    end
end

function M.publicAliasSignaturesUseTheirExportedTypeProvenance()
    local dir = tempProject({
        [
            "src/package/init.nupp"
        ] = [[
module package
const model = require("package.internal.model")
const {type Reader} = require("package.internal.messages")
export type Stream<T> = Reader<T>
export type Envelope = model.Request
export type Other = model.Envelope
export const read = model.read
export const submitted = model.Submitted
]],
        [
            "src/client.nupp"
        ] = [[
module client
const model = require("package.internal.model")
export const fetch = model.read
]],
        [
            "src/package/internal/model.nupp"
        ] = [[
module package.internal.model
const messages = require("package.internal.messages")
const {type Reader} = require("package.internal.messages")
export record Envelope
    value: string
end
export record Request
    reader: messages.Reader<string>
    nested: {read: function<Reader>(value: Reader): Reader, source: Reader<string>}
    label: "package.internal.messages.Reader"
    generic: function<Reader>(value: Reader): Reader
    plucked: Reader<string>
    hidden: Hidden
end
record Hidden
    token: integer
end
export function read(request: Request): messages.Reader<string>
    error("documentation fixture")
end
@comptime export function Submitted<F>(value: F): typepack
    error("documentation fixture")
end
]],
        [
            "src/package/internal/messages.nupp"
        ] = [[
module package.internal.messages
export record Reader<T>
    value: T
    next: Reader<T>?
end
]],
    })
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "json", output = "api.json"}) == 0)
    local model = assert(require("testjson").decode(readFile(dir .. "/api.json")))
    local items = {}
    for _, module in ipairs(model.modules) do
        assert(not module.name:has("internal"), "private source became a public module")
        for _, item in ipairs(module.items) do
            items[item.path] = item
        end
    end
    local request, stream = assert(items["package.Envelope"]), assert(items["package.Stream"])
    local fields = {}
    for _, field in ipairs(request.members) do
        fields[field.name] = field
    end
    assert(fields.reader.type == "Stream<string>", fields.reader.type)
    assert(request.signature == "record Envelope", request.signature)
    assert(fields.generic.type == "function<Reader>(value: Reader): Reader", fields.generic.type)
    assert(fields.plucked.type == "Stream<string>", fields.plucked.type)
    assert(fields.hidden.type == "Hidden", "an unexported type was invented")
    assert(fields.nested.type:has("function<Reader>(value: Reader): Reader"), fields.nested.type)
    assert(fields.nested.type:has("source: Stream<string>"), fields.nested.type)
    assert(fields.label.type == '"package.internal.messages.Reader"', "a string literal was rewritten")
    assert(stream.signature == "record Stream<T>", stream.signature)
    assert(stream.members[1].type == "T", "the generic binder was rewritten")
    assert(stream.members[2].type == "Stream<T>?", stream.members[2].type)
    assert(stream.members[2].path == "package.Stream.next", stream.members[2].path)
    local read = assert(items["package.read"])
    assert(read.params[1].type == "Envelope", read.params[1].type)
    assert(read.returns[1].type == "Stream<string>", read.returns[1].type)
    assert(read.signature == "function read(request: Envelope): Stream<string>", read.signature)
    local fetch = assert(items["client.fetch"])
    assert(fetch.params[1].type == "package.Envelope", fetch.params[1].type)
    assert(fetch.returns[1].type == "package.Stream<string>", fetch.returns[1].type)
    local submitted = assert(items["package.submitted"])
    assert(submitted.signature == "@comptime function submitted<F>(value: F): typepack", submitted.signature)
    assert(submitted.comptimeKind == "function", "projection lost the compile-time phase")
    assert(submitted.annotations[1] == "@comptime", "projection lost the annotation")
    os.execute("rm -rf '" .. dir .. "'")
end

function M.indexedProviderAliasesKeepTheirDeclaredFunctionContracts()
    local dir = tempProject({
        [
            "src/api/init.nupp"
        ] = [[
module api
const contract = require("api.contract")
const implementation = require("api.internal.selected")
export type Resource = contract.Resource
export function direct(): contract.Resource
    error("documentation fixture")
end
export const retain: contract.Provider.["retain"] = implementation.retain
export const create: contract.Provider.["create"] = implementation.create
export const describe: contract.Provider.["describe"] = implementation.describe
export const available: implementation.Available = implementation.available
export const unknown: contract.Provider.["missing"] = implementation.unknown
]],
        [
            "src/api/contract.nupp"
        ] = [[
module api.contract
const source = require("api.internal.contract")
export type Provider = source.Provider
export type Resource = source.Resource
]],
        [
            "src/api/internal/selected.nupp"
        ] = [[
module api.internal.selected
export type Available = function(): boolean
]],
        [
            "src/api/internal/contract.nupp"
        ] = [[
module api.internal.contract
export record Resource
    close: @nosuspend function(takes self: Resource): nil
end
export type Create = function<A..., R...>(body: function(A...): R...): thread
export type Describe = @comptime function<T>(value: T): type
export interface Provider
    --- Keeps the borrowed resource through the callback.
    @readonly retain: @nosuspend function<T>(borrows resource: Resource, body: function(Resource): T): T
    @readonly create: Create
    @readonly describe: Describe
end
]],
    })
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "json", output = "api.json"}) == 0)
    local model = assert(require("testjson").decode(readFile(dir .. "/api.json")))
    local items = {}
    for _, module in ipairs(model.modules) do
        for _, item in ipairs(module.items) do
            items[item.path] = item
        end
    end
    local direct = assert(items["api.direct"])
    assert(direct.kind == "function" and direct.signature == "function direct(): contract.Resource", direct.signature)
    local retain = assert(items["api.retain"])
    assert(retain.kind == "function", retain.kind)
    assert(retain.signature:has("@nosuspend function<T>"), retain.signature)
    assert(retain.params[1].mode == "borrows", "the provider's borrow mode was lost")
    assert(retain.params[1].type == "Resource", retain.params[1].type)
    assert(retain.params[2].type == "function(Resource): T", retain.params[2].type)
    assert(retain.returns[1].type == "T", retain.returns[1].type)
    assert(retain.typeargs[1].name == "T", "the provider's generic binder was lost")
    assert(retain.doc.text:has("borrowed resource"), retain.doc.text)
    local create = assert(items["api.create"])
    assert(create.kind == "function" and #create.typeargs == 2, create.signature)
    assert(create.params[1].type == "function(A...): R...", create.params[1].type)
    assert(create.returns[1].type == "thread", create.returns[1].type)
    local describe = assert(items["api.describe"])
    assert(describe.kind == "function" and describe.comptimeKind == "function", describe.signature)
    assert(describe.typeargs[1].name == "T" and describe.returns[1].type == "type", describe.signature)
    local available = assert(items["api.available"])
    assert(available.kind == "function" and available.returns[1].type == "boolean", available.signature)
    assert(available.signature == "const available: function(): boolean", available.signature)
    local unknown = assert(items["api.unknown"])
    assert(unknown.kind == "variable", "an unresolved contract field acquired a callable signature")
    assert(unknown.signature == 'const unknown: contract.Provider.["missing"]', unknown.signature)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.gpuPublicPageExpandsItsExplicitAliases()
    local files = {}
    for _, path in ipairs({
        "init.nupp",
        "api.nupp",
        "types.nupp",
        "operations.nupp",
        "internal.nupp",
        "layout.nupp",
        "layoutfacts.nupp"
    }) do
        local base = path == "init.nupp" and "src/io/gpu/" or "src/nupp/gpu/"
        files[base .. path] = readFile(HERE .. "/../" .. base .. path)
    end
    local dir = tempProject(files)
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "markdown", output = "api.md"}) == 0)
    local text = readFile(dir .. "/api.md")
    assert(text:has("Opens a compute device through the selected provider"), "open must have a callable declaration")
    assert(text:has("Number of logical elements in this buffer or view"), "generic Buffer must document its members")
    assert(text:has("Allocates a typed resident device buffer"), "Context must document application operations")
    for _, hidden in ipairs({
        "compileGenerated",
        "bindKernel",
        "compilegenerated",
        "bindkernel",
        "ArtifactSet",
        "# `nupp.gpu.internal`"
    }) do
        assert(not text:has(hidden), "public GPU documentation exposes " .. hidden)
    end
    assert(not IMPLEMENTATIONPATTERN:test(text), "public GPU signatures expose an implementation alias")
    -- Private implementations must not create a second application-facing Binding.
    for _, relative in ipairs({
        "src/nupp/gpu/contracts.nupp",
        "src/nupp/runtime/provider/nativegpu.nupp",
        "src/nupp/runtime/browser/webgpu/internal.nupp",
    }) do
        local destination = dir .. "/" .. relative
        assert(os.execute("mkdir -p '" .. SUBPATTERN:find(destination)?.:get(1) .. "'") == 0)
        local file = assert(io.open(destination, "wb"))
        file:write(readFile(HERE .. "/../" .. relative))
        file:close()
    end
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "json", output = "api.json"}) == 0)
    local model = require("testjson").decode(readFile(dir .. "/api.json"))
    for _, module in ipairs(model.modules) do
        local paths = {}
        for _, item in ipairs(module.items) do
            assert(not paths[item.path], "duplicate declaration " .. item.path)
            paths[item.path] = true
            if item.path == "io.gpu.Buffer" then
                assert(item.kind == "interface", "a private implementation replaced the exported Buffer contract")
            end
            assert(item.path ~= "io.gpu.Binding", "a private provider record leaked onto the application API")
            assert(item.path ~= "io.gpu.Kernel", "a generated kernel binding leaked onto the application API")
            assert(item.path ~= "nupp.gpu.contracts.Binding", "a private contract leaked onto the application API")
        end
    end
    for _, module in ipairs(model.modules) do
        assert(module.name ~= "nupp.gpu.contracts", "private GPU contracts must not be a public module")
    end
    os.execute("rm -rf '" .. dir .. "'")
end

function M.bytesAndIoPagesKeepStorageAndScalarContracts()
    local files = {}
    for _, path in ipairs({
        "bytes/init.nupp",
        "bytes/internal/bytestypes.nupp",
        "nupp/runtime/standardio.nupp",
        "nupp/io.nupp",
        "nupp/io/internal/bytes.nupp",
        "nupp/io/internal/scalars.nupp",
    }) do
        files["src/" .. path] = readFile(HERE .. "/../src/" .. path)
    end
    local dir = tempProject(files)
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "markdown", output = "api.md"}) == 0)
    local text = readFile(dir .. "/api.md")
    for _, public in ipairs({
        "readspan",
        "writespan",
        "Buffer.reserve",
        "readinto",
        "readuint32",
        "Reader.scalar",
        "Writer.scalar",
        "Buffer.reader",
        "Buffer.writer",
        "ScalarStream",
        "Reader.lines"
    }) do
        assert(text:has(public), "I/O documentation lost " .. public)
    end
    for _, hidden in ipairs({
        "_pending",
        "_ownsBuffer",
        "newsreader",
        "newswriter",
        "Buffer.newreader",
        "Buffer.newwriter",
        "# `nupp.io.internal",
        "bytes.Reader",
        "source1.Reader",
        "source1.Writer",
        "scalars.ScalarReader"
    }) do
        assert(not text:has(hidden), "I/O documentation exposes " .. hidden)
    end
    os.execute("rm -rf '" .. dir .. "'")
end

function M.coroutinePageDocumentsComputedPacksAndWorkerExamples()
    local files = {}
    for _, path in ipairs({
        "nupp/runtime/standardcoroutine.nupp",
        "nupp/tasks.nupp",
        "nupp/workers/contracts.nupp",
        "nupp/workers/internal/channeltypes.nupp",
    }) do
        files["src/" .. path] = readFile(HERE .. "/../src/" .. path)
    end
    local dir = tempProject(files)
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "site", output = "site"}) == 0)
    local html = readFile(dir .. "/site/modules/coroutine/index.html")
    local markdown = readFile(dir .. "/site/modules/coroutine/llms.txt")
    for _, helper in ipairs({"Submitted", "MessageArguments", "ChannelLimits"}) do
        assert(html:has('id="coroutine.' .. helper .. '"'), "missing public helper: " .. helper)
        assert(html:has('#coroutine.' .. helper .. '"'), "unlinked helper: " .. helper)
    end
    for _, hidden in ipairs({"contracts.MessageArguments", "contracts.ChannelLimits", "contracts.Submitted"}) do
        assert(not markdown:has(hidden), "private helper name leaked: " .. hidden)
    end
    for method, examples in pairs({work = {"double", "hashes"}, worker = {"request", "events"}}) do
        local section = assert(markdown:match('::: api%-item coroutine%.Scope%.' .. method .. '\n(.-)\n:::'))
        for _, example in ipairs(examples) do
            assert(section:has("module example." .. example), "missing " .. method .. " example: " .. example)
        end
    end
    os.execute("rm -rf '" .. dir .. "'")
end

function M.nestedAliasesShowTheirPublicContracts()
    local testAssert = require("assert")
    local dir = tempProject({
        [
            "src/errors.nupp"
        ] = [[@!internal
module errors
export record Error
    --- Routes standard error.
    type Mode = "pipe" | "inherit"
end
]],
        [
            "src/shared.nupp"
        ] = [[@!internal
module shared
const {type Error} = require("errors")
--- Options for starting a child.
export type Options = {
    --- The executable and its arguments.
    args: {string},
    --- Routes standard error.
    stderr: Error.Mode?
}
--- How a child ended.
export interface Exit
    --- The exit status.
    exitcode: integer
end
--- Captured child output.
export record Cycle
    --- Refers to the containing type.
    type Same = Cycle
end
export record Result
    --- How the child ended.
    exit: Exit
    --- Captured bytes.
    output: string
end
]],
        [
            "src/implementation.nupp"
        ] = [[@!internal
module implementation
local shared = require("shared")
local implementation = {}
record implementation.Reader
    @private state: integer
    @private hiddenMethod: function(self: implementation.Reader): nil
    --- Whether input has ended.
    function isended(self): boolean return true end
end
record implementation.Process
    --- A readable stream.
    type Reader = implementation.Reader
    --- Starts a child.
    type Options = shared.Options
    --- Describes an exit.
    type Exit = shared.Exit
    --- Holds captured output.
    type Result = shared.Result
end
function implementation.Reader.hiddenMethod(self): nil end
export = implementation
]],
        [
            "src/api.nupp"
        ] = [[module api
local implementation = require("implementation")
local shared = require("shared")
local errors = require("errors")
--- An I/O failure.
export type Error = errors.Error
--- A recursive alias.
export type Cycle = shared.Cycle
--- A running child.
export type Process = implementation.Process
]],
    })
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "json", output = "api.json"}) == 0)
    local model = require("testjson").decode(readFile(dir .. "/api.json"))
    local process
    for _, module in ipairs(model.modules) do
        for _, item in ipairs(module.items) do
            if item.path == "api.Process" then
                process = item
            end
        end
    end
    assert(process)
    local members = {}
    for _, member in ipairs(process.members) do
        members[member.name] = member
    end
    assert(members.Options.isType and members.Exit.isType and members.Result.isType and members.Reader.isType)
    testAssert.eq(members.Reader.members[1].path, "api.Process.Reader.isended")
    testAssert.eq(#members.Reader.members, 1, "private fields and their out-of-line bodies stay hidden")
    testAssert.eq(members.Options.members[1].path, "api.Process.Options.args")
    testAssert.eq(members.Options.members[1].text, "The executable and its arguments.")
    testAssert.eq(members.Options.members[2].type, "Error.Mode?")
    testAssert.eq(members.Exit.members[1].path, "api.Process.Exit.exitcode")
    testAssert.eq(members.Result.members[1].type, "Process.Exit")
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "markdown", output = "api.md"}) == 0)
    local markdown = readFile(dir .. "/api.md")
    assert(not markdown:has("shared.Options"), markdown)
    assert(not markdown:has("shared.Exit"), markdown)
    os.execute("rm -rf '" .. dir .. "'")
end

-- Every module the site publishes says something. A page with neither a blurb nor a
-- documented member is a name in the index that answers nothing when followed, and it
-- reaches the site by default: the extractor publishes whatever is not `@!internal`.
-- Both ways out are one line -- `@!internal` when the module is wiring nobody outside
-- the tree requires, a sentence above `module` when it is public -- so this asks for
-- no judgement about which.
--
-- The namespace index pages are exempt. `nupp.io` is a name the modules beneath it
-- imply rather than a file anyone wrote, and its page is generated from what it holds.
function M.everyPublishedModuleSaysWhatItIs()
    local root = HERE .. "/.."
    local config = assert(require("nupp.tools.build.manifest").load(root))
    local settings = assert(doc.manifestSettings(config, "docs"))
    local output = os.tmpname()
    assert(doc.build(root, config, settings, {format = "json", output = output}) == 0)
    local model = require("testjson").decode(readFile(output))
    os.remove(output)

    local empty = {}
    assert(
        not require("testjson").encode(model.modules):has("](nupp."),
        "public documentation must link to public module names"
    )
    for _, module in ipairs(model.modules) do
        assert(
            module.name ~= "nupp" and not module.name:startswith("nupp."),
            "implementation modules must stay internal"
        )
        if not module.namespace and module.text == "" and #module.items == 0 then
            empty[#empty + 1] = module.name .. " (" .. tostring(module.path) .. ")"
        end
    end
    assert(#model.modules > 0, "documented no modules at all")
    assert(
        #empty == 0,
        "modules published with nothing on their page:\n  " .. table.concat(
            empty,
            "\n  "
        ) .. "\nMark each `@!internal` or give it a blurb above `module`."
    )
end

-- The versions table in the distribution reference is a registry: every number that
-- versions a format another process reads, beside where it is declared. Each row is
-- read back out of its declaration here, so bumping one without the other fails.
local VERSION_SOURCES = {
    ["Native provider ABI"] = {"native/include/nuppnative.h", "#define NUPP_NATIVE_ABI_VERSION (%d+)u"},
    ["Native extension ABI"] = {"native/include/nuppextension.h", "#define NUPP_EXTENSION_ABI_VERSION (%d+)u"},
    ["Legacy payload trailer"] = {"src/nupp/tools/build/package.nupp", "local PAYLOAD_VERSION = (%d+)"},
    ["Catalog bundle transport"] = {"native/corebridge/main.c", "BUNDLE_FORMAT = (%d+),"},
    ["Documentation model"] = {"src/nupp/tools/doc/init.nupp", "schemaVersion = (%d+), modules = model"},
    ["Coverage report"] = {"src/nupp/tools/coverage.nupp", "export const SCHEMA_VERSION = (%d+)"},
    ["Test report"] = {"src/nupp/tools/cli/test.nupp", "schemaVersion = {%s*type = \"integer\",%s*enum = {(%d+)}"},
    ["Bench record"] = {"src/debug/bench.nupp", "export const schema = (%d+)"},
    ["GPU cost records"] = {"src/nupp/runtime/provider/gpucosts.nupp", "values%.schemaVersion = (%d+)"},
}

function M.theVersionsRegistryMatchesTheConstants()
    local root = HERE .. "/.."
    -- A Windows checkout carries CRLF line endings; the table is read as text.
    local page = readFile(root .. "/docs/reference/distribution.md"):replace("\r\n", "\n")
    local section = assert(SECTIONPATTERN:find(page)?.:get(1), "distribution.md has a Versions section")
    local listed = {}
    for formatmatch in FORMATPATTERN2:each(section) do
        local format, version = formatmatch:get(1), formatmatch:get(2)
        listed[format] = tonumber(version)
    end
    for format, source in pairs(VERSION_SOURCES) do
        assert(listed[format], "the Versions table has no row for " .. format)
        local text = readFile(root .. "/" .. source[1])
        local declared = tonumber(text:match(source[2]))
        assert(declared, format .. ": no version found in " .. source[1])
        assert(
            declared == listed[format],
            ("%s is %d in %s and %d in the Versions table"):format(format, declared, source[1], listed[format])
        )
    end
    for format in pairs(listed) do
        assert(VERSION_SOURCES[format], "the Versions table lists " .. format .. ", which nothing checks")
    end
end

function M.omitsVoidReturnsAndKeepsNullableAndMultipleResults()
    for _, case in ipairs({
        {source = "export function finish(): nil end", returns = false},
        {
            source = "export record Worker\nfunction finish(self): nil end\nflush: function(self: Worker): nil\nend",
            returns = false,
            member = "example.Worker.finish"
        },
        {source = "export function fetch(): string? end", returns = true},
        {source = "export function fetch(): (nil, string) end", returns = true},
    }) do
        local module = assert(doc.extract(case.source, "src/example.nupp", "example"))
        local rendered = {}
        renderMarkdownItem(rendered, module.items[1])
        local html = table.concat(rendered)
        local markdown = doc.markdown({module})
        if case.member then
            html = html:sub(assert(html:find('id="' .. case.member .. '"', 1, true)))
            markdown = markdown:sub(assert(markdown:find('::: api-item ' .. case.member .. '\n', 1, true)))
        end
        assert((html:has(">Returns<a")) == case.returns, html)
        assert((markdown:has(" Returns\n")) == case.returns, markdown)
    end
end

function M.documentsGeneratedRecordInputsWithoutMethods()
    local module = assert(
        doc.extract(
            [[
module example
export type Maybe = string?
export interface HasValue<V>
    value: V
    read: function(self: HasValue<V>): V
end
export record Options<T> is HasValue<T>
    --- The display name.
    name: string
    count: integer = 3
    note: Maybe
    callback: function(T: string, value: T): T
    read: function(self: Options<T>): T
    function reset(self): nil end
    function create(value: T): Options<T> end
    record Child
        enabled: boolean
    end
    metamethod __tostring: function(self: Options<T>): string
end
]],
            "src/example.nupp",
            "example"
        )
    )
    local options
    for _, item in ipairs(module.items) do
        if item.name == "Options" then
            options = item
        end
    end
    local original = #options.members
    local constructors = require("nupp.tools.doc.constructors")
    local members = constructors.members(options, module, constructors.index({module}))
    local ctor = members[1]
    assert(ctor.generatedConstructor and ctor.name == "constructor")
    local params = {}
    for _, param in ipairs(ctor.params) do
        params[param.name] = param
    end
    assert(#ctor.params == 5, #ctor.params)
    assert(params.name and not params.name.optional)
    assert(params.count.optional and params.count.text:has("Defaults to `3`"))
    assert(params.note.optional and params.note.text:has("Defaults to `nil`"))
    assert(params.value.type == "T", params.value.type)
    assert(params.callback.type == "function(T: string, value: T): T", params.callback.type)
    assert(not params.read and not params.reset and not params.create and not params.Child and not params.__tostring)
    local markdown = doc.markdown({module})
    assert(#options.members == original, "rendering changed the extracted model")
    assert(markdown:has("**constructors**\n\n- [`constructor`](#example.Options.constructor)"), markdown)
    local example = constructors.example(ctor, module)
    assert(example:has("require(\"example\").Options("), example)
    assert(example:has("name = name") and example:has("value = value"), example)
    assert(not example:has("count =") and not example:has("note ="), example)
    assert(markdown:has("require(\"example\").Options.Child("), markdown)
    assert(not markdown:has("example.HasValue.constructor"), "interfaces have no constructor")
end

function M.documentsCustomConstructorArgumentsAndExamplesAfterTheContract()
    local module = assert(
        doc.extract(
            [[
module example
export record File
    --- Opens the named file.
    ---
    --- ## Examples
    ---
    --- ```nupp
    --- local file = require("example").File("log.txt")
    --- ```
    ---
    --- @param path the file name
    --- @return the open file
    --- @raises string when opening fails
    constructor(self, path: string): affine(File, File.destroy) end
    function destroy(self): nil end
end
export record Box<T>
    constructor(self, value: T) end
end
]],
            "src/example.nupp",
            "example"
        )
    )
    local file
    for _, item in ipairs(module.items) do
        if item.name == "File" then
            file = item
        end
    end
    local ctor = file.members[1]
    assert(#ctor.params == 1 and ctor.params[1].name == "path")
    assert(ctor.params[1].text == "the file name")
    assert(ctor.returns[1].type == "affine(File, File.destroy)", ctor.returns[1].type)
    assert(not ctor.type:has("self"), ctor.type)
    local markdown = doc.markdown({module})
    local start = assert(markdown:index("::: api-item example.File.constructor\n"))
    local ending = assert(markdown:index("\n:::", start))
    local section = markdown:sub(start, ending)
    local args = assert(section:index("Arguments"))
    local returns = assert(section:index("Returns"))
    local raises = assert(section:index("Raises"))
    local examples = assert(section:index("Examples"))
    assert(args < returns and returns < raises and raises < examples, section)
    assert(section:has("require(\"example\").File(\"log.txt\")"), section)
    assert(not section:has("Using values"), "replaced an authored example")
    assert(not section:has("`self`"), section)
    assert(markdown:has("function(value: T): example.Box<T>"), markdown)
    assert(markdown:has("require(\"example\").Box(\n    value\n)"), markdown)
end

function M.doesNotInventConstructorsForSealedOrUnknownRecords()
    local module = assert(
        doc.extract(
            [[
module example
export record Sealed
    @private hidden: string?
    name: string
end
export record PrivateConstructor
    @private constructor(self) end
end
export record Derived is Missing
    name: string
end
]],
            "src/example.nupp",
            "example"
        )
    )
    local markdown = doc.markdown({module})
    assert(not markdown:has(".constructor"), markdown)
end

function M.constructorExampleHeadingsInsideFencesAreNotSections()
    local constructors = require("nupp.tools.doc.constructors")
    local body, examples = constructors.examples('Builds a file.\n\n```nupp\n# Examples\n```\n\nMore details.')
    assert(body == 'Builds a file.\n\n\nMore details.', body)
    assert(examples == '```nupp\n# Examples\n```', examples)
    local prose, authored = constructors.examples(
        'Builds a file.\n\n## Examples\n\n```nupp\nFile()\n```\n\n## Notes\n\nDetails.'
    )
    assert(prose:has("## Notes"), prose)
    assert(not authored:has("## Notes"), authored)
    assert(authored:has("File()"), authored)
end

function M.generatedConstructorsUsePublicAliasPaths()
    local dir = tempProject({
        [
            "src/package/init.nupp"
        ] = [[
module package
const model = require("package.internal.model")
export type Options = model.Settings
]],
        [
            "src/package/internal/model.nupp"
        ] = [[
module package.internal.model
export record Settings
    name: string
    attempts: integer = 3
end
]],
    })
    assert(doc.build(dir, {include = {"src"}}, {sources = {"src"}}, {format = "markdown", output = "api.md"}) == 0)
    local text = readFile(dir .. "/api.md")
    assert(text:has("require(\"package\").Options("), text)
    assert(text:has("name = name"), text)
    assert(not text:has("internal.model"), text)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.wrapsLongConstructorAndFunctionSignatures()
    local module = assert(
        doc.extract(
            [[
module example
export record Info
    kind: string
    size: integer
    modified: number
    readonly: boolean
end
export record Custom
    constructor(self, kind: string, size: integer, modified: number, readonly: boolean) end
    function create(kind: string, size: integer, modified: number, readonly: boolean): Custom end
end
export function inspect(kind: string, size: integer, modified: number, readonly: boolean): (string, boolean) end
]],
            "src/example.nupp",
            "example"
        )
    )
    local markdown = doc.markdown({module})
    local members = {}
    for _, item in ipairs(module.items) do
        members[item.name] = item
    end
    local api = require("nupp.tools.doc.api")
    local constructors = require("nupp.tools.doc.constructors")
    local generated = constructors.members(members.Info, module, constructors.index({module}))[1]
    local signatures = {
        api.memberSpelling(generated),
        api.memberSpelling(members.Custom.members[1]),
        api.memberSpelling(members.Custom.members[2]),
        api.displaySignature(members.inspect),
    }
    local arguments = "function(\n    kind: string,\n    size: integer,\n    modified: number,\n    readonly: boolean\n)"
    local parser = require("nupp.compiler.syntax.parser")
    for _, signature in ipairs(signatures) do
        assert(signature:has(arguments), signature)
        assert(markdown:has(signature), markdown)
        local parsed = parser.parse("type Signature = " .. signature, "signature.nupp")
        assert(#parsed.errors == 0, signature)
    end
    assert(signatures[4]:has(": (string, boolean)"), signatures[4])
    local short = api.memberSpelling({
        isFunction = true,
        type = "function(value: string): string",
        returns = {{type = "string"}}
    })
    assert(short == "function(value: string): string", short)
end

function M.publicFacadesIncludePrivateBaseContracts()
    local modules = aliasModel({
        [
            "src/http/init.nupp"
        ] = [[
module http
local source1 = require("http.internal.facade")
export type Options = source1.Options
export interface Client is source1.Client
    function create(options: source1.Options?): Client
        error("fixture")
    end
    pending: function(self: Client): integer
end
]],
        [
            "src/http/internal/facade.nupp"
        ] = [[
module http.internal.facade
local contracts = require("http.internal.contracts")
export type Client = contracts.Client
export type Options = contracts.Options
]],
        [
            "src/http/internal/contracts.nupp"
        ] = [[
module http.internal.contracts
local public = require("resource")
export type Options = {limit: integer?}
export interface Base is public.Closeable
    --- Reports the outstanding work.
    pending: function(self: Base): integer
end
export interface Client is Base
    --- Sends a request.
    send: function(self: Client, options: Options): string
    pump: function(exclusive self: Client): nil
end
]],
        [
            "src/resource.nupp"
        ] = [[
module resource
export interface Closeable
    close: function(takes self: Closeable): nil
end
]],
    })
    local client
    for _, item in ipairs(modules.http.items) do
        if item.name == "Client" then
            client = item
        end
    end
    assert(client, "the public client was omitted")
    assert(client.signature == "interface Client is resource.Closeable", client.signature)
    assert(#client.supertypes == 1 and client.supertypes[1] == "resource.Closeable")
    local members = {}
    for _, member in ipairs(client.members) do
        assert(not members[member.name], "an inherited member was duplicated")
        members[member.name] = member
        assert(member.path == "http.Client." .. member.name, member.path)
        assert(not member.type:has("source1"), member.type)
        assert(not member.type:has("internal"), member.type)
    end
    assert(members.create.type == "function create(options: Options?): Client", members.create.type)
    assert(members.send.type == "function(self: Client, options: Options): string", members.send.type)
    assert(members.send.text == "Sends a request.", members.send.text)
    assert(members.pump.type == "function(exclusive self: Client): nil", members.pump.type)
    assert(members.pending.text == "", "an inherited member replaced an explicit member")
end

return M
