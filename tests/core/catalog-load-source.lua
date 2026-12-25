return {
    source = {
        text = [==[
local base, label = ...
local helper = require("nupp.core.catalogloadhelper")
local total = 0
for i = 1, 10 do
    total = total + i
end
local squares = {}
for _, v in ipairs({1, 2, 3}) do
    squares[#squares + 1] = v * v
end

local function counter()
    local n = 0
    return function()
        n = n + 1
        return n
    end
end

local tick = counter()
tick()
tick()
chunkGlobal = (chunkGlobal or 0) + 1
local ok, message = pcall(function()
    error("chunk raised")
end)
local words = {}
for word in ("alpha beta gamma"):gmatch("%a+") do
    words[#words + 1] = word:upper()
end

local function count(...)
    return select("#", ...)
end

return {
    total = total + base,
    squares = table.concat(squares, ","),
    ticks = tick(),
    label = label .. "!",
    global = chunkGlobal,
    caught = not ok and message,
    words = table.concat(words, " "),
    count = count(1, nil, 3),
    doubled = helper.double(21),
    extra = select("#", ...)
}
]==]
    },
    fenced = {text = "x = 1\ny = (y or 0) + 2\nreturn x + y, print == nil", sandboxed = true},
    unprintable = {text = "print(\"hidden\")", sandboxed = true},
    capturing = {text = "print(\"captured\")\nreturn string.format(\"%d\", 7), type(1)", sandboxed = true},
    ordinary = {text = "return type(1), string.format(\"%d\", 7), tostring(nil)"},
    nested = {text = "print(\"a\" .. tostring(1))", sandboxed = true},
    named = {text = "return debug.getinfo(1, \"S\").source", sandboxed = true},
}
