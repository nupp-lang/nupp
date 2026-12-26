-- Generated from package.nupp by scripts/manifests.lua. Edit that file instead.
-- The tecs FFI subsystem port, as its own project so the modules resolve each
-- other by name the way they do in tecs. Run from this directory:
--
--     nupp check
--     nupp run run.nupp
return {
    -- No edition: the pinned compiler does not know the key.
    include = {"."},

    build = {
        outDir = "build",
        default = "port",
        targets = {
            port = {
                kind = "modules",
                description = "Check and build the ported tecs FFI subsystem",
                entries = {"run"},
            },
        },
    }
}
