return {
    include = {"."},
    build = {
        outDir = "build",
        default = "app",
        targets = {app = {kind = "modules", entries = {"main"}}},
    },
}
