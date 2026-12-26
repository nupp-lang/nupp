# Full-capture baseline

`run.sh` builds a supervised game and captures all of it after each frame at
60 Hz. The game has 10,000 entity records, four numeric columns of 10,000
values, module globals and ten suspended scripts. Each frame changes a tenth
of the entities. The host waits until the world is built, warms up for 30
frames and then measures 600. It reports the pause the game sees, from the
call to `capture` until the call returns, and the bytes each capture holds.

```sh
bench/snapshot-baseline/run.sh
```

`SNAPSHOT_BASELINE_ENTITIES`, `SNAPSHOT_BASELINE_SCRIPTS` and
`SNAPSHOT_BASELINE_FRAMES` change the fixture's size.

## Results

Apple M5 Pro, interpreted, 22 December 2026, with the checkpoint written by
the core's native walk (`checkpointencoder`):

| Measure | p50 | p99 | max |
| --- | ---: | ---: | ---: |
| Pause | 11.2 ms | 17.8 ms | 21.1 ms |
| Bytes per capture | 1,990 KiB | 1,992 KiB | 1,992 KiB |

The same machine, with the plain codec writing the checkpoint in guest code:

| Measure | p50 | p99 | max |
| --- | ---: | ---: | ---: |
| Pause | 729.5 ms | 784.4 ms | 823.3 ms |
| Bytes per capture | 1,990 KiB | 1,992 KiB | 1,992 KiB |

The bytes are the same either way: the walk writes what the codec writes. A
full capture still takes about one frame, and its size and pause barely
change from frame to frame, because each capture encodes the whole world
whatever changed.

## Targets

The tasks that follow in `snapshot-deltas` are measured against these:

- Pause: under 2 ms at p99 and under 5 ms max, keyframes included. That is
  about nine times below the native walk's p99.
- Bytes: a delta should hold what a frame changes, not the whole world. A
  frame here changes 1,000 entities and 2,000 column values, roughly 24 KiB of
  numbers plus framing, against the 1,990 KiB a full capture holds.

## Not measured yet

- **Compiled code.** No running game holds compiled code until the guest
  compiler and graph stitching land, so only the interpreted tier is measured.
- **Resource policies.** A supervised game that holds an open file in a
  suspended coroutine is refused a capture ("a coroutine frame waits on a
  call a checkpoint cannot resume"). Files move onto restore policies in
  `snapshot-host-resources`, so the fixture holds no file.
- **Hundreds of scripts.** With 50 or more scripts, or with many coroutines
  calling `os.getenv`, a capture after some frames reaches the runtime's stdin
  stream and is refused ("this Lua stream cannot be captured", fd 0). Which
  runtime closure exposes it is still unknown. How soon it fails depends on
  how much the game allocates, which suggests a collection drops a closure
  from the runtime's bindings.
