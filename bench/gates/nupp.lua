-- Generated from package.nupp by scripts/manifests.nupp. Edit that file instead.
-- The performance gates' harness (specs/todo/performance/performance-gates.md).
-- `bench/gates/run` builds `gates` once and runs the binary.
return {
    -- No edition: the pinned compiler does not know the key.
    include = {"src"},
    build = {
        default = "gates",
        targets = {
            gates = {kind = "binary", stub = "nupp", entries = {"gates.main"}, outDir = "build", output = "build/gates"}
        }
    }
}
