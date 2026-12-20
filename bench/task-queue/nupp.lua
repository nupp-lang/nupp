return {
    include = {"src"},
    build = {
        kind = "binary",
        stub = "nupp",
        entries = {"nupp.internal.taskqueuebaseline"},
        output = "task-queue-baseline"
    },
}
