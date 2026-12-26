-- The full-capture baseline: a supervised game captured once a frame.
return {
    include = {"src"},
    build = {
        default = "baseline",
        targets = {
            baseline = {kind = "binary", stub = "nupp", entries = {"nupp.internal.snapshotbaseline"}, outDir = "build"},
        },
    },
}
