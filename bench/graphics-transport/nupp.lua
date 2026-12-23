return {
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
