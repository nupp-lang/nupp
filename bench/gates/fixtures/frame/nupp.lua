-- The gates' frame fixture (specs/todo/performance/performance-gates.md).
return {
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
    },
}
