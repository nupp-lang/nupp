-- Generated from package.nupp by scripts/manifests.nupp. Edit that file instead.
-- The gates' frame fixture (specs/todo/performance/performance-gates.md).
return {
    -- No edition: the pinned compiler does not know the key.
    include = {"src"},
    build = {
        default = "frame",
        targets = {
            frame = {
                kind = "binary",
                stub = "nupp",
                entries = {"nupp.internal.framefixture"},
                outDir = "build",
                output = "build/frame"
            },
        },
    }
}
