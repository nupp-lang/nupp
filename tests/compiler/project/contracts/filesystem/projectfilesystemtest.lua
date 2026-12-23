local fixture = require("helpers.projectfixture")
local providerState = require("helpers.providerstate")
local testAssert = fixture.testAssert
local process = fixture.process
local fs = fixture.fs
local write = fixture.write
local read = fixture.read
local tempProject = fixture.tempProject
local remove = fixture.remove

local hostSystem = require("helpers.projectfixture").hostSystem
local compiledRuntimeSources = require("helpers.projectfixture").compiledRuntimeSources

local regex = require("regex")
local CANONICALPATHSFOLLOWLINKSANDKEEPMISSINGONESOBSERVABLEPATTERN = regex.compile([[^[A-Za-z]:/]])

local M = {}

function M.projectFixturesWriteNestedPathsLiterally()
    local name = "reader's files/nested/input.bin"
    local dir = tempProject({[name] = "a\0b", ["reader's files/empty"] = ""})
    testAssert.eq(read(dir .. "/" .. name), "a\0b")
    testAssert.eq(read(dir .. "/reader's files/empty"), "")
    write(dir .. "/" .. name, "new")
    testAssert.eq(read(dir .. "/" .. name), "new")
    remove(dir)
    testAssert.eq(fs.exists(dir), false)
end

function M.canonicalPathsFollowLinksAndKeepMissingOnesObservable()
    local dir = tempProject({["real/file.txt"] = "x\n"})
    local real = fs.canonical(dir .. "/real/file.txt")
    assert(
        real:sub(1, 1) == "/" or CANONICALPATHSFOLLOWLINKSANDKEEPMISSINGONESOBSERVABLEPATTERN:test(real),
        "a canonical path is absolute: " .. real
    )
    assert(read(real) == "x\n", "the canonical path names the same file")
    testAssert.eq(fs.canonical(dir .. "/real/../real/./file.txt"), real, "dot segments are resolved")
    local missing = fs.canonical(dir .. "/real/absent.txt")
    testAssert.eq(missing, fs.absolute(dir .. "/real/absent.txt"), "a missing path keeps its absolute spelling")
    if hostSystem ~= "windows" then
        testAssert.eq(process.run({"ln", "-s", "real", dir .. "/link"}), 0)
        testAssert.eq(fs.canonical(dir .. "/link/file.txt"), real, "a symbolic link is followed")
        local _, printed = process.capture({"realpath", dir .. "/link/file.txt"})
        testAssert.eq(real, (printed:trimend()), "the answer agrees with realpath")
        testAssert.eq(
            fs.canonical(dir .. "/link/absent.txt"),
            fs.absolute(dir .. "/link/absent.txt"),
            "a missing path behind a link keeps its spelling"
        )
    end
    remove(dir)
end

function M.lexicalRootsRemainAbsolute()
    testAssert.eq(fs.normalize("/"), "/", "the POSIX root survives normalization")
    testAssert.eq(fs.join("ignored", "/"), "/", "a joined POSIX root replaces its left side")
    testAssert.eq(fs.absolute("/"), "/", "the POSIX root does not become the working directory")
    testAssert.eq(fs.dirname("/file"), "/", "a file directly under the POSIX root has the root as its parent")
    testAssert.eq(fs.normalize("C:\\"), "C:/", "a drive root survives normalization")
    testAssert.eq(fs.join("ignored", "C:/"), "C:/", "a joined drive root replaces its left side")
    testAssert.eq(fs.absolute("C:/"), "C:/", "a drive root remains absolute")
    testAssert.eq(fs.dirname("C:/file"), "C:/", "a file directly under a drive root has that root as its parent")
end

-- base-passes: the allocation shortcut must keep the lexical path rules.
function M.cleanPathsAndDotComponentsKeepTheirMeaning()
    for _, path in ipairs({"/a/file.nupp", "D:/foo/a.b", "/a/.hidden/...", "c:/a/b.c/..extension"}) do
        testAssert.eq(fs.normalize(path), path)
        testAssert.eq(fs.absolute(path), path)
    end
    testAssert.eq(fs.normalize("a\\b//./c/"), "a/b/c")
    testAssert.eq(fs.normalize("./a/../b"), "a/../b")
    testAssert.eq(fs.absolute("/a/b/.."), "/a")
    testAssert.eq(fs.absolute("D:/a/../b/."), "D:/b")
    testAssert.eq(fs.absolute("/../a"), "/a")
    testAssert.eq(fs.absolute("./a//b/../c"), fs.absolute("a/c"))
end

function M.fileWalksStopAtSymbolicLinkCycles()
    if hostSystem == "windows" then
        return
    end
    local dir = tempProject({["root/value.txt"] = "value\n"})
    testAssert.eq(process.run({"ln", "-s", ".", dir .. "/root/again"}), 0, "the cycle is created")
    local listed = fs.listFiles(dir .. "/root")
    testAssert.eq(#listed, 1, "a link to an ancestor is not walked again")
    testAssert.eq(listed[1], dir .. "/root/value.txt", "the ordinary file remains visible")
    remove(dir)
end

function M.fileWalksTreatMissingDirectoriesAsEmpty()
    local dir = tempProject({["present/value.txt"] = "value\n"})
    local name = "nupp.compiler.fs"
    local load = providerState.instance({[name] = true}, {
        ["io.internal.files"] = {
            list = function()
                error("the caller must open directories through os.list")
            end,
        },
    })
    local ok, problem = pcall(function()
        local publicFs = load(name)
        local missing = dir .. "/absent"
        testAssert.eq(publicFs.children(missing)(), nil)
        testAssert.eq(#publicFs.listFiles(missing), 0)
        testAssert.eq(#publicFs.listFiles(dir .. "/present"), 1)
    end)
    remove(dir)
    assert(ok, problem)
end

function M.stagedWritesKeepTheDestinationAfterStreamFailures()
    local loaded = package.loaded["nupp.compiler.fs"]
    local open = io.open
    local dir = tempProject({output = "old\n"})
    local failureAt = "write"
    local ok, failure = pcall(function()
        io.open = function(path, mode)
            if mode ~= "wb" then
                return open(path, mode)
            end
            local closes = 0
            local stream = {}
            function stream:write()
                if failureAt == "write" then
                    return nil, "simulated write failure"
                end

                return self
            end

            function stream:close()
                closes = closes + 1
                if failureAt == "close" and closes == 1 then
                    return nil, "simulated close failure"
                end

                return true
            end

            return stream
        end
        package.loaded["nupp.compiler.fs"] = nil
        local isolated = require("nupp.compiler.fs")
        local wrote, reason = isolated.writeFile(dir .. "/output", "new\n")
        testAssert.eq(wrote, nil, "a failed stream write is reported")
        testAssert.eq(reason, "simulated write failure", "the write failure is retained")
        testAssert.eq(read(dir .. "/output"), "old\n", "a failed stream write publishes nothing")

        failureAt = "close"
        wrote, reason = isolated.writeFile(dir .. "/output", "new\n")
        testAssert.eq(wrote, nil, "a failed stream close is reported")
        testAssert.eq(reason, "simulated close failure", "the close failure is retained")
        testAssert.eq(read(dir .. "/output"), "old\n", "a failed stream close publishes nothing")
    end)
    io.open = open
    package.loaded["nupp.compiler.fs"] = loaded
    remove(dir)
    if not ok then
        error(failure, 0)
    end
end

return M
