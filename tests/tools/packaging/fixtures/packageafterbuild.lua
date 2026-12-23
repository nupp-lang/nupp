-- Builds a program that binds a library, as NUPP_PACKAGE_STEPS says: `build`
-- builds it, and `package` packages this process, then builds it. Prints how
-- the program names the library after each build: "@lib" beside its bundle,
-- "path" where this machine keeps it. Each build must reach the piece store
-- of NUPP_CACHE_HOME as a process of its own would.
local guestbuild = require("nupp.core.guestbuild")

local regex = require("regex")
local STEPPATTERN = regex.compile([[[A-Za-z]+]])

local case = guestbuild.declareProgram("tests/tools/packaging/fixtures/bindslibrary")

-- How the constants of `program` name zlib: every one the same way.
local function named(program)
    local found = nil
    for _, fn in ipairs(program.functions) do
        for _, constant in ipairs(fn.constants or {}) do
            local value = type(constant) == "table" and (constant.value or constant.text or constant.bytes) or constant
            if type(value) == "string" and value:has("libz") or type(value) == "string" and value:has("zlib") then
                local how = value:has("@lib/") and "@lib" or "path"
                assert(found == nil or found == how, "the program names the library two ways")
                found = how
            end
        end
    end

    return found or "nothing"
end

for stepmatch in STEPPATTERN:each((assert(os.getenv("NUPP_PACKAGE_STEPS")))) do
    local step = stepmatch.text
    if step == "package" then
        guestbuild.packageLibraries()
    end
    print(step .. ": " .. named(guestbuild.program(case)))
end
