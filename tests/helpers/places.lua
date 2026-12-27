-- Where a diagnostic is, as a test names it. A diagnostic holds byte offsets, so
-- a line needs the source the test checked, or the file on disk without it.

local source = require("nupp.compiler.diagnosticsource")

local places = {}

local function textOf(diagnostic, text)
    if text ~= nil then
        return text
    end
    local file = assert(io.open(diagnostic.span.file, "rb"))
    local read = file:read("a")
    file:close()

    return read
end

--- The line and byte column `diagnostic`, or anything else with a span, starts at.
function places.at(diagnostic, text)
    return source.lineAndColumn(textOf(diagnostic, text), diagnostic.span.offset)
end

--- The line alone.
function places.line(diagnostic, text)
    return (places.at(diagnostic, text))
end

--- The column alone.
function places.col(diagnostic, text)
    return (select(2, places.at(diagnostic, text)))
end

--- `diagnostics` about `text`, each with the `line` and `col` it starts at.
function places.seen(diagnostics, text)
    local seen = {}
    for index, diagnostic in ipairs(diagnostics) do
        local line, col = places.at(diagnostic, text)
        local related = {}
        for at, item in ipairs(diagnostic.related or {}) do
            local row, column = places.at(item, text)
            related[at] = {span = item.span, message = item.message, line = row, col = column}
        end
        seen[index] = {
            severity = diagnostic.severity,
            code = diagnostic.code,
            message = diagnostic.message,
            span = diagnostic.span,
            help = diagnostic.help,
            notes = diagnostic.notes,
            related = related,
            fixes = diagnostic.fixes,
            lint = diagnostic.lint,
            line = line,
            col = col,
        }
    end

    return seen
end

return places
