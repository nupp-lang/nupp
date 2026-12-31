# Edition 2 dry run

Every tracked `.nupp` module in the repository, 1980 of them, planned by
`nupp migrate --edition 2` without writing. A flagged site is hand work for
the flip; a rewritten one is the tool's. Produced by:

```sh
./bin/nupp run bench/edition-migration/dry-run.nupp
```

## By rule

| Rule | Rewritten | Flagged |
| --- | ---: | ---: |
| `append` | 4765 | 0 |
| `bytes` | 0 | 416 |
| `constant` | 0 | 196 |
| `loop` | 64 | 2013 |
| `number` | 3723 | 0 |
| `position` | 5470 | 9187 |
| `sized` | 30156 | 0 |
| `table` | 2483 | 0 |
| All | 46661 | 11812 |

## By top-level directory

| Directory | Modules | Rewritten | Flagged |
| --- | ---: | ---: | ---: |
| `bench` | 179 | 2866 | 560 |
| `editors` | 1 | 17 | 1 |
| `evals` | 7 | 135 | 20 |
| `native` | 2 | 27 | 0 |
| `src` | 1093 | 35238 | 10232 |
| `templates` | 5 | 2 | 0 |
| `tests` | 687 | 7707 | 949 |
| `vm` | 6 | 669 | 50 |

## Modules the tool could not plan

- `templates/lib/src/${moduleName}.nupp`
- `tests/fixtures/diagnostics/syntax.nupp`
