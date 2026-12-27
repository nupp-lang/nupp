-- Generated from package.nupp by scripts/manifests.lua. Edit that file instead.
return {
    -- No edition: the pinned compiler does not know the key.
    include = {"src"},
    build = {
        targets = {
            app = {
                kind = "bundle",
                entries = {"nupp.tests.channelmain"},
                sources = {"src"},
                output = "dist/app.lua",
                outDir = "build/app",
                host = "browser",
            }
        }
    }
}
