-- Generated from package.nupp by scripts/manifests.nupp. Edit that file instead.
-- The profiler of the collector-fallbacks gate
-- (specs/todo/performance/performance-gates.md#collector-fallbacks). It
-- includes each idiomatic fixture's sources and runs them itself.
return {
    -- No edition: the pinned compiler does not know the key.
    include = {"src", "../../../awfy/nupp", "../../../benchmarks-game/nupp/src", "../frame/src", "../server/nupp/src",},
    build = {
        default = "gateprofile",
        targets = {
            gateprofile = {
                kind = "binary",
                stub = "nupp",
                entries = {"nupp.internal.gateprofile"},
                outDir = "build",
                output = "build/gateprofile"
            }
        }
    }
}
