-- Generated from package.nupp by scripts/manifests.nupp. Edit that file instead.
-- The full-capture baseline: a supervised game captured once a frame.
return {
    -- No edition: the pinned compiler does not know the key.
    include = {"src"},
    build = {
        default = "baseline",
        targets = {
            baseline = {kind = "binary", stub = "nupp", entries = {"nupp.internal.snapshotbaseline"}, outDir = "build"},
        },
    }
}
