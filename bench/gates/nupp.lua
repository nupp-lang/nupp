-- The performance gates' harness (specs/todo/performance/performance-gates.md).
-- `bench/gates/run` builds `gates` once and runs the binary.
return {
    include = {"src"},
    build = {
        default = "gates",
        targets = {
            gates = {kind = "binary", stub = "nupp", entries = {"gates.main"}, outDir = "build", output = "build/gates"}
        }
    }
}
