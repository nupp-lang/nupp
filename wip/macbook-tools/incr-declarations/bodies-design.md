# Body queries: the design being built (PR A)

A warm check of a changed module skips ("restores") each top-level function whose record still holds.
Unit: top-level localFuncStmt / funcStmt (exports, M.f, R:m) with every parameter and result type written.
Everything else (types, constants, unwritten functions, inline methods, other statements) is always checked.

1. Outline (new file check/outline.nupp or project/outline.nupp), from tokens alone:
   each top-level statement -> names it declares, names it spells, text hash.
   A unit's key digest = its text + the closure of statements reached by spelled names (function units give
   signature text only; others whole text; each marked before/after the unit) + every top-level statement that
   is not a declaration ("ambient") + views.digest of each imported module through the names spelled in the closure.
   A body that has `require(` in it is never recorded. Project-index reads that differ -> no reuse at all.
2. Record per unit: diags inside its range (relative positions; related/fixes must be in range or not recorded),
   root names read (replayed through c.lookupEntry for `unused`), mutation summary, effect summary split into
   own flags + callees, published callGuarantees entry, imported fact keys + digests, flags consulted by sweeps.
   Not recorded when it did anything unusual (captured owners, comptime, gpu, cdef, derive, materialize, ...).
3. Restore: signatureOf(body) instead of checkFuncbody(body); at the end drop in-range diags and add the
   recorded ones, except the unused-binding and redeclaration ones on the head, which are recomputed.
4. Facts: a callee's flag that changes is joined into the caller's summary without rerunning it; the caller
   reruns only if it consulted that flag or the callee's path lists changed. Rerun = check the module again with
   that unit forced, until nothing more is forced.
5. Oracle: check every module of the repo once, then again with every unit restored; diags, interface hash and
   record must be equal. Plus tests/compiler/checks/warmcheck.nupp and the bench edits.
Records live with the module's record in checks.buf. Workers: today's module workers run the body queries.
Query kinds: parse, declarations, signature, facts, body -> timing.queries.

Branches: clone A incr-bodies-2 (has library-interfaces 8fb143e64 merged). Scratch clone reuse-probe, branch
query-kinds: incr-query-kinds, waiting for its two suites (task bnuvtlqsx).

Decisions while reading the code:
- Hook: wrap c.checkFuncbody (functions.nupp, beside `promised`) by body node -> unit; new file check/bodies.nupp + check/outline.nupp.
- Restore = signatureOf(body) for the type, then empty the body's block (syntaxview.detach) and run checkFuncbody for its side
  effects; set recorded body fields (effectSummary, callableEffects, callableRelations, representation, viewBody, inlineBody,
  inlineEligibility, mutates*). Recordable only if signatureOf(body) == checked type, no borrow/taken captures, plain data only.
- Closure rules: R.m declares R and m; M.f declares f only; M used whole -> all; a root variable assigned inside another unit
  pulls that unit's whole text; non-declaration statements are ambient. Inferred modes/noreturn/mutation = callee "shape" fact.
- analysis.run: restored infos keep their rest (paths, escape, stores, heap, relations), flags = own OR joined callees each round.
  Callee keys: unit name, else statement name + ordinal, imported = "@module\0member". Consulted flags: wrap queries.known/callee/free.
- At the end: drop diags inside a restored statement except unused/redeclare ones at its name; add recorded ones.
- Off for editors (functionInspection), .lua, declaration files, builds that generate, const-generic native families.
- interp-queries (core-interpreter.md) also belongs to PR A or B (coordinator, 21:34Z).
