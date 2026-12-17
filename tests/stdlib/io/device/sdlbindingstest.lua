-- The SDL3 bindings: their layouts held to the pinned headers, the 3.4.0
-- floor, and that loading them opens no SDL3 library. NUPP_SDL3_ABI names
-- what tests/fixtures/sdl3/abi.c printed from the pinned headers; without it
-- the layout case is skipped, and NUPP_REQUIRE_SDL3 makes that a failure.
local assertions = require("assert")
local json = require("nupp.codec.json.provider")
local sdl = require("nupp.runtime.provider.sdl")
local sdlruntime = require("nupp.runtime.provider.sdlruntime")
local sdlvideo = require("nupp.runtime.provider.sdlvideo")

local M = {}

function M.layoutsMatchThePinnedHeaders()
    local path = os.getenv("NUPP_SDL3_ABI")
    if path == nil or path == "" then
        local required = os.getenv("NUPP_REQUIRE_SDL3")
        assert(required == nil or required == "", "NUPP_REQUIRE_SDL3 is set and NUPP_SDL3_ABI is not")
        assertions.suite.skip("NUPP_SDL3_ABI names no header layout probe output")
    end
    local file = assert(io.open(path, "rb"))
    local expected = assert(json.decode(file:read("*a")))
    file:close()
    local layouts = sdl.layoutinfo()
    for name, layout in pairs(sdlvideo.layoutinfo()) do
        layouts[name] = layout
    end
    for name in pairs(expected) do
        assert(name == "constants" or layouts[name] ~= nil, "the probe prints a layout the bindings lack: " .. name)
    end
    for name, actual in pairs(layouts) do
        local wanted = assert(expected[name], "missing header layout " .. name)
        assert(actual.size == wanted.size, "SDL3 ABI size mismatch: " .. name)
        assert(actual.alignment == wanted.alignment, "SDL3 ABI alignment mismatch: " .. name)
        for field, offset in pairs(actual.fields) do
            assert(wanted.fields[field] == offset, "SDL3 ABI field mismatch: " .. name .. "." .. field)
        end
    end
end

function M.constantsMatchThePinnedHeaders()
    local path = os.getenv("NUPP_SDL3_ABI")
    if path == nil or path == "" then
        local required = os.getenv("NUPP_REQUIRE_SDL3")
        assert(required == nil or required == "", "NUPP_REQUIRE_SDL3 is set and NUPP_SDL3_ABI is not")
        assertions.suite.skip("NUPP_SDL3_ABI names no header layout probe output")
    end
    local file = assert(io.open(path, "rb"))
    local expected = assert(json.decode(file:read("*a"))).constants
    file:close()
    assert(expected ~= nil, "the probe printed no constants")
    local constants = sdl.constants()
    for name in pairs(expected) do
        assert(constants[name] ~= nil, "the probe prints a constant the bindings lack: " .. name)
    end
    for name, value in pairs(constants) do
        assert(expected[name] == value, "SDL3 constant mismatch: " .. name)
    end
end

function M.theEventUnionHasSdl3sSize()
    local layout = sdl.layoutinfo().SDL_Event
    assert(layout.size == 128 and layout.alignment == 8)
    assert(layout.fields.type == 0 and layout.fields.user == 0)
end

function M.theVersionFloorIsThreeFourZero()
    assert(sdl.supported(3004000))
    assert(sdl.supported(3004022))
    assert(not sdl.supported(3002012))
    assert(not sdl.supported(4000000))
end

-- Loading the bindings and the runtime module, and pumping with nothing
-- held, opens no SDL3 library. On Linux the process's own mappings show it.
function M.aHeadlessProgramLoadsNoSdl3Library()
    assert(sdlruntime.holds(sdl.INIT_EVENTS) == 0)
    assert(sdlruntime.pump() == 0)
    assert(not sdl.isopen())
    local maps = io.open("/proc/self/maps", "rb")
    if maps ~= nil then
        local text = maps:read("*a")
        maps:close()
        assert(not text:find("libSDL3", 1, true), "a headless program mapped SDL3")
    end
end

return M
