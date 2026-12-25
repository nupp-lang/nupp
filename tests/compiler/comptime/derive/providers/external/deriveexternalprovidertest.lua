local fixture = require("helpers.deriveprovider")
local NUPP = fixture.NUPP
local STRICT = fixture.STRICT

local M = {}

-- The same example, checked and run from a directory it is not under, so it has no
-- module name. Its helper named its own module through that missing name, so the
-- provider was refused with NUPP2809 and the record never gained `label` (ER-018).
function M.runsAProviderNamingItsOwnModuleFromOutsideTheProject()
    local function scratch()
        local dir = os.tmpname()
        os.remove(dir)
        assert(require("nupp.compiler.fs").mkdir(dir))
        return dir
    end

    local home, elsewhere = scratch(), scratch()
    local source = assert(io.open(STRICT.custom, "rb")):read("*a")
    local file = assert(io.open(home .. "/main.nupp", "wb"))
    file:write(source)
    file:close()
    local path = home .. "/main.nupp"
    local incli = require("helpers.incli")
    local checked, _, _, checkOutput = incli.run({"check", path}, {cwd = elsewhere})
    local status, output = incli.run({"run", path}, {cwd = elsewhere})
    require("helpers.scratchdir").remove(home)
    require("helpers.scratchdir").remove(elsewhere)
    assert(checked == 0, "the example checks from outside its directory:\n" .. checkOutput)
    assert(status == 0 and output == "<User>\n", "the example runs from outside its directory:\n" .. output)
end

return M
