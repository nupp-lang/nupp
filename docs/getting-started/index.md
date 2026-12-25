---
order: 1
redirects: learn/getting-started
---

# Getting started

Use the [current compiler](installation.md#build-from-source) on your
`PATH`. The application template creates a program, a test and a task
that runs the program.

```bash
nupp init app hello
cd hello
nupp check
nupp test
nupp task start
```

In the new project's `src` directory, `main.nupp` calls
`greeting.forName("world")`. Edit `greeting.nupp` to change the message.
To see a type error, pass `42` instead of `"world"` in `main.nupp` and
run `nupp check`.

The template uses [edition 1](../learn/projects/build.md#editions), the
default for these guides. Edition 2 changes numeric types and indexing.

## Daily loop

The generated project uses the same commands as a larger one:

```bash
nupp check       # check the configured source graph
nupp fmt --write # format project source
nupp test        # build and run project tests
nupp build       # build the default deliverable
nupp task start  # run the project's start task
```

`nupp explain CODE` expands a diagnostic into its rule and a corrected
example. `nupp reference --for CODE` opens the relevant language section.

## Project templates

`nupp init --list` prints the maintained templates. Each template carries a
manifest, tests, and the tasks needed for its host.

- `app` creates a command-line application.
- `lib` creates a typed library with checked exports.

## Continue learning

Read the [tour](tour.md) for the core language. The
[guides](../learn/index.md) cover runtime, performance, and projects. The
[tooling guide](../learn/tooling/index.md) covers the daily commands in more depth.

[Install a release](installation.md) to get `nupp` on `PATH`. Building Nupp
itself from a source checkout is a contributor workflow covered in
[CONTRIBUTING.md](https://github.com/nupp-lang/nupp/blob/main/CONTRIBUTING.md).
