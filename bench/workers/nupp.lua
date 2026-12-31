-- Generated from package.nupp by scripts/manifests.nupp. Edit that file instead.
return {
    -- No edition: the pinned compiler does not know the key.
    include = {"src"},
    build = {
        default = "worker-benchmark",
        targets = {
            [
                "worker-benchmark"
            ] = {kind = "binary", stub = "nupp", entries = {"main"}, outDir = "build", output = "worker-benchmark",},
        },
    }
}
