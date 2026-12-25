local fixture = require("helpers.projectfixture")
local testAssert = fixture.testAssert
local libraries = require("nupp.compiler.project.libraries")
local fs = require("nupp.compiler.fs")
local paths = require("helpers.paths")
local project = fixture.project
local process = require("nupp.compiler.process")
local write = fixture.write
local read = fixture.read
local tempProject = fixture.tempProject
local remove = fixture.remove

local hostSystem = require("helpers.projectfixture").hostSystem
local compiledRuntimeSources = require("helpers.projectfixture").compiledRuntimeSources

local M = {}

local function writeWorkspaceFile(path, content)
    local file = assert(io.open(path, "wb"))
    assert(file:write(content))
    assert(file:close())
end

local function withProjects(manifests, body)
    local directory = assert(os.mktempdir("nupp-project-graph-"))
    local root = directory:tostring()
    local ok, problem = pcall(function()
        for name, content in pairs(manifests) do
            local path = fs.join(root, name)
            assert(os.mkdir(path))
            writeWorkspaceFile(fs.join(path, "nupp.lua"), content)
        end
        body(root)
    end)
    directory:close()
    if not ok then
        error(problem, 0)
    end
end

function M.projectDependenciesResolveOnceInDependencyOrder()
    withProjects(
        {
            a = [[return {name = "a", dependencies = {
                b = {kind = "project", path = "../b"},
                other = {kind = "project", path = "../other"},
            }}]],
            b = [[return {name = "b", dependencies = {c = {kind = "project", path = "../c"}}}]],
            c = [[return {name = "c"}]],
            other = [[return {name = "other", dependencies = {c = {kind = "project", path = "./../c"}}}]],
        },
        function(root)
            local config, reason, problem, graph = project.loadManifest(fs.join(root, "a"))
            assert(config, reason)
            testAssert.eq(problem, nil)
            testAssert.eq(#graph.order, 4)
            for index, name in ipairs({"c", "b", "other", "a"}) do
                testAssert.eq(graph.order[index].config.name, name)
            end
            testAssert.eq(config.dependencies.c, nil)
            testAssert.eq(graph.order[4].dependencies.b, fs.canonical(fs.join(root, "b")))
            testAssert.eq(graph.order[2].dependencies.c, fs.canonical(fs.join(root, "c")))
            testAssert.eq(graph.order[3].dependencies.c, graph.order[2].dependencies.c)
            local alone, why, diagnostic, closure = project.loadManifest(fs.join(root, "c"))
            assert(alone, why)
            testAssert.eq(diagnostic, nil)
            testAssert.eq(closure, nil)
        end
    )
end

function M.projectDependencyErrorsNameTheDeclaringManifest()
    local missing = [[return {name = "a", dependencies = {b = {kind = "project", path = "../b"}}}]]
    local cyclic = [[return {name = "b", dependencies = {a = {kind = "project", path = "../a"}}}]]
    local self = [[return {name = "a", dependencies = {a = {kind = "project", path = "."}}}]]
    local cases = {
        {manifests = {a = missing}, code = "NUPP0007", text = "which has no nupp.lua"},
        {
            manifests = {a = missing, b = [[return {notAManifestKey = true}]]},
            code = "NUPP0007",
            text = "whose manifest cannot be used",
            note = "notAManifestKey"
        },
        {manifests = {a = missing, b = cyclic}, code = "NUPP0008", text = "a -> b -> a", file = "../b/nupp.lua"},
        {manifests = {a = self}, code = "NUPP0008", text = "depends on itself through dependencies.a"},
    }
    for _, case in ipairs(cases) do
        withProjects(case.manifests, function(root)
            root = fs.join(root, "a")
            local config, reason, problem = project.loadManifest(root)
            testAssert.eq(config, nil)
            testAssert.eq(problem.code, case.code)
            testAssert.eq(problem.filename, case.file or "nupp.lua")
            assert(problem.msg:find(case.text, 1, true), reason)
            if case.note then
                assert(problem.notes[1]:find(case.note, 1, true), reason)
            end
            local diagnostics = {}
            testAssert.eq(project.check(root, {diagnostics = diagnostics}), 1)
            testAssert.eq(diagnostics[1].code, case.code)
            testAssert.eq(diagnostics[1].filename, problem.filename)
        end)
    end
end

function M.workspaceChecksReuseDependencyInterfaces()
    withProjects(
        {
            a = [[return {name = "a", include = {"src"}, dependencies = {b = {kind = "project", path = "../b"}}}]],
            b = [[return {name = "b", include = {"src"}, dependencies = {c = {kind = "project", path = "../c"}}}]],
            c = [[return {name = "c", include = {"src"}}]],
        },
        function(root)
            local a, b, c = fs.join(root, "a"), fs.join(root, "b"), fs.join(root, "c")
            for _, directory in ipairs({a, b, c}) do
                assert(os.mkdir(fs.join(directory, "src")))
            end
            writeWorkspaceFile(
                fs.join(a, "src/a.nupp"),
                [[
module a
local b = require("b")
export function value(): integer
    return b.value()
end
]]
            )
            writeWorkspaceFile(
                fs.join(b, "src/b.nupp"),
                [[
module b
local c = require("c")
export function value(): integer
    return c.value()
end
]]
            )
            local source = fs.join(c, "src/c.nupp")

            local function revise(value, other)
                writeWorkspaceFile(
                    source,
                    (
                        [[
module c
local function private(): integer
    return %d
end
export function value(): integer
    return private()
end
%s
]]
                    ):format(value, other or "")
                )
            end

            local function checked(compiled, reused)
                local diagnostics, produced = {}, {}
                local status = project.check(a, {diagnostics = diagnostics, produced = produced})
                testAssert.eq(status, 0, diagnostics[1] and diagnostics[1].msg)
                testAssert.eq(produced.timing.compiledModules, compiled)
                testAssert.eq(produced.timing.reusedModules, reused)
            end

            revise(21)
            checked(3, 0)
            assert(fs.exists(fs.join(b, "build/cache/interfaces.buf")))
            assert(fs.exists(fs.join(c, "build/cache/interfaces.buf")))
            checked(0, 3)
            revise(42)
            checked(1, 2)
            revise(42, "export function other(): integer return 1 end")
            checked(2, 1)
        end
    )
end

function M.workspaceImportsRequireADirectProjectDependency()
    withProjects(
        {
            a = [[return {name = "app", include = {"src"}, dependencies = {b = {kind = "project", path = "../b"}}}]],
            b = [[return {name = "bridge", include = {"src"}, dependencies = {c = {kind = "project", path = "../c"}}}]],
            c = [[return {name = "model", include = {"src"}}]],
        },
        function(root)
            local a, b, c = fs.join(root, "a"), fs.join(root, "b"), fs.join(root, "c")
            for _, directory in ipairs({a, b, c}) do
                assert(os.mkdir(fs.join(directory, "src")))
            end
            writeWorkspaceFile(
                fs.join(a, "src/a.nupp"),
                [[
module a
local model = require("c")
export const value = model.value
]]
            )
            writeWorkspaceFile(
                fs.join(b, "src/b.nupp"),
                [[
module b
local model = require("c")
export const value = model.value
]]
            )
            writeWorkspaceFile(fs.join(c, "src/c.nupp"), "module c\nexport const value = 1\n")

            local diagnostics = {}
            testAssert.eq(project.check(a, {diagnostics = diagnostics}), 1)
            local refusal = assert(diagnostics[1])
            testAssert.eq(refusal.code, "NUPP2103")
            assert(refusal.msg:find('project "model"', 1, true), refusal.msg)
            assert(refusal.notes[1]:find("app reaches model", 1, true), refusal.notes[1])
            local presented = require("nupp.tools.cli.report").diagnosticValues(diagnostics)
            local edit = presented[1].fixes[1].edits[1]
            local manifest = fs.join(a, "nupp.lua")
            testAssert.eq(fs.canonical(edit.file), fs.canonical(manifest))
            local before = assert(fs.readFile(manifest))
            local offset = edit.range.start.offset
            testAssert.eq(offset, edit.range["end"].offset)
            writeWorkspaceFile(manifest, before:sub(1, offset - 1) .. edit.newText .. before:sub(offset))
            testAssert.eq(project.check(a, {diagnostics = {}}), 0)

            writeWorkspaceFile(manifest, before)
            writeWorkspaceFile(fs.join(a, "src/c.nupp"), "module c\nexport const value = 2\n")
            local duplicate = {}
            testAssert.eq(project.check(a, {diagnostics = duplicate}), 1)
            testAssert.eq(duplicate[1].code, "NUPP1002")
            assert(duplicate[1].notes[1]:find("a/src/c.nupp (app)", 1, true), duplicate[1].notes[1])
            assert(duplicate[1].notes[2]:find("c/src/c.nupp (model)", 1, true), duplicate[1].notes[2])
        end
    )
end

-- base-passes: The bootstrap manifest uses no workspace keys yet.
function M.pinnedCoreCanReadTheBootstrapManifest()
    local config = assert(loadfile(paths.root .. "/nupp.lua"))()
    local tests = config.test or {}
    local needsWorkspaceKeys = config.workspace ~= nil or tests.dependencies ~= nil or tests.helpers ~= nil
    for _, dependency in pairs(config.dependencies or {}) do
        needsWorkspaceKeys = needsWorkspaceKeys or dependency.kind == "project"
    end
    if not needsWorkspaceKeys then
        return
    end
    -- Only run a process when the bootstrap manifest actually starts using
    -- a workspace feature. The running compiler cannot test an older pin.
    local shell = os.getenv("NUPP_TEST_SH") or "sh"
    local status, seed = process.captureIsolated({shell, paths.root .. "/scripts/toolchain", "core-seed"}, {
        cwd = paths.root,
    })
    testAssert.eq(status, 0, seed)
    seed = assert(seed:match("([^\r\n]+)%s*$"), seed)
    local runtime = fs.join(seed, hostSystem == "windows" and "runtime.exe" or "runtime")
    local empty = hostSystem == "windows" and "NUL" or "/dev/null"
    local result, output = process.captureIsolated(
        {runtime, fs.join(seed, "compiler.bundle"), empty, empty, "task", "--list",},
        {cwd = paths.root, env = {NUPP_COMPILER_ROOT = paths.root}}
    )
    assert(
        result == 0,
        "advance the native core seed in scripts/toolchain.pins (STAGE0_CORE_URL_*) to a release whose compiler reads the workspace keys in nupp.lua\n"
        .. tostring(
            output
        )
    )
end

function M.manifestValidationRejectsInvalidReferencesAndCycles()
    local missing = tempProject({
        [
            "nupp.lua"
        ] = [[
return {
   dependencies = {native = {kind = "c", sources = {"native.c"}}},
   build = {entries = {"main"}, dependencies = {"missing"}},
}
]],
    })
    local config, err = project.loadManifest(missing)
    testAssert.eq(config, nil, "unknown target dependency rejects the manifest")
    assert(err:find("references unknown dependency missing", 1, true), err)
    remove(missing)

    local cyclic = tempProject({
        [
            "nupp.lua"
        ] = [[
return {
   dependencies = {
      first = {kind = "c", dependencies = {"second"}},
      second = {kind = "c", dependencies = {"first"}},
   },
   build = {entries = {"main"}},
}
]],
    })
    config, err = project.loadManifest(cyclic)
    testAssert.eq(config, nil, "dependency cycles reject the manifest")
    assert(err:find("dependency cycle involving", 1, true), err)
    remove(cyclic)
end

function M.manifestAcceptsSeveralPkgConfigPackages()
    local valid = tempProject({
        [
            "nupp.lua"
        ] = [[
return {dependencies = {native = {kind = "c",
   pkgConfig = {"simdjson", "luajit"}}}, build = {entries = {"main"}}}
]]
    })
    local config, err = project.loadManifest(valid)
    assert(config, err)
    testAssert.eq(table.concat(config.dependencies.native.pkgConfig, ","), "simdjson,luajit")
    remove(valid)

    local invalid = tempProject({
        [
            "nupp.lua"
        ] = [[
return {dependencies = {native = {kind = "c", pkgConfig = {"simdjson", ""}}},
   build = {entries = {"main"}}}
]]
    })
    config, err = project.loadManifest(invalid)
    testAssert.eq(config, nil, "an empty package name rejects the manifest")
    assert(err:find("pkgConfig%[2%] must be a non%-empty string"), err)
    remove(invalid)
end

function M.manifestValidatesCDependencyLinkage()
    for _, linkage in ipairs({"shared", "static", "both"}) do
        local valid = tempProject({
            [
                "nupp.lua"
            ] = (
                [[
return {dependencies = {native = {kind = "c", linkage = %q}},
   build = {entries = {"main"}}}
]]
            ):format(linkage)
        })
        local config, err = project.loadManifest(valid)
        assert(config, err)
        testAssert.eq(config.dependencies.native.linkage, linkage)
        remove(valid)
    end

    local invalid = tempProject({
        [
            "nupp.lua"
        ] = [[
return {dependencies = {native = {kind = "c", linkage = "dynamic"}},
   build = {entries = {"main"}}}
]]
    })
    local config, err = project.loadManifest(invalid)
    testAssert.eq(config, nil, "an unknown C linkage rejects the manifest")
    assert(err:find('linkage must be "shared", "static", or "both"', 1, true), err)
    remove(invalid)

    local strayOutput = tempProject({
        [
            "nupp.lua"
        ] = [[
return {dependencies = {native = {kind = "c", staticOutput = "native.a"}},
   build = {entries = {"main"}}}
]]
    })
    config, err = project.loadManifest(strayOutput)
    testAssert.eq(config, nil, "a static output without static linkage rejects the manifest")
    assert(err:find('staticOutput requires linkage = "static" or "both"', 1, true), err)
    remove(strayOutput)
end

function M.manifestValidatesTypeDependenciesSeparatelyFromTargets()
    local valid = tempProject({
        [
            "nupp.lua"
        ] = [[
return {
   dependencies = {
      host = {
         kind = "types",
         format = "luacats",
         source = {
            git = "https://example.invalid/host.git",
            rev = "0123456789012345678901234567890123456789",
         },
         path = "library",
      },
   },
   build = {entries = {"main"}},
}
]],
        ["main.nupp"] = "local value = 1\n"
    })
    assert(project.loadManifest(valid), "a pinned LuaCATS dependency is valid")
    remove(valid)

    local invalid = tempProject({
        [
            "nupp.lua"
        ] = [[
return {
   dependencies = {
      host = {kind = "types", format = "teal", source = {git = "https://example.invalid/host.git", rev = "short"}},
   },
}
]]
    })
    local _, err = project.loadManifest(invalid)
    assert(err and err:find("format", 1, true), "the importer format is validated")
    remove(invalid)
end

function M.manifestValidatesTheCompileTimeLayoutTarget()
    local valid = tempProject({
        ["nupp.lua"] = [[
return {build = {entries = {"main"},
   layoutTarget = "aarch64-apple-darwin"}}
]]
    })
    local config, err = project.loadManifest(valid)
    assert(config, "a supported layout target is accepted: " .. tostring(err))
    testAssert.eq(config.build.layoutTarget, "aarch64-apple-darwin")
    local described = assert(project.describeTasks(valid, "default"))
    testAssert.eq(described.layoutTarget, "aarch64-apple-darwin", "task discovery reports the effective layout target")
    remove(valid)

    local invalid = tempProject({
        ["nupp.lua"] = [[
return {build = {entries = {"main"}, layoutTarget = "mystery-cpu"}}
]]
    })
    config, err = project.loadManifest(invalid)
    testAssert.eq(config, nil, "an unknown layout target rejects the manifest")
    assert(err:find("layoutTarget names unsupported target mystery-cpu", 1, true), err)
    assert(err:find("x86_64%-unknown%-linux%-gnu"), err)
    remove(invalid)
end

function M.manifestValidatesCrossTargetBinaryPlatforms()
    local validDir = tempProject({
        [
            "nupp.lua"
        ] = [[return {build = {kind = "binary", stub = "nupp",
         entries = {"main"}, platforms = {"x86_64-unknown-linux-gnu",
         "aarch64-apple-darwin", "x86_64-pc-windows-msvc"}}}]],
    })
    local config, err = project.loadManifest(validDir)
    assert(config, err)
    testAssert.eq(#config.build.platforms, 3, "all catalog platforms are retained")
    remove(validDir)

    local cases = {
        {platforms = "{}", message = "must not be empty"},
        {
            platforms = '{"x86_64-unknown-linux-gnu", "x86_64-unknown-linux-gnu"}',
            message = "duplicates x86_64-unknown-linux-gnu",
        },
        {platforms = '{"aarch64-unknown-linux-gnu"}', message = "unsupported binary platform"},
    }
    for _, case in ipairs(cases) do
        local dir = tempProject({
            [
                "nupp.lua"
            ] = (
                'return {build = {kind = "binary", stub = "nupp", entries = {"main"}, platforms = %s}}'
            ):format(case.platforms),
        })
        local rejected, why = project.loadManifest(dir)
        testAssert.eq(rejected, nil, "invalid cross-target manifest is rejected")
        assert(why:find(case.message, 1, true), why)
        remove(dir)
    end
end

function M.browserHostsCannotSelectNativeDistributionPlatforms()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[return {include = {"src"}, build = {kind = "binary", stub = "nupp",
            host = "browser", entries = {"main"}, outDir = "out",
            platforms = {"aarch64-apple-darwin"}}}]],
        ["src/main.nupp"] = "return 42\n",
    })
    local rejected, why = project.loadManifest(dir)
    testAssert.eq(rejected, nil, "a browser host cannot use native distribution stubs")
    assert(why:find('platforms selects native binary hosts', 1, true), why)
    write(dir .. "/nupp.lua", read(dir .. "/nupp.lua"):gsub('host = "browser"', 'host = "native"'))
    local accepted, problem = project.loadManifest(dir)
    assert(accepted, problem)
    testAssert.eq(
        project.check(dir, {
            host = "browser"
        }),
        1,
        "a check rejects the resolved host before applying a native layout"
    )

    local root = assert(require("io.internal.path").cwd()):tostring()
    local status, output = process.capture({root .. "/bin/nupp", "build", "--host", "browser"}, {cwd = dir})
    testAssert.eq(status, 1, "the command-line host override is also rejected\n" .. output)
    assert(output:find('platforms selects native binary hosts', 1, true), output)
    assert(require("io.internal.files").stat(dir .. "/out") ~= "directory", "rejection writes no build output")
    remove(dir)
end

function M.manifestRestrictsPortablePayloadOutputsToBinaryTargets()
    local validDir = tempProject({
        [
            "nupp.lua"
        ] = [[return {build = {kind = "binary", stub = "host",
         entries = {"main"}, output = "app", payloadOutput = "app.lua"}}]],
    })
    local config, err = project.loadManifest(validDir)
    assert(config, err)
    testAssert.eq(config.build.payloadOutput, "app.lua")
    remove(validDir)

    local invalidDir = tempProject({
        ["nupp.lua"] = [[return {build = {kind = "bundle", entries = {"main"},
         payloadOutput = "app.lua"}}]],
    })
    local rejected, why = project.loadManifest(invalidDir)
    testAssert.eq(rejected, nil, "a bundle cannot claim a separately stamped payload")
    assert(why:find("payloadOutput is only valid for a binary target", 1, true), why)
    remove(invalidDir)
end

function M.taskDescriptionsUseEffectiveTargetConfiguration()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[
return {
   build = {
      outDir = "out",
      entries = {"shared.main"},
      default = "other",
      targets = {
         default = {description = "The task named default"},
         other = {entries = {"other.main"}},
      },
   },
}
]],
    })
    local task, err = project.describeTasks(dir, "default")
    assert(task, err)
    testAssert.eq(task.name, "default", "named default task is queried literally")
    testAssert.eq(task.default, false, "query reports the configured default accurately")
    testAssert.eq(task.outDir, "out", "task inherits the output directory")
    testAssert.eq(task.entries[1], "shared.main", "task inherits shared entries")
    remove(dir)
end

-- The generator reads a dozen keys the build's own validation knows nothing
-- about, so a misspelling used to configure nothing and say nothing about it.
function M.aMisspelledDocsKeyIsRejectedWithTheNameItMeant()
    local function reject(target, wanted)
        local dir = tempProject({
            ["nupp.lua"] = "return {include = {\"src\"}, build = {targets = {site = " .. target .. "}}}\n"
        })
        local config, err = project.loadManifest(dir)
        testAssert.eq(config, nil, "a key that configures nothing is refused")
        assert(err:find(wanted, 1, true), wanted .. " not in: " .. tostring(err))
        remove(dir)
    end

    reject('{kind = "docs", sources = {"src"}, titel = "x"}', 'has no key "titel"; did you mean "title"?')
    reject(
        '{kind = "docs", sources = {"src"}, pages = {{titel = "x"}}}',
        'pages[1] has no key "titel"; did you mean "title"?'
    )
    reject(
        '{kind = "docs", sources = {"src"}, pages = {{glob = "docs/**.md", ' .. 'exlude = {"docs/style.md"}}}}',
        'pages[1] has no key "exlude"; did you mean "exclude"?'
    )
    -- A page names what it publishes one way or the other, and one that names
    -- neither a route nor a pattern is a page nothing can place.
    reject('{kind = "docs", sources = {"src"}, pages = {{source = "docs/x.md"}}}', 'pages[1].path must be a string')
    reject('{kind = "docs", sources = {"src"}, pages = {{glob = 1}}}', 'pages[1].glob must be an array')
    -- Nothing near enough to guess at is still named, without one.
    reject('{kind = "docs", sources = {"src"}, wibble = 1}', 'has no key "wibble"')
end

-- Retired keys are not refused by name: each fails as any key nothing reads does.
function M.retiredManifestKeysFailAsUnknownKeys()
    local function reject(manifestSource, wanted)
        local dir = tempProject({["nupp.lua"] = manifestSource})
        local config, err = project.loadManifest(dir)
        testAssert.eq(config, nil, manifestSource)
        assert(err and err:find(wanted, 1, true), wanted .. " not in: " .. tostring(err))
        remove(dir)
    end

    reject('return {include = {"src"}, strict = true}\n', 'nupp.lua has no key "strict"')
    reject(
        'return {include = {"src"}, build = {targets = {app = {kind = "modules", aotCflags = {"-O2"}}}}}\n',
        'has no key "aotCflags"'
    )
    -- One spelling for a tier range: the string form read as an exact tier and meant
    -- a maximum.
    reject(
        'return {include = {"src"}, build = {targets = {app = {kind = "modules", aot = "require", '
        .. 'aotFeatures = "avx2"}}}}\n',
        "aotFeatures must be a table"
    )
    -- A produced path is `output` everywhere a manifest names one.
    reject(
        'return {include = {"src"}, dependencies = {native = {kind = "c", out = "lib/native.so"}}}\n',
        'has no key "out"'
    )
    reject(
        'return {include = {"src"}, dependencies = {native = {kind = "c", bindings = '
        .. '{header = "native.h", out = "src/native.nupp"}}}}\n',
        'has no key "out"'
    )
    reject(
        'return {include = {"src"}, dependencies = {native = {kind = "rust"}}}\n',
        'kind must be "c", "luarocks", "types", or "project"'
    )
    reject(
        'return {include = {"src"}, build = {targets = {site = {kind = "docs", sources = {"src"}, all = true}}}}\n',
        'has no key "all"'
    )
end

function M.deliverableTargetsStillRequireAnEntry()
    local cases = {
        bundle = '{kind = "bundle"}',
        binary = '{kind = "binary", stub = "nupp"}',
        component = '{kind = "component", exports = {"app.run"}}',
    }
    for kind, target in pairs(cases) do
        local dir = tempProject({["nupp.lua"] = 'return {include = {"src"}, build = ' .. target .. '}\n',})
        local config, err = project.loadManifest(dir)
        testAssert.eq(config, nil, kind .. " without an entry is refused")
        assert(err and err:find("build.entries is required", 1, true), tostring(err))
        remove(dir)
    end
end

-- `fmt` gets the same treatment as any other manifest table: a typo names
-- itself rather than configuring nothing.
function M.fmtManifestKeyIsValidated()
    local function loadFmt(fmt)
        local dir = tempProject({["nupp.lua"] = 'return {include = {"src"}, fmt = ' .. fmt .. '}\n'})
        local config, err = project.loadManifest(dir)
        remove(dir)
        return config, err
    end

    local config = loadFmt('{methodParens = false}')
    assert(config, "a valid fmt table is accepted")
    testAssert.eq(config.fmt.methodParens, false, "and its value survives")

    local _, err = loadFmt('"off"')
    assert(err and err:find("fmt must be a table", 1, true), err)

    local _, typeErr = loadFmt('{methodParens = "no"}')
    assert(typeErr and typeErr:find("fmt.methodParens must be a boolean", 1, true), typeErr)

    local _, nameErr = loadFmt('{methodParen = false}')
    assert(nameErr and nameErr:find('fmt has no key "methodParen"; did you mean "methodParens"?', 1, true), nameErr)
end

-- A package names the edition its modules are written in, and one that names
-- none is edition 1.
function M.editionManifestKeyIsValidated()
    local edition = require("nupp.compiler.edition")

    local function load(extra)
        local dir = tempProject({["nupp.lua"] = 'return {include = {"src"}' .. extra .. '}\n'})
        local config, err = project.loadManifest(dir)
        remove(dir)
        return config, err
    end

    local absent = assert(load(""))
    testAssert.eq(absent.edition, nil, "an absent key stays absent")
    testAssert.eq(edition.of(absent), 1, "and means edition 1")
    for _, value in ipairs({1, 2}) do
        local config = assert(load(", edition = " .. value))
        testAssert.eq(edition.of(config), value, "edition " .. value .. " is accepted")
    end
    for _, value in ipairs({"3", "0", '"2"', "2.5"}) do
        local config, err = load(", edition = " .. value)
        testAssert.eq(config, nil, "edition = " .. value .. " is refused")
        assert(err and err:find("edition must be 1 or 2", 1, true), tostring(err))
    end
end

-- A docs target is still a build target, so what any target takes belongs on
-- one too. This project's declares the rocks `nupp doc` renders with.
function M.aDocsTargetKeepsTheKeysEveryTargetTakes()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[
return {
   include = {"src"},
   dependencies = {lunamark = {kind = "luarocks", rock = "lunamark",
      version = "0.6.0-1"}},
   build = {targets = {site = {
      kind = "docs", sources = {"src"}, dependencies = {"lunamark"},
      format = "both", name = "N", github = "https://example.com",
      logo = "l.svg", public = "p", customCss = "c.css",
      includePrivate = true,
      pages = {{path = "", title = "H", layout = "home", source = "i.md",
         redirects = {"old"}}, {glob = {"docs/**.md"}, base = "docs",
         exclude = {"docs/style.md"}}},
   }}},
}
]]
    })
    local config, err = project.loadManifest(dir)
    assert(config, "every documented key is accepted: " .. tostring(err))
    remove(dir)
end

function M.nativeFeatureOverridesAreValidatedAndReported()
    local function load(features)
        local dir = tempProject({
            [
                "nupp.lua"
            ] = [[
return {include = {"src"}, build = {targets = {app = {
   entries = {"main"}, nativeFeatures = ]]
            .. features
            .. [[
}}}}
]]
        })
        local config, err = project.loadManifest(dir)
        local task = config and project.describeTasks(dir, "app") or nil
        remove(dir)

        return config, err, task
    end

    local config, err, task = load("{compression = true, path = true, uuid = false}")
    assert(config, "boolean native feature overrides are accepted: " .. tostring(err))
    testAssert.eq(task.nativeFeatures.compression, true, "task reports forced inclusion")
    testAssert.eq(task.nativeFeatures.path, true, "new native providers can be forced in")
    testAssert.eq(task.nativeFeatures.uuid, false, "new native providers can be forced out")

    local _, unknown = load("{jsoon = true}")
    assert(unknown and unknown:find("nativeFeatures names no feature jsoon", 1, true), tostring(unknown))
    local _, wrongType = load("{compression = 'yes'}")
    assert(
        wrongType and wrongType:find("nativeFeatures.compression must be true or false", 1, true),
        tostring(wrongType)
    )
end

function M.manifestValidatesReloadComponents()
    local valid = tempProject({
        [
            "nupp.lua"
        ] = [[
return {build = {kind = "component", entries = {"main"}, exports = {"main.run"}, reload = true}}
]]
    })
    local config, err = project.loadManifest(valid)
    assert(config, err)
    testAssert.eq(config.build.reload, true)
    remove(valid)

    local wrongKind = tempProject({
        ["nupp.lua"] = [[
return {build = {kind = "bundle", entries = {"main"}, reload = true}}
]]
    })
    config, err = project.loadManifest(wrongKind)
    testAssert.eq(config, nil, "only a component carries the slots a session patches")
    assert(err:find("reload is only valid for a component target", 1, true), err)
    remove(wrongKind)

    -- There is no optimization level to build at, so a target that names one names a
    -- key nothing reads.
    local optimized = tempProject({
        ["nupp.lua"] = [[
return {build = {kind = "component", entries = {"main"}, reload = true, optimize = 2}}
]]
    })
    config, err = project.loadManifest(optimized)
    testAssert.eq(config, nil, "optimize is not a target key")
    assert(err:find('has no key "optimize"', 1, true), err)
    remove(optimized)

    local compiled = tempProject({
        ["nupp.lua"] = [[
return {build = {kind = "component", entries = {"main"}, reload = true, aot = "require"}}
]]
    })
    config, err = project.loadManifest(compiled)
    testAssert.eq(config, nil, "a patched Lua body is not a rebuilt kernel")
    assert(err:find("reload cannot be combined with aot", 1, true), err)
    remove(compiled)
end

function M.guestLibrariesWaitForAnImport()
    local count = 0
    local root = fixture.tempProject({["scripts/toolchain.pins"] = "OPENSSL_VERSION=1\n"})
    local config = {_guestLibraryRoot = root}
    local options = {
        getenv = function()
            return nil
        end,
        capture = function(command)
            testAssert.eq(command[2], root .. "/scripts/toolchain")
            testAssert.eq(command[3], "openssl")
            count = count + 1
            return 1, ""
        end
    }
    local bindings = libraries.resolve(root, config, options).bindings
    assert(not bindings.unknown)
    local before = libraries.fingerprint(bindings)
    for _, file in ipairs({
        "toolchain.pins",
        "c-libraries/openssl.sh",
        "c-libraries/opensslmingwarm64.conf",
        "native-libraries",
        "toolchain",
        "host-machine"
    }) do
        fixture.write(root .. "/scripts/" .. file, "changed\n")
        local after = libraries.fingerprint(libraries.resolve(root, config, options).bindings)
        assert(after ~= before, file)
        before = after
    end
    testAssert.eq(count, 0, "checking a guest without crypto must not build OpenSSL")
    assert(bindings.nuppssl.error)
    testAssert.eq(bindings.nuppssl.dependencies[1], "nuppcrypto")
    assert(bindings.nuppcrypto.error and bindings.nuppcurl.error)
    testAssert.eq(count, 1, "one lookup supplies the whole dependency group")
    options.packaged = true
    assert(rawget(libraries.resolve(root, config, options).bindings, "nuppcrypto"))
    testAssert.eq(count, 2)
    options.packaged = false
    options.getenv = function(name)
        if name == "NUPP_CRYPTO_LIBRARY" then
            return "missing"
        end
    end
    local selected = libraries.resolve(root, config, options).bindings
    assert(selected.nuppcrypto.error:find("NUPP_CRYPTO_LIBRARY=", 1, true))
    testAssert.eq(count, 2, "explicit crypto never provisions a fallback")
    fixture.remove(root)
end

function M.guestSslFindsItsCryptoDependencyInThePinnedLayout()
    local root = fs.absolute(fixture.tempProject({}))
    local windows = package.config:sub(1, 1) == "\\"
    local directory = windows and "bin" or "lib"

    local function shared(base)
        return windows and "lib" .. base .. "-3-x64.dll" or libraries.filename(base)
    end

    local function path(base)
        return fs.join(fs.join(root, directory), shared(base))
    end

    fixture.write(path("ssl"), "ssl")
    local options = {
        getenv = function()
            return nil
        end,
        capture = function()
            return 0, root .. "\n"
        end
    }
    local config = {_guestLibraryRoot = root}
    local missing = libraries.resolve(root, config, options).bindings.nuppssl
    assert(missing.error:find('requires "nuppcrypto"', 1, true), missing.error)
    fixture.write(path("crypto"), "crypto")
    local bindings = libraries.resolve(root, config, options).bindings
    testAssert.eq(bindings.nuppssl.error, nil)
    testAssert.eq(bindings.nuppcrypto.reference, path("crypto"))
    testAssert.eq(bindings.nuppssl.reference, path("ssl"))
    options.packaged = true
    local packaged = libraries.resolve(root, config, options).bindings
    testAssert.eq(packaged.nuppcrypto.reference, "@lib/" .. shared("crypto"))
    testAssert.eq(packaged.nuppssl.reference, "@lib/" .. shared("ssl"))
    fixture.remove(root)
end

function M.libraryFilenamesFollowTheSelectedTarget()
    testAssert.eq(libraries.filename("tecs-physics", "x86_64-pc-windows-gnu"), "tecs-physics.dll")
    testAssert.eq(libraries.filename("tecs-physics", "aarch64-apple-darwin"), "libtecs-physics.dylib")
    testAssert.eq(libraries.filename("tecs-physics", "aarch64-unknown-linux-gnu"), "libtecs-physics.so")
end

function M.searchesAreManifestRelativeAndNeverUseAnOldStagedCopy()
    local file = libraries.filename("physics")
    local root = fixture.tempProject({
        ["nupp.lua"] = "return {}",
        ["target/release/" .. file] = "fresh",
        ["target/debug/" .. file] = "debug",
        ["build/lib/" .. file] = "old staged copy",
    })
    local binding = libraries.resolve(root, {libraries = {physics = {search = {"target/release", "target/debug"}},}}, {
        packaged = true
    }).bindings.physics
    testAssert.eq(binding.path, fs.absolute(root .. "/target/release/" .. file))
    testAssert.eq(binding.reference, "@lib/" .. file)
    testAssert.eq(binding.error, nil)
    local project = libraries.resolve(root, {libraries = {physics = {search = {"target/debug"}}}}).bindings.physics
    testAssert.eq(project.reference, fs.absolute(root .. "/target/debug/" .. file))
    fixture.remove(root)
end

function M.exactOverridesDoNotSilentlyFallBack()
    local file = libraries.filename("physics")
    local root = fixture.tempProject({
        ["nupp.lua"] = "return {}",
        ["selected/custom.dll"] = "override",
        ["native/" .. file] = "fallback",
    })
    local config = {libraries = {physics = {env = "PHYSICS_LIBRARY", search = {"native"}}}}
    local selected = libraries.resolve(root, config, {
        getenv = function()
            return "selected/custom.dll"
        end
    }).bindings.physics
    testAssert.eq(selected.path, fs.absolute(root .. "/selected/custom.dll"))
    local missing = libraries.resolve(root, config, {
        getenv = function()
            return "missing.dll"
        end
    }).bindings.physics
    testAssert.eq(missing.path, nil)
    assert(missing.error:find("PHYSICS_LIBRARY=", 1, true), missing.error)
    assert(missing.error:find(fs.absolute(root .. "/missing.dll"), 1, true), missing.error)
    local empty = libraries.resolve(root, config, {
        getenv = function()
            return ""
        end
    }).bindings.physics
    testAssert.eq(empty.path, fs.absolute(root .. "/native/" .. file))
    fixture.remove(root)
end

function M.producerRecordsKeepTheirActualNamesAndSharedChildren()
    local root = fixture.tempProject({
        ["nupp.lua"] = "return {}",
        ["native/custom-name.dylib"] = "parent",
        ["native/child.dylib"] = "child",
        ["native/static.a"] = "archive",
    })
    local config = {
        dependencies = {
            physics = {kind = "c", library = "different", dependencies = {"child", "static"}},
            child = {kind = "c"},
            static = {kind = "c"},
        }
    }
    local records = {
        physics = {usage = "target", output = root .. "/native/custom-name.dylib"},
        child = {usage = "target", runtimeOutput = root .. "/native/child.dylib"},
        static = {usage = "target", output = root .. "/native/static.a", staticOutput = root .. "/native/static.a"},
    }
    local bindings = libraries.resolve(root, config, {dependencies = records, packaged = true}).bindings
    testAssert.eq(bindings.physics.reference, "@lib/custom-name.dylib")
    testAssert.eq(table.concat(bindings.physics.dependencies, ","), "child")
    assert(bindings.static.error:find("only static linkage", 1, true), bindings.static.error)
    testAssert.eq(
        libraries.resolve(root, config, {
            dependencies = records,
            standalone = true
        }).bindings.static.reference,
        "<default>"
    )
    records.physics.reference = "system_physics"
    testAssert.eq(
        libraries.resolve(root, config, {
            dependencies = records
        }).bindings.physics.reference,
        "system_physics"
    )
    fixture.remove(root)
end

function M.projectResolutionReadsCompletedNativeDependencyRecords()
    local root = fixture.tempProject({["nupp.lua"] = "return {}", ["native/custom.so"] = "library",})
    fixture.write(
        root .. "/build/.nupp-state.json",
        require("serde.json").encodevalue({
            dependencies = {physics = {usage = "target", output = fs.absolute(root .. "/native/custom.so")},}
        })
    )
    local binding = libraries.resolve(root, {dependencies = {physics = {kind = "c"}}}).bindings.physics
    testAssert.eq(binding.reference, fs.absolute(root .. "/native/custom.so"))
    fixture.remove(root)
end

function M.missingUnusedLibrariesRemainDeclarative()
    local root = fixture.tempProject({["nupp.lua"] = "return {}"})
    local plan = libraries.resolve(root, {libraries = {unused = {search = {"not-built"}}}})
    assert(plan.bindings.unused.error:find("not-built", 1, true), plan.bindings.unused.error)
    testAssert.eq(plan.bindings.z, nil)
    fixture.write(root .. "/native/" .. libraries.filename("parent"), "parent")
    local parent = libraries.resolve(root, {
        libraries = {
            parent = {search = {"native"}, dependencies = {"missing"}},
            missing = {search = {"not-built"}, dependencies = {"parent"}},
        }
    }).bindings.parent
    assert(parent.error:find('requires "missing"', 1, true), parent.error)
    fixture.remove(root)
end

function M.checkedCdefIdentityUsesTheResolvedLibrary()
    local parser = require("nupp.compiler.syntax.parser")
    local env = require("nupp.compiler.project.env")
    local root = fixture.tempProject({["nupp.lua"] = "return {}"})
    local configured = env.new(root, {
        cache = false,
        config = {
            _nativeLibraryBindings = {physics = {name = "physics", reference = "@lib/physical.so", dependencies = {}},}
        }
    })
    local result = parser.parse([[cdef function step(): int32 from '\112hysics'
return step]], "main.nupp")
    local diagnostics = require("helpers.fragment").check(result, "main.nupp", configured)
    testAssert.eq(#diagnostics, 0, diagnostics[1] and diagnostics[1].msg)
    local declaration = result.root[1][1]
    testAssert.eq(declaration.nativeLibraryName, "physics")
    testAssert.eq(declaration.resolvedLibrary, "@lib/physical.so")
    testAssert.eq(declaration.cdefIdentity, "function\0@lib/physical.so\0step")
    local static = env.new(root, {
        cache = false,
        config = {_nativeLibraryBindings = {physics = {name = "physics", reference = "<default>", dependencies = {}},}}
    })
    static.targetProfile = {target = "without-loader", dynamicLoader = false}
    local linked = parser.parse([[cdef function step(): int32 from "physics"]], "linked.nupp")
    testAssert.eq(#require("helpers.fragment").check(linked, "linked.nupp", static), 0)
    local literal = parser.parse([[cdef function step(): int32 from "<default>"]], "literal.nupp")
    local refused = require("helpers.fragment").check(literal, "literal.nupp", static)
    testAssert.eq(refused[1] and refused[1].code, "NUPP2904", "a literal loader name is not a static binding")
    fixture.remove(root)
end

function M.manifestsValidateLogicalLibraryNamesAndCompanions()
    local good = fixture.tempProject({
        [
            "nupp.lua"
        ] = [[return {libraries = {
        physics = {name = "tecs-physics", env = "PHYSICS_LIBRARY", search = {"target/release"}, dependencies = {"support"}},
        support = {search = {"target/release"}, dependencies = {"physics"}},
    }}]]
    })
    local config, problem = fixture.project.loadManifest(good)
    assert(config, problem)
    fixture.remove(good)
    for _, bad in ipairs({
        [[return {libraries = {["bad-name"] = {}}}]],
        [[return {libraries = {physics = {serach = {"native"}}}}]],
        [[return {libraries = {physics = {name = "../physics"}}}]],
        [[return {libraries = {physics = {env = "BAD=VARIABLE"}}}]],
        [[return {libraries = {physics = {dependencies = {"missing"}}}}]],
        [[return {libraries = {physics = {}}, dependencies = {physics = {kind = "c"}}}]],
    }) do
        local root = fixture.tempProject({["nupp.lua"] = bad})
        local value, invalid = fixture.project.loadManifest(root)
        testAssert.eq(value, nil, bad)
        assert(type(invalid) == "string", bad)
        fixture.remove(root)
    end
end

function M.nativeForeignDescriptorsUseResolvedIdentitiesAndRejectMissingInputs()
    local parser = require("nupp.compiler.syntax.parser")
    local tagged = require("nupp.compiler.vm.taggedforeign")
    local root = fixture.tempProject({["nupp.lua"] = "return {}"})
    for _, problem in ipairs({false, "missing physical library"}) do
        local env = fixture.compilerEnv.new(root, {
            cache = false,
            config = {
                _nativeLibraryBindings = {
                    physics = {
                        name = "physics",
                        reference = "@lib/physical.so",
                        dependencies = {},
                        error = problem or nil
                    }
                }
            }
        })
        local parsed = parser.parse('cdef function step(): int32 from "physics"\nreturn step()\n', "main.nupp")
        local diagnostics = require("helpers.fragment").check(parsed, "main.nupp", env)
        testAssert.eq(#diagnostics, 0, diagnostics[1] and diagnostics[1].msg)
        local call = parsed.root[1][2].exprs[1]
        local ok, descriptor = pcall(tagged.descriptor, call, call.obj.inferredType)
        if problem then
            assert(not ok and tostring(descriptor):find("NUPP2912", 1, true), tostring(descriptor))
        else
            assert(ok, descriptor)
            testAssert.eq(descriptor, "i\0@lib/physical.so\0step")
        end
    end
    fixture.remove(root)
end

-- `from "<default>"` spelled out is the loader's default library, as a `cdef
-- function` without `from` is, and never a logical library to resolve.
function M.aLiteralDefaultLibraryNameIsStillALoaderName()
    local source = 'cdef function step(): int32 from "<default>"\nreturn step()\n'
    local root = fixture.tempProject({["nupp.lua"] = 'return {include = {"src"}}', ["src/main.nupp"] = source})
    local path = root .. "/src/main.nupp"
    local parsed = require("nupp.compiler.syntax.parser").parse(source, path)
    local env = fixture.compilerEnv.new(root, {cache = false})
    local diagnostics = require("helpers.fragment").check(parsed, path, env)
    fixture.remove(root)
    testAssert.eq(#diagnostics, 0, diagnostics[1] and diagnostics[1].msg)
    local call = parsed.root[1][2].exprs[1]
    local descriptor = require("nupp.compiler.vm.taggedforeign").descriptor(call, call.obj.inferredType)
    testAssert.eq(descriptor, "i\0\0step", "the call names the loader's default library")
end

return M
