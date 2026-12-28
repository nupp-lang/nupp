# incr-signatures / incr-bodies plan (branch after PR 1119 merges: incr-bodies, from main)

Order. Each step builds and passes the closest suites before the next.
1. boundary.nupp into check/. In checkFuncStmt and checkLocalFuncStmt (functions.nupp ~2370, ~2497)
   compare signatureOf(body) with checkFuncbody(body) through boundary.between. Count nil answers over
   src/. Each one is a body shaping its signature: the diagnostic, or a missing part of signatureOf.
2. Bind the written signature, not the checked type, for exported functions, qualified functions
   (module local or nominal owner) and methods. Facts go beside it (definition.facts). Places that take
   `ft` from the body today: bindVar, memberDefinition.type, qualifiedFunctionEntries, moduleFields,
   moduleFunctionDeclarations.signature, applyFacts, owner.byname/staticByname, nominalEffectEntries.
3. Set bodies aside: split checkFuncStmt into publish (all the above) and settle (checkFuncbody,
   preferComptime, raises.check, mutationSummary). Run settle after the block's statements.
   Hazards:
   - a body must not see locals declared below it. Needs a position on bindings, or a scope snapshot.
   - flow facts (c.applyFacts, narrowing) at the declaration, not at the end of the module.
   - functions with captures (borrowCaptures/takenCaptures) and comptime functions stay in place.
   - unused-binding and diagnostic order: sort diags by position before comparing.
   - noreturn is read by callers in body order today; as a fact it is read without order.
4. One result per body (diags, facts, reads), keyed by function; reads tracked like views.track.
5. Body queries on the check workers. Same diagnostics at 1 and 16 workers.
6. Acceptance: bench/compiler-reuse/edits.py body -> one body query rerun, no signature or facts change;
   layout -> only readers of the reordered type's signature.

# Must be in the next PR
- tests/compiler/checks/warmcheck.json: floor 10 -> 4. GitHub's Linux runner finished 7 projects in 50.5 s
  (coordinator, 08:58Z). No wrong answers. Keep the project count and the 60 s stop for local runs.
  That is also one of the three CI timings the spec asks for: 7 projects, 50.5 s.
- Unwritten pointer/callback modes are facts (coordinator agreed 08:46Z).
stencil typed pieces: artifact 531d51f2-af65-4095-b773-9ec53cea5274 version 1798328578-da22, typed-default.txt, sha256 bbbe0b35a18f396f6bc0fa7122960d96c5e5b221a86b5f63957002d33705830a, base 8049ac4de, tree 0fbe52fb96bacc1062032f5efcdd6a8bec9df876; corepiece.contentKey/finish; PR B on top
