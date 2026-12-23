local html = require("nupp.tools.doc.html")

local regex = require("regex")
local NONWORDPATTERN = regex.compile([[([^A-Za-z0-9])]])
local SECTIONPATTERN = regex.compile([[(?s)(<section class="nuppdoc-overview-section".*?</section>)]])
local BADGESPATTERN = regex.compile([[(?s)(<div class="nuppdoc-annotations">.*?</div>)]])
local M = {}

function M.repeatedHeadingsHaveUniqueAnchorsAndMatchingOutlineLinks()
    local source = "## Examples\n\n## Examples 2\n\n## Examples\n\n~~~markdown\n## Examples\n~~~\n\n## Examples\n"
    local rendered = html.markdownHtml(source)
    local outline = html.markdownOutline(source)
    assert(#outline == 4)
    local seen = {}
    for _, heading in ipairs(outline) do
        assert(not seen[heading.path], heading.path .. " is repeated")
        seen[heading.path] = true
        local _, count = rendered:gsub('id="' .. NONWORDPATTERN:replace(heading.path, "%${1}") .. '"', "")
        assert(count == 1, heading.path .. " must name one rendered heading")
    end
    assert(outline[1].path == "examples" and outline[4].path == "examples-4")
end

function M.separateApiDescriptionsScopeTheirHeadingsAndLocalLinks()
    local source = '## Examples\n\n[Example](#examples) and [Reader](#io.Reader).\n'
    for _, owner in ipairs({"first.read", "second.read"}) do
        local rendered = html.markdownHtml(source, nil, nil, owner)
        assert(rendered:has('id="' .. owner .. '.examples"'), rendered)
        assert(rendered:has('href="#' .. owner .. '.examples"'), rendered)
        assert(rendered:has("href=\"#io.Reader\""), rendered)
    end
end

function M.explicitHeadingAnchorsAreNotDuplicatedByScoping()
    local rendered = html.markdownHtml('<a id="examples"></a>\n\n## Examples\n', nil, nil, "sample")
    assert(not rendered:has("id=\"examples\""), rendered)
    local count = rendered:count("id=\"sample.examples\"")
    assert(count == 1, rendered)
end

function M.explicitLocalAliasesScopeTheirLinksAndLaterHeadings()
    local source = '<a id="usage"></a>\n\n## Examples\n\n[Alias](#usage) and [Heading](#examples).\n\n## Returns\n'
    for _, scope in ipairs({"first.read", "second.read"}) do
        local rendered = html.markdownHtml(source, nil, nil, scope)
        assert(rendered:has('id="' .. scope .. '.usage"'), rendered)
        assert(rendered:has('href="#' .. scope .. '.usage"'), rendered)
        assert(not rendered:has("href=\"#usage\""), rendered)
        assert(not rendered:has("href=\"#examples\""), rendered)
        assert(rendered:has('id="' .. scope .. '.returns"'), rendered)
    end
end

function M.generatedMemberAnchorsKeepTheirCanonicalPaths()
    local source = '<a id="sample.Reader.read"></a>\n\n### `read` _method_\n\n'
        .. '<a id="usage"></a>\n\n#### Examples\n\n[Example](#usage) and [Member](#sample.Reader.read).\n'
    local rendered = html.markdownHtml(source, nil, nil, "sample.Reader")
    assert(rendered:has("id=\"sample.Reader.read\""), rendered)
    assert(rendered:has("id=\"sample.Reader.read.usage\""), rendered)
    assert(rendered:has("href=\"#sample.Reader.read.usage\""), rendered)
    assert(rendered:has("href=\"#sample.Reader.read\""), rendered)
    local count = rendered:count("id=\"sample.Reader.read\"")
    assert(count == 1, rendered)
end

function M.overviewSectionsContainTheirHeadingsAndPreserveScopedLinks()
    local source = "## Earlier\n\nUnrelated prose.\n\n## Members\n\n"
        .. "::: api-overview\n**fields**\n\n- [`name`](#sample.name)\n:::\n\n"
        .. "[Members](#members).\n\n## Later\n"
    local rendered = html.markdownHtml(source, nil, 0, "sample")
    local section = assert(SECTIONPATTERN:find(rendered)?.:get(1), rendered)
    assert(section:has("aria-labelledby=\"sample.members\""), section)
    assert(section:has("<h2 class=\"nuppdoc-overview-title\" id=\"sample.members\">Members"), section)
    assert(section:has("<div class=\"nuppdoc-overview nuppdoc-overview-1\">"), section)
    assert(not section:has("Earlier") and not section:has("Later"), section)
    assert(not section:has("Unrelated prose"), section)
    assert(rendered:has("href=\"#sample.members\">Members</a>"), rendered)
    local count = rendered:count("id=\"sample.members\"")
    assert(count == 1, rendered)
end

function M.overviewSectionsPreserveExplicitMemberOverviewAnchors()
    local source = '<a id="sample.members-overview"></a>\n#### Members\n\n'
        .. '::: api-overview\n**fields**\n\n- [`members`](#sample.members)\n:::\n'
    local rendered = html.markdownHtml(source, nil, 0, "sample")
    assert(rendered:has("aria-labelledby=\"sample.members-overview\""), rendered)
    assert(rendered:has("class=\"nuppdoc-overview-title\" id=\"sample.members-overview\""), rendered)
    assert(rendered:has("href=\"#sample.members\"><code>members</code></a>"), rendered)
    local count = rendered:count("id=\"sample.members-overview\"")
    assert(count == 1, rendered)
end

function M.overviewsWithoutHeadingsStillHaveASection()
    local rendered = html.markdownHtml('::: api-overview\n**functions**\n\n- `run`\n:::\n')
    assert(rendered:has("<section class=\"nuppdoc-overview-section\"><div class=\"nuppdoc-overview"), rendered)
    assert(not rendered:has("aria-labelledby"), rendered)
end

function M.apiItemAnnotationsShareARowAndKeepTheirNames()
    local source = '::: api-item sample.build\n### `build` _function_\n\n'
        .. '**Read-only binding.**\n\n`@comptime` `@partition(left, right)`\n\n'
        .. 'Description.\n:::\n'
    local rendered = html.markdownHtml(source)
    local badges = assert(BADGESPATTERN:find(rendered)?.:get(1), rendered)
    assert(badges:has("data-annotation=\"binding\">Read-only binding"), badges)
    assert(badges:has("data-annotation=\"comptime\">@comptime"), badges)
    assert(badges:has("data-annotation=\"partition\">@partition(left, right)"), badges)
    assert(rendered:has("<p>Description.</p>"), rendered)
end

return M
