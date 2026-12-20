local HERE = require("helpers.paths").absoluteTests
local ROOT = HERE .. "/.."

local M = {}

local function quote(value)
    return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

local function write(path, text)
    local file = assert(io.open(path, "wb"))
    file:write(text)
    file:close()
end

local function read(path)
    local file = assert(io.open(path, "rb"))
    local text = file:read("*a")
    file:close()
    return text
end

local function temporary()
    local path = os.tmpname()
    os.remove(path)
    assert(os.execute("mkdir -p " .. quote(path)) == 0)
    return path
end

function M.helperSeedsOnlyReusableWorktreeState()
    local parent = temporary()
    local origin, task, dirtyTask = parent .. "/origin", parent .. "/task", parent .. "/dirty-task"
    assert(
        os.execute(
            (
                "mkdir -p %s/scripts %s/src %s/build/cache " .. "%s/build/nupp/tools %s/build/lib"
            ):format(quote(origin), quote(origin), quote(origin), quote(origin), quote(origin))
        ) == 0
    )
    -- The helper keeps generations and kernels in the machine's shared store
    -- through scripts/shared-cache; the store is the fixture's own, not the host's.
    for _, script in ipairs({"worktree", "shared-cache"}) do
        assert(os.execute(("cp %s/scripts/%s %s/scripts/%s"):format(quote(ROOT), script, quote(origin), script)) == 0)
        assert(os.execute("chmod +x " .. quote(origin .. "/scripts/" .. script)) == 0)
    end
    local store = "NUPP_CACHE_HOME=" .. quote(parent .. "/store") .. " "
    write(origin .. "/src/main.nupp", "return true\n")
    for _, name in ipairs({"nupp", "serde", "bytes", "io"}) do
        assert(os.execute(("mkdir -p %s/src/%s %s/build/%s"):format(quote(origin), name, quote(origin), name)) == 0)
        write(origin .. "/src/" .. name .. "/init.nupp", "return true\n")
        write(origin .. "/build/" .. name .. "/member.lua", name .. " member\n")
        write(origin .. "/build/" .. name .. ".lua", name .. " module\n")
    end
    write(origin .. "/src/warn.nupp", "return true\n")
    write(origin .. "/build/warn.lua", "warning module\n")
    write(origin .. "/src/log.nupp", "return true\n")
    write(origin .. "/build/log.lua", "checkout-owned output\n")
    write(origin .. "/build/cache/checks.buf", "compiler-cache\n")
    write(origin .. "/build/.nupp-test-times.json", '{"suites":{"slow":10}}\n')
    write(origin .. "/build/nupp/tools/main.lua", "return true\n")
    write(origin .. "/build/nupp.lua", "return true\n")
    write(origin .. "/build/lib/native", "library\n")
    write(origin .. "/build/.nupp-state.json", "{}\n")
    -- Checkout bytes are fixture data, independent of the host's Git EOL policy.
    write(origin .. "/.gitattributes", "* text eol=lf\n")
    assert(
        os.execute(
            (
                "git -C %s init -q && git -C %s config user.name Test "
                .. "&& git -C %s config user.email test@example.com && git -C %s add .gitattributes scripts src build/log.lua "
                .. "&& git -C %s commit -q -m initial"
            ):format(quote(origin), quote(origin), quote(origin), quote(origin), quote(origin))
        ) == 0
    )
    write(origin .. "/build/log.lua", "origin-built output\n")
    write(origin .. "/build/.nupp-complete", "complete\n")

    local command = (
        store .. "%s/scripts/worktree cached-worktree %s HEAD >/dev/null"
    ):format(quote(origin), quote(task))
    assert(os.execute(command) == 0, "worktree helper failed")
    assert(read(task .. "/build/cache/checks.buf") == "compiler-cache\n", "the incremental cache was not seeded")
    assert(read(task .. "/build/.nupp-test-times.json"):find('"slow":10', 1, true), "test timings were not seeded")
    assert(read(task .. "/build/nupp/tools/main.lua") == "return true\n", "a current compiler was not seeded")
    for _, name in ipairs({"serde", "bytes", "io"}) do
        assert(
            read(task .. "/build/" .. name .. "/member.lua") == name .. " member\n",
            name .. " output directory was not seeded"
        )
        assert(read(task .. "/build/" .. name .. ".lua") == name .. " module\n", name .. " flat module was not seeded")
    end
    assert(read(task .. "/build/warn.lua") == "warning module\n", "a top-level source module was not seeded")
    assert(read(task .. "/build/log.lua") == "checkout-owned output\n", "existing compiler output was overwritten")
    assert(
        os.execute(("test ! %s/src/main.nupp -nt %s/build/.nupp-complete"):format(quote(task), quote(task))) == 0,
        "the copied completion stamp remained older than a fresh checkout"
    )
    -- A current timestamp is not enough when the origin compiler was built from
    -- uncommitted source. Its incremental cache remains safe to seed, but its generated
    -- compiler must not be mistaken for output of the clean revision.
    write(origin .. "/src/main.nupp", "return false\n")
    write(origin .. "/build/.nupp-complete", "complete after dirty build\n")
    command = (store .. "%s/scripts/worktree dirty-worktree %s HEAD >/dev/null"):format(quote(origin), quote(dirtyTask))
    assert(os.execute(command) == 0, "dirty-origin worktree helper failed")
    assert(
        read(dirtyTask .. "/build/cache/checks.buf") == "compiler-cache\n",
        "a dirty origin stopped the safe incremental cache seed"
    )
    local dirtyCompiler = io.open(dirtyTask .. "/build/nupp/tools/main.lua", "rb")
    assert(not dirtyCompiler, "generated compiler output from dirty source was copied into a clean worktree")
    assert(not io.open(dirtyTask .. "/build/serde/member.lua", "rb"), "a dirty origin seeded moved compiler modules")
    assert(not io.open(dirtyTask .. "/build/warn.lua", "rb"), "a dirty origin seeded a top-level source module")

    assert(os.execute("git -C " .. quote(origin) .. " checkout -- src/main.nupp") == 0)
    assert(os.execute("mkdir -p " .. quote(origin .. "/tests")) == 0)
    write(origin .. "/tests/deal.lua", "return nil\n")
    write(origin .. "/build/.nupp-complete", "complete after a dirty resource build\n")
    local dirtyResource = parent .. "/dirty-resource"
    command = (
        store .. "%s/scripts/worktree dirty-resource %s HEAD >/dev/null"
    ):format(quote(origin), quote(dirtyResource))
    assert(os.execute(command) == 0, "dirty-resource worktree helper failed")
    assert(
        not io.open(dirtyResource .. "/build/nupp/tools/main.lua", "rb"),
        "a dirty bundled resource seeded the compiler"
    )
    os.execute(("git -C %s worktree remove --force %s >/dev/null 2>&1"):format(quote(origin), quote(dirtyResource)))
    os.execute(("git -C %s worktree remove --force %s >/dev/null 2>&1"):format(quote(origin), quote(task)))
    os.execute(("git -C %s worktree remove --force %s >/dev/null 2>&1"):format(quote(origin), quote(dirtyTask)))
    os.execute("rm -rf " .. quote(parent))
end

return M
