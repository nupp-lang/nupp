-- The Nupp versions of the Benchmarks Game subset
-- (specs/todo/performance/performance-gates.md#benchmarks-game-subset).
-- `bench/gates/fixtures/benchmarks-game/run` builds `bgame` and times it.
return {
    include = {"src"},
    build = {
        default = "bgame",
        targets = {
            bgame = {kind = "binary", stub = "nupp", entries = {"bgame.main"}, outDir = "build", output = "build/bgame"}
        }
    }
}
