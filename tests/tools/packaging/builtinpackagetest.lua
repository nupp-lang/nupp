-- What a core binary's package stages of the C libraries its bundle binds.
--
-- A standard binding's library and a builtin's notices are staged beside a bundle
-- only when the bundle names the library (`@lib/FILE`): never copied in with the
-- runtime host's own sidecars, so a program that binds nothing carries nothing.
-- `nupp build --json` says which builtins a target carries. These build two core
-- binaries over a fixture builtin on the pinned ISA-L CRC library, one calling it
-- and one not. The bridge itself links no builtin's library on any platform, which
-- is read from the scripts that build it.
local json = require("testjson")
local closure = require("tools.packaging.builtinclosure")

local ROOT = require("helpers.paths").root
local FIXTURES = require("helpers.paths").absoluteTests .. "/tools/packaging/fixtures/builtinclosure"

local regex = require("regex")
local BUILDPATTERN = regex.compile([[([^/]+)$]])
local UNRELATEDPATTERN = regex.compile([[[\n\r]+$]])

local M = {}

function M.resolvesTheStandardSidecarNamedByTheBundle()
    local guestbuild = require("nupp.core.guestbuild")
    local filename = closure.platform() == "windows" and "libz.dll" or closure.filename("z")
    local relative = "lib/" .. filename
    local reference = "@" .. relative
    local path = "/pinned/" .. filename
    local lookups = 0
    local bindings = setmetatable({}, {
        __index = function(_, name)
            assert(name == "nuppzlib", name)
            lookups = lookups + 1
            return {reference = reference, path = path, notices = {"/pinned/zlib-LICENSE.txt"}}
        end,
    })
    local unreferenced = guestbuild.packagedLibraryFiles("", bindings)
    assert(next(unreferenced) == nil)
    assert(lookups == 0)
    local files, notices = guestbuild.packagedLibraryFiles(reference .. "\0", bindings)
    assert(files[relative] == path)
    assert(notices["notices/zlib-LICENSE.txt"] == "/pinned/zlib-LICENSE.txt")
    assert(lookups == 1)
end

-- What the fixture that builds a program binding a library prints after `steps`,
-- in a process of its own (packaging is for good) over the piece store `store`.
local function packaged(store, steps)
    local status, output = require(
        "nupp.compiler.process"
    ).capture(
        {
            ROOT .. "/bin/nupp",
            "run",
            require("helpers.paths").absoluteTests .. "/tools/packaging/fixtures/packageafterbuild.lua"
        },
        {env = {NUPP_CACHE_HOME = store, NUPP_PACKAGE_STEPS = steps}}
    )
    require("assert").eq(status, 0, output)

    return output
end

-- A process may build a guest program before it packages one, as a test worker
-- does: the package then binds the libraries beside its bundle, and takes no
-- piece, of this process or an earlier one, that names where this machine keeps
-- them. The second process's first build is all kept pieces.
function M.aPackageTakesNoPieceOfAnUnpackagedBuild()
    local fs = require("nupp.compiler.fs")
    local store = os.tmpname()
    os.remove(store)
    assert(fs.mkdir(store))
    local ok, problem = pcall(function()
        require("assert").eq(packaged(store, "build"), "build: path\n")
        require("assert").eq(packaged(store, "build package package"), "build: path\npackage: @lib\npackage: @lib\n")
    end)
    os.remove(store, true)
    assert(ok, problem)
end

-- The fixture builtin: the closure fixtures' `crcfixture` module over nuppcrc.
local ENTRY = {
    modules = {"crcfixture", "crcfixture.*"},
    owned = {},
    libraries = {{name = "nuppcrc", file = "nupp_crc", notices = {"ISA-L-LICENSE.txt", "ISA-L-CRC-LICENSE.txt"}}},
    hosts = {"native"},
}

local function read(path)
    local file = io.open(path, "rb")
    if file == nil then
        return nil
    end
    local text = file:read("*a")
    file:close()

    return text
end

local function write(path, text)
    local file = assert(io.open(path, "wb"))
    file:write(text)
    file:close()
end

local function quote(text)
    return "'" .. tostring(text):replace("'", "'\\''") .. "'"
end

local function capture(command)
    local pipe = assert(io.popen(command))
    local text = pipe:read("*a")
    local ok, _, code = pipe:close()

    return text, ok == true or ok == 0 or code == 0
end

local function scratch()
    local directory = os.tmpname()
    os.remove(directory)
    capture("mkdir -p " .. quote(directory))

    return directory
end

local function project(name)
    local directory = scratch()
    capture("cp -R " .. quote(FIXTURES .. "/" .. name) .. "/. " .. quote(directory))

    return directory
end

local function generation(directory, report)
    local artifact = directory .. "/" .. report.artifact

    return assert(closure.generationOf(artifact), "no package generation for " .. artifact)
end

local function fixture()
    local path = scratch() .. "/builtins.json"
    write(path, json.encode({crcfixture = ENTRY}))

    return path
end

function M.identicalProjectsReuseTheProgramBeforeLowering()
    local why = closure.unavailable()
    if why then
        return require("assert").suite.skip(why)
    end
    local dir = scratch()

    local function build(copy, options)
        local command = "cd " .. quote(
            dir .. "/" .. copy
        ) .. " && env NUPP_GUEST_PROGRESS=1 NUPP_CACHE_HOME=" .. quote(
            dir .. "/cache"
        ) .. " " .. (options or "") .. " " .. quote(ROOT .. "/bin/nupp") .. " build --json > report.json 2> progress"
        local output, ok = capture(command)
        local progress = read(dir .. "/" .. copy .. "/progress") or output
        assert(ok, progress)
        local report = json.decode(assert(read(dir .. "/" .. copy .. "/report.json")))
        local generationDir = generation(dir .. "/" .. copy, report)

        return assert(read(generationDir .. "/" .. BUILDPATTERN:find(report.artifact)?.:get(1) .. ".bundle")), progress
    end

    local unrelated, created = capture("mktemp -d " .. quote(ROOT .. "/build/packaging-reuse-XXXXXX"))
    assert(created, unrelated)
    unrelated = UNRELATEDPATTERN:replace(unrelated, "")
    local ok, err = pcall(function()
        local _, made = capture("mkdir -p " .. quote(dir .. "/cache"))
        assert(made)
        for _, copy in ipairs({"one", "longer-copy"}) do
            local _, copied = capture("cp -R " .. quote(FIXTURES .. "/hello") .. " " .. quote(dir .. "/" .. copy))
            assert(copied)
        end
        local first = build("one")
        -- Another package writes generated code while both projects are unchanged.
        write(require("nupp.compiler.fs").fromShell(unrelated) .. "/generated.lua", "return 42")
        local again, progress = build("longer-copy")
        assert(again == first and progress:has("0 modules lowered"), progress)
        write(dir .. "/longer-copy/src/main.nupp", 'print("different")\n')
        local changed, rebuild = build("longer-copy")
        assert(changed ~= first and not rebuild:has("0 modules lowered"), rebuild)
        assert(build("longer-copy", "NUPP_GUEST_PIECE_STORE=0") == changed)
    end)
    capture("rm -rf " .. quote(dir) .. " " .. quote(unrelated))
    assert(ok, err)
end

function M.aBundleThatBindsTheLibraryStagesItWithItsNotices()
    local why = closure.unavailable()
    if why then
        return require("assert").suite.skip(why)
    end
    local directory = project("uses")
    local report, built, errors = closure.build(directory, "", fixture())
    assert(built, errors:sub(-2000))
    local at = generation(directory, report)
    local crc = closure.filename("nupp_crc", at)
    assert(read(at .. "/lib/" .. crc), "the CRC library is staged")
    assert(
        read(at .. "/notices/ISA-L-LICENSE.txt") and read(at .. "/notices/ISA-L-CRC-LICENSE.txt"),
        "with its notices"
    )
    assert(read(at .. "/runtime") or read(at .. "/runtime.exe"), "beside the runtime")
    local text = capture(quote(directory .. "/" .. report.artifact))
    assert(text:has("907060870"), "the program calls the library: " .. text)
    assert(#report.builtins == 1, json.encode(report.builtins))
    local carried = report.builtins[1]
    assert(carried.name == "crcfixture")
    assert(#carried.modules == 1 and carried.modules[1] == "crcfixture", json.encode(carried.modules))
    assert(#carried.libraries == 1, json.encode(carried.libraries))
    assert(carried.libraries[1].library == "nuppcrc" and carried.libraries[1].file == "lib/" .. crc)
    local libraryBytes = #read(at .. "/lib/" .. crc)
    assert(carried.libraries[1].bytes == libraryBytes, json.encode(carried.libraries[1]))
    assert(#carried.notices == 2, json.encode(carried.notices))
    local noticeBytes = #read(at .. "/notices/ISA-L-LICENSE.txt") + #read(at .. "/notices/ISA-L-CRC-LICENSE.txt")
    assert(carried.bytes == libraryBytes + noticeBytes, json.encode(carried))
    assert(json.isArray(report.without) and #report.without == 0, json.encode(report.without))
    capture("rm -rf " .. quote(directory))
end

function M.aBundleThatBindsNothingStagesNoneOfIt()
    local why = closure.unavailable()
    if why then
        return require("assert").suite.skip(why)
    end
    local directory = project("hello")
    local report, built, errors = closure.build(directory, "", fixture())
    assert(built, errors:sub(-2000))
    local at = generation(directory, report)
    -- Neither the CRC library, which the compiler beside the runtime also
    -- binds, nor zlib's, which only the standard binding stages.
    for _, base in ipairs({"nupp_crc", "z"}) do
        for _, file in ipairs(closure.filenames(base)) do
            assert(read(at .. "/lib/" .. file) == nil, file .. " is not staged")
        end
    end
    assert(read(at .. "/notices/ISA-L-LICENSE.txt") == nil, "nor its notice")
    -- The runtime's own sidecars still are.
    assert(read(at .. "/runtime") or read(at .. "/runtime.exe"), "the runtime is staged")
    assert(json.isArray(report.builtins) and #report.builtins == 0, json.encode(report.builtins))
    local artifact = directory .. "/" .. report.artifact
    if closure.platform() == "windows" then
        local executable = assert(read(artifact), "the Windows application is staged")
        assert(executable:sub(1, 2) == "MZ", "the application starts outside Git Bash")
    end
    local text = capture(quote(artifact))
    assert(text:has("hello"), text)
    capture("rm -rf " .. quote(directory))
end

function M.theReportFieldsAreInTheSchema()
    local text = capture(quote(ROOT .. "/bin/nupp") .. " build --schema")
    local schema = json.decode(text)
    assert(schema.properties.builtins and schema.properties.builtins.items.required, "builtins is documented")
    assert(schema.properties.without and schema.properties.without.items.type == "string", "without is documented")
end

-- Every registered builtin's library, as its logical name and file base name.
local function registeredLibraries()
    local found = {}
    for _, builtin in pairs(require("nupp.compiler.project.builtins").REGISTRY) do
        for _, library in ipairs(builtin.libraries) do
            found[#found + 1] = library
        end
    end
    -- The fixture's library stands in until a real one is registered, so the
    -- reading below is shown to look for something.
    found[#found + 1] = {name = "nuppseeded", file = "nupp_seeded"}

    return found
end

function M.theBridgeLinksNoBuiltinLibrary()
    local scripts = {
        "scripts/core-bridge",
        "scripts/core-bridge-windows.sh",
        "scripts/core-http-linux-sdk.sh",
        "scripts/core-http-windows-sdk.sh",
    }
    for _, script in ipairs(scripts) do
        local text = read(ROOT .. "/" .. script)
        if text ~= nil then
            for _, library in ipairs(registeredLibraries()) do
                for _, name in ipairs({library.name, library.file}) do
                    assert(not text:has(name), script .. " names builtin library " .. name)
                end
            end
        end
    end
end

function M.theBridgeRefusesToStageABuiltinsLibrary()
    if package.config:sub(1, 1) == "\\" then
        return require("assert").suite.skip("the refusal is read by sh from POSIX paths")
    end
    local directory = scratch()
    local registry = directory .. "/builtins.nupp"
    write(
        registry,
        table.concat(
            {
                "-- A seeded registry for the bridge's refusal.",
                "export const REGISTRY = {",
                "    seeded = {",
                '        modules = {"seeded"},',
                '        libraries = {{name = "nuppseeded", file = "nupp_seeded", notices = {"seeded-LICENSE.txt"}}},',
                "    },",
                "}",
                "",
            },
            "\n"
        )
    )
    local check = "sh " .. quote(
        ROOT .. "/scripts/core-bridge-builtins"
    ) .. " " .. quote(directory .. "/stage") .. " " .. quote(registry) .. " 2>&1"
    capture("mkdir -p " .. quote(directory .. "/stage/lib") .. " " .. quote(directory .. "/stage/notices"))
    write(directory .. "/stage/lib/libuv.dylib", "")
    local text, ok = capture(check)
    assert(ok, "a stage with no builtin library passes: " .. text)
    write(directory .. "/stage/lib/" .. closure.filename("nupp_seeded"), "")
    text, ok = capture(check)
    assert(not ok and text:has("lib/" .. closure.filename("nupp_seeded")), text)
    os.remove(directory .. "/stage/lib/" .. closure.filename("nupp_seeded"))
    write(directory .. "/stage/notices/seeded-LICENSE.txt", "")
    text, ok = capture(check)
    assert(not ok and text:has("notices/seeded-LICENSE.txt"), text)
    -- The real registry passes over what this checkout's bridge staged.
    local bridge = ROOT .. "/build/c-core-bridge"
    if read(bridge .. "/nupp-core") ~= nil then
        text, ok = capture("sh " .. quote(ROOT .. "/scripts/core-bridge-builtins") .. " " .. quote(bridge) .. " 2>&1")
        assert(ok, text)
    end
    capture("rm -rf " .. quote(directory))
end

return M
