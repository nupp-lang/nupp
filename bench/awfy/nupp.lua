-- Generated from package.nupp by scripts/manifests.nupp. Edit that file instead.
-- Are We Fast Yet's Nupp versions (README.md), whose sources sit in nupp/
-- beside the other languages'. `nupp build` writes the harness to
-- build/nupp/awfy, and `nupp test` checks each benchmark's answer.
return {
    -- No edition: the pinned compiler does not know the key.
    include = {"nupp"},
    build = {
        default = "awfy",
        targets = {
            awfy = {
                kind = "binary",
                stub = "nupp",
                entries = {"awfy.harness"},
                outDir = "build/nupp",
                output = "build/nupp/awfy"
            }
        }
    }
}
