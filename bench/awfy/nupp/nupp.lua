-- Are We Fast Yet in Nupp (bench/awfy/README.md). `nupp build` writes the
-- harness to build/awfy.
return {
    include = {"src"},
    build = {
        default = "awfy",
        targets = {
            awfy = {
                kind = "binary",
                stub = "nupp",
                entries = {"awfy.harness"},
                outDir = "build",
                output = "build/awfy"
            }
        }
    }
}
