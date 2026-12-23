local compiler = require("nupp.compiler.vm.corechunk")
local fs = require("nupp.compiler.fs")

local regex = require("regex")
local EMITPATTERN = regex.compile([[[\n\r]+]])
local name = "nupp.compiler.check.unused"
local path = "src/nupp/compiler/check/unused.nupp"
local root = assert(os.getenv("NUPP_COMPILER_ROOT"))

local function emit(outPath)
    local text = assert(fs.readFile(root .. "/" .. path))
    local code = assert(compiler.compileProgram(text, path, "@" .. path, name, false))
    local out = assert(io.open(outPath .. ".tmp", "wb"))
    assert(out:write(code))
    assert(out:close())
    assert(os.rename(outPath .. ".tmp", outPath))
end

local once = os.getenv("NUPP_BENCH_CHUNK_OUT")
if once then
    emit(once)
else
    io.stdout:write("ready\n")
    io.stdout:flush()
    for outPath in io.lines() do
        local ok, problem = pcall(emit, outPath)
        if ok then
            io.stdout:write("done\n")
        else
            io.stdout:write("refused ", EMITPATTERN:replace(tostring(problem), " "), "\n")
        end
        io.stdout:flush()
    end
end
