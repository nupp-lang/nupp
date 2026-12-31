-- Generated from package.nupp by scripts/manifests.nupp. Edit that file instead.
return {
    -- No edition: the pinned compiler does not know the key.
    include = {"src"},
    build = {
        kind = "binary",
        stub = "nupp",
        entries = {"nupp.internal.taskqueuebaseline"},
        output = "task-queue-baseline"
    }
}
