-- Repository paths stay independent of a suite's subject directory.
local regex = require("regex")
local TESTSPATTERN = regex.compile([[(?s)^(.*)/helpers/paths\.lua$]])

local source = (debug.getinfo(1, "S").source:cutprefix("@")):replace("\\", "/")
local tests = assert(TESTSPATTERN:find(source)?.:get(1))
local fs = require("nupp.compiler.fs")
return {tests = tests, absoluteTests = fs.absolute(tests), root = fs.absolute(tests .. "/..")}
