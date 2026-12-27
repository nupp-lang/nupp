-- Generated from package.nupp by scripts/manifests.lua. Edit that file instead.
return {
    -- No edition: the pinned compiler does not know the key.
    -- The typed kernels.
    include = {"typed"},
    build = {
        targets = {
            typed = {
                kind = "modules",
                entries = {
                    "mandelbrot",
                    "gemm",
                    "transformer",
                    "reduction",
                    "compaction",
                    "fastmath",
                    "quantgemv",
                    "counted",
                },
                outDir = "build/typed",
                -- The original spike uses workgroup, reducer, and layout features
                -- beyond the current WGSL map emitter. Keep its CPU references.
                aot = "off",
            }
        }
    }
}
