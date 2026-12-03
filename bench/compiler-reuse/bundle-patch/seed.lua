local compiler = require("nupp.compiler.vm.corechunk")
local fs = require("nupp.compiler.fs")
local one = os.getenv("PATCH_SINGLE")
local names = one and {one} or {"provider", "reader", "main"}
for _, name in ipairs(names) do
    local path = "src/" .. name .. ".nupp"
    local code = assert(compiler.compileProgram(assert(fs.readFile(path)), path, "@" .. path, name, name == "main"))
    local file = assert(io.open(assert(os.getenv("PATCH_BASE")) .. "/" .. name .. ".chunk", "wb"))
    assert(file:write(code))
    assert(file:close())
end
