local codec = require("nupp.compiler.project.nativeplaincodec")

local input = assert(io.open(arg[1], "rb"))
local facts = codec.decode(assert(input:read("*a")))
assert(input:close())

local output = assert(io.open(arg[2], "wb"))
assert(output:write(codec.encode(facts, true)))
assert(output:close())
