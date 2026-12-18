return {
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
    },
}
