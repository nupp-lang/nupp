-- A JSON reader for command reports: objects, arrays, strings, numbers and
-- the three literals. Strict, so a malformed report is an error rather than a
-- silently short answer. `\u` escapes past ASCII read as `?`; nothing here
-- compares them.

local M = {}

function M.decode(text)
    local position = 1

    local function fail(what)
        error(("%s at byte %d"):format(what, position), 0)
    end

    local function skip()
        position = select(2, text:find("^[ \t\r\n]*", position)) + 1
    end

    local value

    local function str()
        position = position + 1
        local out = {}
        while true do
            local c = text:sub(position, position)
            if c == "" then
                fail("unterminated string")
            elseif c == '"' then
                position = position + 1
                return table.concat(out)
            elseif c == "\\" then
                local e = text:sub(position + 1, position + 1)
                local simple = {
                    ['"'] = '"',
                    ["\\"] = "\\",
                    ["/"] = "/",
                    b = "\b",
                    f = "\f",
                    n = "\n",
                    r = "\r",
                    t = "\t"
                }
                if simple[e] then
                    out[#out + 1] = simple[e]
                    position = position + 2
                elseif e == "u" then
                    local code = tonumber(text:sub(position + 2, position + 5), 16) or fail("bad escape")
                    out[#out + 1] = code < 128 and string.char(code) or "?"
                    position = position + 6
                else
                    fail("bad escape")
                end
            else
                out[#out + 1] = c
                position = position + 1
            end
        end
    end

    function value()
        skip()
        local c = text:sub(position, position)
        if c == "{" then
            position = position + 1
            local out = {}
            skip()
            if text:sub(position, position) == "}" then
                position = position + 1
                return out
            end
            while true do
                skip()
                if text:sub(position, position) ~= '"' then
                    fail("expected a key")
                end
                local key = str()
                skip()
                if text:sub(position, position) ~= ":" then
                    fail("expected ':'")
                end
                position = position + 1
                out[key] = value()
                skip()
                local d = text:sub(position, position)
                position = position + 1
                if d == "}" then
                    return out
                elseif d ~= "," then
                    fail("expected ',' or '}'")
                end
            end
        elseif c == "[" then
            position = position + 1
            local out = {}
            skip()
            if text:sub(position, position) == "]" then
                position = position + 1
                return out
            end
            while true do
                out[#out + 1] = value()
                skip()
                local d = text:sub(position, position)
                position = position + 1
                if d == "]" then
                    return out
                elseif d ~= "," then
                    fail("expected ',' or ']'")
                end
            end
        elseif c == '"' then
            return str()
        end
        for word, v in pairs({["true"] = true, ["false"] = false, null = M.null}) do
            if text:sub(position, position + #word - 1) == word then
                position = position + #word
                return v
            end
        end
        local number = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", position)
        if not number or number == "" then
            fail("unexpected input")
        end
        position = position + #number

        return tonumber(number)
    end

    local result = value()
    skip()
    if position <= #text then
        fail("trailing input")
    end

    return result
end

M.null = setmetatable({}, {
    __tostring = function()
        return "null"
    end
})

return M
