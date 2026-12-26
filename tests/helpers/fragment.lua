-- The checker, as the tests reach it.
--
-- A test source is a fragment rather than a program. It binds what the case is
-- about and stops: it does not return its module, does not use what it declares,
-- calls a helper to see that the call checks rather than for the answer, and
-- shadows names it has no use for on purpose. Those are the two lints that ask a
-- file to be a whole program, so the fragment default turns both off. Leaving
-- them on would mean every fixture in the suite carried a `return` it is not
-- about, which is a worse fixture and a worse test. A fragment also reaches a
-- module by its full path when that path is what the case is about, which
-- `inline-module-path` would ask it to spell as an import instead.
--
-- A project's own `lints` still apply on top of the default, so a fixture that
-- turns a lint off in its configuration checks the way the project would. A
-- case that is about either lint asks for it back by passing its own `lints`
-- table -- `opts.lints` replaces this wholesale, the same as it replaces a
-- project's. Everything else about `nupp.compiler.check` is passed straight
-- through.
--
-- `fragment.library(name)` is the options of a fragment checked as one of the
-- standard library's own modules, which may still use the metatables a program is
-- refused. Use it for what the runtime does with a metatable.

local check = require("nupp.compiler.check")

local FRAGMENT_LINTS = {["unused-binding"] = "off", ["discarded-result"] = "off", ["inline-module-path"] = "off",}

local fragment = {}

for key, value in pairs(check) do
    fragment[key] = value
end

function fragment.check(result, filename, env, opts)
    local merged = {}
    for key, value in pairs(opts or {}) do
        merged[key] = value
    end
    if opts and opts.lints then
        merged.lints = opts.lints
    else
        local lints = {}
        for name, level in pairs(FRAGMENT_LINTS) do
            lints[name] = level
        end
        for name, level in pairs(env and env.config and env.config.lints or {}) do
            lints[name] = level
        end
        merged.lints = lints
    end
    local diagnostics, moduleType, exports = check.check(result, filename, env, merged)
    -- The environment it was checked in, which the native core checks the
    -- fragment in again when it compiles it from source (program.load).
    result.fragmentEnv = env
    if result.declaredModuleName ~= nil and result.declaredModuleName == result.moduleName then
        -- The checked module and the diagnostics its native lowering needs.
        result.fragmentCheck = {
            root = result.root,
            symbols = result.symbols,
            path = filename,
            moduleName = result.moduleName,
            diagnostics = diagnostics,
        }
    end

    return diagnostics, moduleType, exports
end

function fragment.library(name)
    return {moduleName = "nupp.fixtures." .. name}
end

return fragment
