-- Generated from package.nupp by scripts/manifests.nupp. Edit that file instead.
return {
    -- No edition: the pinned compiler does not know the key.
    include = {"src"},
    build = {
        default = "framebenchmark",
        targets = {
            framebenchmark = {
                kind = "binary",
                stub = "nupp",
                entries = {"nupp.graphics.transport.framebenchmark"},
                outDir = "build",
                output = "build/framebenchmark"
            }
        }
    }
}
