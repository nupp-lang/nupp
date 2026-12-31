-- Generated from package.nupp by scripts/manifests.nupp. Edit that file instead.
return {
    -- No edition: the pinned compiler does not know the key.
    include = {"src"},
    build = {
        default = "native-runtime-benchmark",
        targets = {
            [
                "native-runtime-benchmark"
            ] = {
                kind = "binary",
                stub = "nupp",
                entries = {"main"},
                nativeFeatures = {http = true, net = true, time = true, uri = true},
                outDir = "build",
            },
        },
    }
}
