-- Writes `nupp.compiler.syntax.syntaxtree` and `nupp.compiler.syntax.syntaxfields`
-- from the production files in src/nupp/compiler/syntax/productions/, formatted,
-- and says whether that changed them. Run from the repository root as
-- `./bin/nupp task syntax-tree`.
local fmt = require("nupp.tools.fmt")
local generate = require("nupp.compiler.syntax.productions.generate")

local function write(path, text)
    local wanted, problems = fmt.format(text, path)
    if #problems > 0 then
        io.stderr:write("syntax-tree: " .. path .. " does not format: " .. tostring(problems[1].message) .. "\n")
        os.exit(1)
    end
    local existing = nil
    local handle = io.open(path, "rb")
    if handle then
        existing = handle:read("a")
        handle:close()
    end
    if existing == wanted then
        print("syntax-tree: " .. path .. " is current")
    else
        local out = assert(io.open(path, "wb"))
        out:write(wanted)
        out:close()
        print("syntax-tree: wrote " .. path)
    end
end

write(generate.PATH, generate.text())
write(generate.FIELDS_PATH, generate.fieldsText())
