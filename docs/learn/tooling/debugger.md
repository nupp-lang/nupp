---
order: 570
---

# Debugging with an agent

`nupp mcp` lets a coding agent run a program or a test and see why it failed:
where it was, the stack, and what the variables and objects held at that
moment. There is nothing to step through. The runtime saves the failure as it
happens, before anything is cleaned up, and the agent asks about it afterwards.

The same questions work from a shell, with `nupp debug`:

```bash
nupp debug run src/main.nupp
nupp debug state k7f2@1
nupp debug state k7f2@1 state.players[3].name
```

## Setting up a client

`nupp mcp` is an MCP server on standard input and output. Most clients take a
command to start, in a file such as `.mcp.json` in the project:

```json
{
  "mcpServers": {
    "nupp": {"command": "nupp", "args": ["mcp"]}
  }
}
```

It serves the project it is started in, or the one `--root` names. It speaks
MCP 2026-07-28, and 2025-11-25 to clients that open with `initialize`.

## What an agent can ask

| Tool | Answers |
| --- | --- |
| `run` | Runs a program, or one test as `SUITE/CASE`. Says how it ended, where it failed and the last it printed |
| `overview` | The same about a run that is already saved |
| `state` | The stack at a failure with each frame's variables, or the value at a path |
| `check`, `explain`, `reference` | What those commands print as JSON |
| `inspect`, `definition`, `references`, `symbols` | What `nupp lsp` prints as JSON |

A run has a name of four letters and digits, such as `k7f2`. Its first failure
is `k7f2@1`, the next `k7f2@2`. A path starts with a variable and goes on as
source does: `state.items[3]`, `scores["high score"]`.

An answer holds at most 16 KiB. It says what it leaves out, and `state` takes
`first` and `after` to page through a collection.

### What counts as a failure

An error that nothing in the program takes. One that `pcall`, `xpcall` or
`coroutine.resume` takes is ordinary, and saves nothing. A program that ends
with `os.exit`, or is killed, has a status and no failure to look at.

A report keeps up to 256 frames, 64 entries of each collection, 4,096 bytes of
each string and 4 MiB in all, and says what it cut. A run keeps 16 failures.

## Your own runs

`nupp run --debug` and `nupp test --debug` save failures the same way, and
print the run's name:

```bash
nupp run --debug src/main.nupp
nupp test --debug --case=scoretest/combos
nupp debug list
```

A skipped test ends with an error too, so it can appear among a whole suite's
failures. Name the case you want. `--debug` needs the bundled test runner.
Without it, programs compile to the same code as always and save nothing.

Runs are kept outside the project, readable by you alone, for 7 days or until
the project's runs pass 2 GiB:

| Platform | Folder |
| --- | --- |
| Linux | `$XDG_STATE_HOME/nupp/debug`, or `~/.local/state/nupp/debug` |
| macOS | `~/Library/Application Support/nupp/debug` |
| Windows | `%LOCALAPPDATA%\nupp\debug` |

`nupp debug keep k7f2` keeps a run past that, and `nupp debug delete k7f2`
deletes it. Each answer about a run is saved with it, in `replies.jsonl`, so you
can read what an agent was sent.

## What an agent is shown

A value in an answer goes to the agent's model. So each run answers at one of
two levels:

- **`values`** shows variables, error text and output. Programs the agent
  starts answer at this level.
- **`structure`** shows names, types, sizes and positions, and no values.
  Programs you start yourself answer at this level.

`nupp mcp --disclose=structure` holds every answer to `structure`, and
`--disclose=values` shows values for your runs too. A project can lower the
level in its manifest, which nothing raises again:

```nupp:fragment [package.nupp]
return Manifest(
    debug = {disclose = "structure"}
)
```

An agent that can edit the manifest can take that out, so use the command line
where it matters.

Some values are never saved, at either level:

- a field marked `@debug(redact = true)`;
- a value under `password`, `privatekey`, `proxycredentials`, `authorization`,
  `proxy-authorization`, `cookie` or `set-cookie`, in any case;
- a string that holds the value of an environment variable, when that is 8
  bytes or longer and the variable isn't a common one such as `PATH` or `HOME`.

A secret copied into an ordinary string looks like any other string, so this is
no guarantee. An agent with a shell can also run your program and print its
data.
