-- The SDL3 window provider. The cases that open a window need an SDL3 library:
-- NUPP_SDL3_LIBRARY names it, and without it they are skipped.
-- NUPP_REQUIRE_SDL3 makes that a failure. A host with no display server, or
-- with SDL_VIDEODRIVER=dummy, is the case they cover: opening must raise and
-- must not hang, and must leave nothing held.
local assert2 = require("assert")
local native = require("nupp.runtime.provider.nativewindow")
local sdl = require("nupp.runtime.provider.sdl")
local sdlruntime = require("nupp.runtime.provider.sdlruntime")
local surfaces = require("nupp.window.surfaces")
local window = require("io.window")

local M = {}

local function rejects(body, message)
    local ok, problem = pcall(body)
    assert2(not ok, "expected rejection containing " .. message)
    assert2(tostring(problem):find(message, 1, true), tostring(problem))
end

local function needsLibrary()
    local path = os.getenv("NUPP_SDL3_LIBRARY")
    if path == nil or path == "" then
        local required = os.getenv("NUPP_REQUIRE_SDL3")
        assert2(required == nil or required == "", "NUPP_REQUIRE_SDL3 is set and NUPP_SDL3_LIBRARY is not")
        assert2.suite.skip("NUPP_SDL3_LIBRARY names no SDL3 library")
    end
end

function M.eachVideoDriverGetsItsSurfaceSourceTag()
    assert2(native.platformtag("cocoa") == surfaces.METAL)
    assert2(native.platformtag("windows") == surfaces.WIN32)
    assert2(native.platformtag("x11") == surfaces.XLIB)
    assert2(native.platformtag("wayland") == surfaces.WAYLAND)
end

function M.aVideoDriverTheTableHasNoRowForIsRejected()
    rejects(function()
        native.platformtag("dummy")
    end, "dummy video driver has no surface source")
    rejects(function()
        native.platformtag(nil)
    end, "has no surface source")
    rejects(function()
        native.platformtag("offscreen")
    end, "offscreen")
end

function M.logicalSizeIsThePixelSizeOverTheScaleRounded()
    assert2(native.logicalsize(200, 2.0) == 100)
    assert2(native.logicalsize(301, 2.0) == 151)
    assert2(native.logicalsize(100, 1.5) == 67)
end

function M.aProgramThatOpensNoWindowLoadsNoSdl3Library()
    assert2(not sdl.isopen(), "requiring io.window opened SDL3")
    assert2(sdlruntime.holds(sdl.INIT_VIDEO) == 0)
    assert2(window.close ~= nil)
end

function M.openRaisesWithoutAPresentableDisplayAndHoldsNothing()
    needsLibrary()
    local started = os.clock()
    local ok, problem = pcall(native.provider.open, {})
    assert2(os.clock() - started < 30, "open did not return promptly")
    if ok then
        -- A host with a real display (a Windows or macOS runner) opens the
        -- window: closing it must give back everything it held.
        window.close(problem)
        assert2(sdlruntime.holds(sdl.INIT_VIDEO) == 0, "closing kept the video subsystem")
        assert2(surfaces.acquire() == nil, "closing left a surface source")
        return
    end
    local text = tostring(problem)
    if os.getenv("SDL_VIDEODRIVER") == "dummy" then
        -- A window was created and then refused: the driver has no surface source.
        assert2(text:find("dummy video driver has no surface source", 1, true), text)
    else
        assert2(text:find("could not initialize subsystems", 1, true), text)
    end
    -- And a second open fails the same way, so the first one cleaned up.
    local again, second = pcall(native.provider.open, {})
    assert2(not again and tostring(second) == text, tostring(second))
    assert2(sdlruntime.holds(sdl.INIT_VIDEO) == 0, "a failed open kept the video subsystem")
    assert2(surfaces.acquire() == nil, "a failed open left a surface source")
end

return M
