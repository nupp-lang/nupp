-- The server fixture's Nupp side (bench/gates/fixtures/server/run builds it).
return {
    include = {"src"},
    build = {
        default = "server",
        targets = {
            server = {
                kind = "binary",
                stub = "nupp",
                entries = {"server"},
                nativeFeatures = {net = true},
                outDir = "build",
                output = "build/server"
            }
        }
    }
}
