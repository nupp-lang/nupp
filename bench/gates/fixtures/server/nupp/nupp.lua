-- Generated from package.nupp by scripts/manifests.nupp. Edit that file instead.
-- The server fixture's Nupp side (bench/gates/fixtures/server/run builds it).
return {
    -- No edition: the pinned compiler does not know the key.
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
