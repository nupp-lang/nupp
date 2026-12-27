-- A word `.nupp` source reserves can't name anything in it. The pinned seed
-- builds the first compiler and may be older than the reservation, so it
-- accepts such a name, and only the compiler it builds refuses it.
--
-- The words come from the lexer, and a small tokenizer decides whether each
-- one stands where the grammar has it. Only lines the change added are held
-- to this.
local change = dofile("scripts/authorchecks/change.lua")
local M = {}
local lexer = "src/nupp/compiler/syntax/lexer.nupp"

--- The words the lexer source `text` reserves beyond Lua's, as a set, or nil
--- when it does not list them the way this reads.
function M.words(text)
    local listed = text:match('const RESERVED[^\n]*\nfor word in %("([^"]*)"%)')
    if not listed then
        return nil
    end
    local words = {}
    for word in listed:gmatch("%S+") do
        words[word] = true
    end

    return words
end

--- The names and operators of `text`, each `{text = T, line = N}`. A string or
--- a number is one token of text `""`, and a comment is none.
function M.tokens(text)
    local tokens = {}
    local at, line = 1, 1

    local function add(token)
        tokens[#tokens + 1] = {text = token, line = line}
    end

    -- Moves past the bytes up to `last`, counting their lines.
    local function past(last)
        for _ in text:sub(at, last):gmatch("\n") do
            line = line + 1
        end
        at = last + 1
    end

    -- Where the long bracket that opens at `from` ends, or nil when none does.
    local function long(from)
        local level = text:match("^%[(=*)%[", from)
        if not level then
            return nil
        end
        local _, last = text:find("]" .. level .. "]", from, true)

        return last or #text
    end

    while at <= #text do
        local byte = text:sub(at, at)
        local name = text:match("^[%a_][%w_]*", at)
        if name then
            add(name)
            at = at + #name
        elseif byte:match("%s") then
            past(at)
        elseif text:sub(at, at + 1) == "--" then
            past(long(at + 2) or (text:find("\n", at, true) or #text + 1) - 1)
        elseif byte == "[" and long(at) then
            add("")
            past(long(at))
        elseif byte == '"' or byte == "'" or byte == "`" then
            add("")
            local last = at + 1
            while last <= #text and text:sub(last, last) ~= byte do
                last = last + (text:sub(last, last) == "\\" and 2 or 1)
            end
            past(math.min(last, #text))
        elseif byte:match("%d") then
            add("")
            at = at + #text:match("^[%w_]+", at)
        else
            local pair = text:match("^[=~<>]=", at) or text:match("^%->", at) or text:match("^%.%.+", at) or byte
            add(pair)
            at = at + #pair
        end
    end

    return tokens
end

-- What a declaration's word is followed by: the name it declares.
local DECLARES = {interface = true, sealed = true, struct = true}

-- What follows a name that is used, assigned, annotated or listed, and never a
-- word that opens a statement or an expression.
local AFTER_NAME = {}
for token in ("= == ~= < > <= >= + * / % ^ | & , . .. : ? ) ] and or then do in"):gmatch("%S+") do
    AFTER_NAME[token] = true
end

-- What comes before the name of a local, a function or a loop's variable.
local BEFORE_NAME = {["local"] = true, const = true, ["function"] = true, ["for"] = true}

--- Whether the reserved `word` between tokens `before` and `after` is a name.
local function named(word, before, after)
    if before == "." then
        return true
    elseif DECLARES[word] then
        return after:match("^[%a_]") == nil or AFTER_NAME[after] == true
    elseif word == "export" and after == "=" then
        -- `export = value` is a statement, and `{export = value}` is a field.
        return before == "{" or before == "," or BEFORE_NAME[before] == true
    end

    return BEFORE_NAME[before] == true or AFTER_NAME[after] == true
end

--- The reserved words `text` uses as names, each `{word = W, line = N}`.
function M.names(text, words)
    local found = {}
    local tokens = M.tokens(text)
    for index, token in ipairs(tokens) do
        if words[token.text] then
            local before = index > 1 and tokens[index - 1].text or ""
            local after = index < #tokens and tokens[index + 1].text or ""
            if named(token.text, before, after) then
                found[#found + 1] = {word = token.text, line = token.line}
            end
        end
    end

    return found
end

function M.check(c, ctx)
    local source = c.head(lexer)
    local words = source and M.words(source)
    if not words then
        return {problems = {"Could not read the reserved words from " .. lexer}}
    end
    local problems = {}
    for _, file in ipairs(c.files) do
        local path = file.path
        -- A fixture may hold a mistake on purpose.
        if path
            and #file.added > 0
            and (path:match("^src/.+%.nupp$") or path:match("^tests/.+%.nupp$"))
            and not path:match("^tests/fixtures/")
        then
            if ctx.over() then
                ctx.skip(path)
            else
                local added = change.addedSet(file)
                for _, use in ipairs(M.names(c.head(path) or "", words)) do
                    if added[use.line] then
                        problems[
                            #problems + 1
                        ] = (
                            "%s:%d: `%s` is a reserved word; rename it, or write a table key as [\"%s\"]"
                        ):format(path, use.line, use.word, use.word)
                    end
                end
            end
        end
    end

    return {problems = problems}
end

return M
