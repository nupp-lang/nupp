local parser = require("nupp.patterns.internal.parser")
local M = {}

local function parse(source, extended)
    local ast, problem = parser.parse(source, extended ~= false, false)
    assert(ast, problem and problem.message)
    assert(problem == nil)
    assert(ast.version == 1)

    return ast
end

local function fails(source, kind, message, limits)
    local ast, problem = parser.parse(source, true, false, limits)
    assert(ast == nil and problem ~= nil)
    assert(problem.kind == kind and problem.message == message, problem.message)
    assert(problem.startByte >= 1 and problem.endByte >= problem.startByte)
    assert(problem.endByte <= #source + 1)

    return problem
end

local function spelling(source, node)
    return source:sub(node.startByte, node.endByte - 1)
end

function M.extensionBlocksUseCompleteStructure()
    local source = "%{year=%d%{4}}%-%{%{two|three}|%{2,x}|%{left%=right}}"
    local ast = parse(source)
    local year, dash, group = table.unpack(ast.expression.children)
    assert(year.kind == "capture" and year.captureId == 1)
    assert(spelling(source, year) == "%{year=%d%{4}}")
    assert(ast.captures[1].name == "year")
    local count = year.child.children[1]
    assert(count.kind == "repeat" and count.minimum == 4 and count.maximum == 4)
    assert(spelling(source, count) == "%d%{4}")
    assert(count.child.class.name == string.byte("d"))
    assert(dash.bytes == "-")
    assert(group.kind == "group" and group.child.kind == "alternative")
    assert(#group.child.children == 3)
    assert(group.child.children[1].children[1].child.kind == "alternative")
    assert(group.child.children[2].children[1].kind == "group")
    assert(group.child.children[3].children[1].kind == "group")
    assert(#ast.captures == 1 and not ast.mayMatchEmpty)
end

function M.escapesSetsAndBalancedDelimitersShieldExtensionTokens()
    local source = "%{[%}|=]|%b{}|%b{|%}%||%q}"
    local ast = parse(source)
    local alternatives = ast.expression.children[1].child.children
    assert(#alternatives == 4 and ast.capability == "legacy")
    assert(alternatives[1].children[1].class.members[1].first == string.byte("}"))
    assert(alternatives[1].children[1].class.members[2].first == string.byte("|"))
    local balanced = alternatives[2].children[1]
    assert(balanced.open == string.byte("{") and balanced.close == string.byte("}"))
    assert(alternatives[3].children[1].close == string.byte("|"))
    assert(alternatives[3].children[2].bytes == "}")
    assert(alternatives[3].children[3].bytes == "|")
    assert(alternatives[4].children[1].bytes == "q")
end

function M.luaModeAndLiteralBraceMigrationUseTheSameGrammar()
    local legacy = parse("%{ab}|{}=", false)
    assert(not legacy.extended and legacy.expression.children[1].bytes == "{")
    assert(legacy.expression.children[5].bytes == "|")
    for _, extended in ipairs({false, true}) do
        local ast = parse("^([{])()%f[%D]%1$", extended)
        local anchor, capture, position, frontier, backreference, ending = table.unpack(ast.expression.children)
        assert(anchor.edge == "start" and ending.edge == "end")
        assert(capture.child.children[1].class.members[1].first == string.byte("{"))
        assert(position.captureId == 2 and ast.captures[2].kind == "position")
        assert(frontier.class.members[1].inverted and frontier.class.members[1].first == string.byte("d"))
        assert(backreference.captureId == 1 and ast.capability == "legacy")
    end
    local class = parse("[^]a-z%]]").expression.children[1].class
    assert(class.inverted and #class.members == 3)
    assert(class.members[1].first == string.byte("]"))
    assert(class.members[2].kind == "range" and class.members[2].last == string.byte("z"))
    assert(class.members[3].first == string.byte("]"))
end

function M.captureMetadataFollowsSourceOrderAcrossAlternativePaths()
    local source = "%{word=%{(a)|()}%{2,}}?%{last=x}%{0}%{ab}-"
    local ast = parse(source)
    assert(ast.mayMatchEmpty and #ast.captures == 4)
    for index, capture in ipairs(ast.captures) do
        assert(capture.id == index and capture.optional)
    end
    assert(ast.captures[1].name == "word" and not ast.captures[1].repeated)
    assert(ast.captures[2].kind == "text" and ast.captures[2].repeated)
    assert(ast.captures[3].kind == "position" and ast.captures[3].repeated)
    assert(ast.captures[4].name == "last" and not ast.captures[4].repeated)
    local shortest = ast.expression.children[3]
    assert(shortest.mode == "shortest" and shortest.minimum == 0 and shortest.maximum == nil)
    assert(parse("(a)*").expression.children[2].bytes == "*")
    assert(parse("(a)%{2}").expression.children[1].child.kind == "capture")
end

function M.astRangesAreByteOffsetsAndEveryLevelIsFrozen()
    local source = "é%{name=[a-z]|()}"
    local ast = parse(source)
    local expression = ast.expression
    assert(expression.startByte == 1 and expression.endByte == #source + 1)
    assert(expression.children[1].bytes .. expression.children[2].bytes == "é")
    assert(expression.children[3].startByte == 3)

    local function frozen(value)
        if type(value) == "table" then
            assert(table.isfrozen(value))
            for _, child in pairs(value) do
                frozen(child)
            end
        end
    end

    frozen(ast)
    local ok = pcall(function()
        ast.captures[1].name = "other"
    end)
    assert(not ok and ast.captures[1].name == "name")
end

function M.reportsMalformedSyntaxAndFiniteParserLimits()
    local malformed = fails("%{name=(a", "syntax", "unfinished capture")
    assert(malformed.startByte == 8 and malformed.endByte == 10)
    fails("%{name=a}%{name=b}", "syntax", "duplicate capture name")
    fails("%{2}", "syntax", "count needs a preceding repeatable atom")
    fails("()%{2}", "syntax", "count needs a preceding repeatable atom")
    fails("a%{3,2}", "syntax", "count bounds are reversed")
    fails("%{cat|dog", "syntax", "unfinished extension block")
    fails("(%1)", "syntax", "invalid capture index")
    fails("[%]", "syntax", "malformed pattern")
    fails("%fX", "syntax", "malformed pattern")
    fails("%b{", "syntax", "malformed pattern")

    local limits = {sourceBytes = 10, depth = 1, nodes = 3, captures = 1, alternatives = 0, count = 3}
    assert(parser.parse("ab", true, false, limits) ~= nil)
    fails("abc", "limit", "pattern exceeds its AST node limit", limits)
    fails("[abc]", "limit", "pattern exceeds its AST node limit", limits)
    fails("a%{4}", "limit", "count exceeds its configured limit", limits)
    fails("%{a|b}", "limit", "pattern exceeds its alternative limit", limits)
    fails("%{%{a}}", "limit", "pattern exceeds its nesting limit", limits)
    fails("()()", "limit", "too many captures", limits)
    limits.sourceBytes = 2
    fails("abc", "limit", "pattern exceeds its source byte limit", limits)
    limits.sourceBytes = nil
    fails("a", "limit", "invalid pattern parse limits", limits)
end

return M
