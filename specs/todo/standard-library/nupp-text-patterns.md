---
category: Standard library
projected: true
---

# Nupp patterns

## Requirements

The proposed pattern facility covers find, match, gmatch, gsub and
compiled patterns. The [design](#design) describes the shared parser,
the one matcher, how its compiled code is made and the resource limits.

1. **One facility.** Strings and compiled Pattern objects share one language,
   one parser and one matcher written in Nupp, which interprets the Pattern
   AST. No regex engine or separate matcher generator is added.
2. **Lua compatible, extended by default.** Lua's pattern features keep their
   behavior; counts, alternatives, groups and named captures are added within
   Rust regex's feature ceiling. An exact Lua mode is available.
3. **Same results everywhere.** A string and an equivalent Pattern give the same
   matches, captures, errors and positions, statically and dynamically, whether
   the matcher runs specialized or unspecialized.
4. **Inspectable.** A Pattern exposes a deeply immutable, versioned source AST
   with source ranges and capture metadata.
5. **Bounded.** Regular patterns match within a stated work bound; every pattern
   has finite work, memory, output and retention budgets with recoverable
   errors.
6. **Explicit Unicode.** Byte mode is the default; UTF-8 mode is opt-in with
   specified semantics.
7. **Compiled by specialization.** A pattern's compiled code is the matcher
   partially evaluated with the pattern known and the subject unknown: at
   build time for a static pattern, at run time for a dynamic one.
8. **Adoption.** Migrate applicable legacy regex callers to the shared pattern
   facility.

## Design

This is a proposal for the native core. String functions and compiled
patterns use one matcher, with Lua-compatible matching and the resource
limits described below.

```lua
local date = string.pattern(
    "%{year=%d%{4}}%-%{month=%d%{2}}%-%{day=%d%{2}}"
)
local words = string.pattern("%a+", extended=true, unicode=true)
local legacy = string.pattern(source, extended=false)

for value in text:gmatch("%{cat|dog}") do
    print(value)
end

local expression = date.ast
```

The API above is the target, not code that runs today. Named arguments use
Nupp syntax, not an options table.

### Current state

The [core matcher](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/core/corepattern.nupp)
implements Lua-compatible byte matching in Nupp, with the existing
capture and backtracking limits. The compiler has literal capture
checking and the catalog covers ordinary matching and gsub callbacks.
The shared Pattern parser, public immutable AST and Pattern matcher
remain proposed. `corepattern.nupp` stays as a behavior control in
tests for Lua-syntax fixtures. `patterns-adoption` inventories any
remaining legacy main callers.

The [partial-evaluation compiler](../../done/compiler/partial-evaluation-compiler.md#design)
lowers functions through one evaluator. Its policy layer and
specialization cache already specialize a function on the pattern of its
known arguments. The pattern work below uses that evaluator and adds no
compiler of its own.

### Decisions

1. Pattern is the shared text-matching facility. One matcher, written in
   Nupp, interprets the Pattern AST and alone defines matching behavior:
   Lua classes, captures, frontier, balanced matching, backreferences, the
   extension blocks and the resource limits. There is no separate grammar
   API, matcher generator, pattern-bytecode interpreter or native matching
   engine.
2. Plain strings and Pattern objects default to `extended=true`. The change to
   escaped opening braces is deliberate and covered by migration tests.
3. Unicode is explicit and defaults off. Byte mode keeps Lua's classes, byte
   offsets and dot behavior. Unicode mode has its own specified class and case
   rules; it does not import regex defaults wholesale.
4. New matching capabilities stay within Rust regex's feature ceiling, used as
   a reference only, with no regex dependency. Existing Lua features remain,
   including backreferences, balanced delimiters and frontier assertions. No
   general lookaround, recursive rules, match-time actions or new
   backreference mechanisms are added.
5. Regular patterns get bounded matching algorithms in the matcher.
   Nonregular Lua features form a separately identified execution class, not
   a promise that every Lua pattern has the regular bound.
6. Compiled patterns come from the first Futamura projection. The
   partial-evaluation compiler evaluates the matcher with the Pattern AST
   and settings known and the subject, start offset and captures unknown,
   and its residual graph is the compiled pattern. A static pattern is
   parsed, validated and specialized during the build, so static calls
   neither parse nor specialize at startup. A dynamic pattern is parsed at
   run time and specialized by the
   [graph stage](../../done/compiler/partial-evaluation-compiler.md#graph-stage):
   it evaluates the matcher's graph with the Pattern AST known, and the
   owned backend lowers the result on a worker. This is a second level of
   specialization over compiling a guest function, where only the bytecode
   is known: here the matcher's bytecode and the AST it walks are both
   known. The graph stage folds instruction reads and frame-window slots
   today, so folding reads of a known, deeply immutable object is a rule
   that `patterns-dynamic-templates` adds to it. The program carries the graph
   stage and the backend as compiled code, as the partial-evaluation
   compiler's Decision 11 says. Where that tier is off or its budget runs
   out, the unspecialized matcher runs the pattern with the same results.
7. A Pattern exposes a deeply immutable source AST with source positions and
   capture metadata. The AST is the specialization's known input, so its
   immutability is what lets compiled code stay valid. Compiled code and
   per-call state are separate.
8. Below the evaluator, a specialized matcher is an ordinary
   [semantic graph](../../done/compiler/partial-evaluation-compiler.md#the-semantic-graph),
   lowered by the [owned backend](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#design).
   Patterns add nothing below the graph.
9. Regex-to-Pattern translation is deferred. A later frontend may produce the
   same AST; it is not part of this plan.
10. Resource limits are part of the execution contract. Parsing,
    specialization, matching, output, retained code and aggregate concurrent
    work have finite budgets and recoverable exhaustion behavior, specialized
    or not.

### Pattern language

Keep Lua's classes, sets, captures, frontier and balanced matching, byte
positions, greediness and shortest repetition. Add these extension blocks:

```text
%d%{4}                       Exactly four digits
%d%{2,4}                     Two through four digits
%d%{2,}                      At least two digits

%{cat|dog}                   Alternatives without a capture
(%{cat|dog})                 Alternatives inside an ordinary capture
%{ab}                        Noncapturing sequence
%{ab}+                       One or more occurrences of that sequence
%{ab}%{2,4}                  Two through four occurrences
%{https://}?                 Optional sequence

%{year=%d%{4}}               Named capture
```

Parse a block by its complete structure, never by substring guesses:

- A whole unsigned count, or a count, a comma and an optional upper count, is a
  postfix quantifier on the preceding atom. Validate ordered bounds and limits
  without expanding the source.
- An identifier followed by an unescaped equals sign at the start introduces a
  named capture; the rest of the block is its pattern. A name starts with an
  ASCII letter or underscore and continues with ASCII letters, digits or
  underscores. Names are unique within a pattern.
- Otherwise the block is a noncapturing expression. Unescaped top-level pipes
  separate alternatives, which may hold ordinary patterns and nested blocks.
- Recognize nesting, captures, escapes, sets and multi-byte tokens before
  splitting pipes or finding the closing brace. Sets and the delimiters of
  Lua's balanced item are not extension syntax.
- A bare closing brace closes the current block. Inside a block, escaped
  closing brace and pipe are literal, and an escaped equals sign is not a
  named-capture separator. Outside a block, braces, pipe and equals keep their
  old literal meanings except for the opening sequence.
- Greedy and shortest quantifiers keep their meanings and can quantify a block.
  Escape a literal hyphen after a block as `%-`.
  Counts use greedy priority and can also quantify a completed text capture.
  Ordinary Lua postfix operators after an ordinary capture are literal.
  Position captures, anchors, frontier assertions, balanced items and
  backreferences cannot take counts. A count without a repeatable preceding
  atom is a syntax error. Empty repetitions may satisfy the minimum count.
  After that, a repetition stops advancing a branch once an iteration consumes
  zero bytes from the subject.
- Alternatives are leftmost-first, and a later failure can reconsider an
  earlier choice. Captures are numbered in
  source order, whichever alternative participates.

In exact Lua mode, `%{` still matches a literal `{`. Use `[{]` when the same
pattern must match a literal opening brace in either mode. The repository's
existing escaped openings in JSON, CSS and checker fixtures use this form.
Entire decimal blocks are counts even when their bounds are invalid. A block
such as `%{2,x}` is an expression. Any further block prefix or escape needs a
language decision and fixtures.

### Public API and results

- `string.find`, `match`, `gmatch` and `gsub`, and their method forms, accept a
  string or a Pattern with identical behavior. The argument's representation
  never selects a different language or result convention.
- `string.pattern(source, extended=true, unicode=false)` parses or reuses a
  Pattern, which carries its settings. A dynamic string gets the same defaults
  as a literal.
- `extended=false` builds an exact Lua-syntax Pattern. `find`'s plain-text mode
  stays; a Pattern combined with plain-text mode is an error.
- Positional captures keep their order and values. Named captures also have
  stable numbers, and a rich match accessor exposes names without shifting
  positional captures. Replacement strings and callbacks keep Lua's behavior
  before any named replacement notation is added.
- A repeated capture reports its last participating occurrence. Captures on
  abandoned paths are restored; not participating is distinct from an empty
  span.
- An absent capture occupies its declared position and returns `false`.
  An empty text capture returns `""`, a position capture returns an integer,
  and `nil` signals no match or the end of `gmatch`. A callback receives the
  same capture tuple. A numbered replacement in a replacement string expands
  an absent capture to empty text. A replacement table uses the first capture
  as its key, including `false` for an absent first capture. The rich accessor
  returns `nil` for an undeclared capture and `false` for a declared capture
  that did not participate.
- Anchors, start offsets, negative offsets, byte positions and empty-match
  progress keep each function's Lua contract.
- Compile-time errors carry source locations; dynamic errors use the matching
  runtime error. Static and dynamic acceptance agree.

### Inspectable AST

The source AST is a public, versioned data contract, and the matcher reads
it directly:

```text
Literal(bytes)                 ByteClass(set/ranges)
Sequence(children)             Alternative(children)
Repeat(child, min, max, mode)  Group(child)
Capture(id, name?, child)      PositionCapture(id)
Anchor(kind)                   Frontier(set)
Balanced(open, close)          Backreference(captureId)
```

Every node has a half-open byte range `[startByte, endByte)` with 1-based
offsets. Capture metadata records numbering, names, position or text captures,
and optional or repeated participation. The version-1 root records the syntax
and Unicode settings, capability class (`regular` or `legacy`) and whether
matching may consume zero bytes. Nodes, lists and capture metadata are deeply
read-only. Public AST construction, mutation, regex translation and
serialization are later APIs.

### Specialization

The matcher is written so that specialization removes its interpretive
overhead. With the AST known, specialization folds every node dispatch,
class test on a known set, literal comparison, capture-slot index and
repetition bound, and what remains reads only the subject and the per-call
state. The matcher itself keeps the regular class's work bound, so the
specialized code keeps it too.

Folding needs reads of the fields of a known, deeply immutable value to
fold. The partial-evaluation compiler's Decision 3 keeps the evaluator
from tracking field values and makes this a rule of the
[graph stage](../../done/compiler/partial-evaluation-compiler.md#graph-stage), a
fold and not object tracking. Static and dynamic patterns use the one
rule: the build runs the graph stage over the matcher's graph with the
static pattern's AST known, and a running program does the same for a hot
dynamic Pattern. `patterns-dynamic-templates` adds the rule, as Decision 3
says; `patterns-static-specialization` may land beside it and adds the
same rule if it lands first.

- **Static.** The build recognizes a static pattern by the resolved
  standard function identity of the call and a constant pattern argument,
  parses it, and specializes the matcher on its AST. The residual graph
  replaces the call's matcher entry. The build also persists the AST as
  constant data, so `Pattern.ast` and the unspecialized matcher read it
  without parsing at startup. A static pattern that fails to parse is a
  compile-time diagnostic.
- **Dynamic.** A dynamic pattern is parsed once and cached by text,
  settings and Unicode version. The matcher is an interpreter of the AST,
  as the bytecode step function is an interpreter of bytecode, so its
  run-time tier is the same one: the
  [graph stage](../../done/compiler/partial-evaluation-compiler.md#graph-stage).
  The bundle carries the matcher's graph. When a Pattern gets hot, the
  graph stage evaluates that graph with the Pattern's AST known and the
  subject, start offset and captures unknown. With the rule
  `patterns-dynamic-templates` adds, reads of the deeply immutable AST
  fold as instruction reads do for bytecode, so the node
  kinds, literal bytes, class sets, repetition bounds and capture slots
  become constants and the walk over the AST becomes jumps. The owned
  backend lowers the result on a worker, and the code is published
  through the bridge's code export, with the Pattern as its traced owner.
  The Pattern's immutability keeps the code valid for its life. Until a
  Pattern's code is published, and wherever the JIT is off, the
  unspecialized matcher runs it. No per-node templates or stitcher are
  built for patterns.
- **Budgets.** Static specialization runs under the evaluator's
  deterministic code and work budgets. When one runs out, unrolling a count
  or an alternative stops and the residual code keeps the loop, so the
  pattern still runs specialized code. Specializing a dynamic pattern runs
  under the pattern limits' specialized-code cap. When that runs out, the
  pattern runs on the unspecialized matcher. Either way the result is
  slower code, never an error or a different result.
- **Equivalence.** The unspecialized matcher is the reference. Specialized
  and unspecialized runs agree on matches, captures, errors, positions and
  work charged, for static and dynamic patterns alike.

### Resource safety contract

The goal is to contain pattern-induced denial of service and keep patterns from
exhausting application memory, for attacker-controlled pattern text and
subjects alike, including floods of distinct patterns that defeat caching.
Pattern limits compose with task, request and application admission; they do
not replace them.

- **Capability and policy.** Classify each expression from its AST. Backreference
  and balanced matching select the legacy Lua class. Both classes have finite
  work and memory budgets. A trusted caller can require the regular class
  (proposed `regularOnly=true`). The application or task owns the policy;
  pattern text cannot raise it, and plain-string calls get the same limits as
  Pattern objects. A validated `PatternLimits` contract has finite default
  profiles; an omitted limit never means unlimited.
- **Parsing and allocation.** Check before expanding or allocating, with
  checked arithmetic: source bytes before parsing or caching; AST nesting,
  nodes, literal bytes, alternatives and captures; matcher states before
  count expansion; specialized code size; match scratch; result count and
  bytes; and retained ASTs, metadata and code, including live Patterns
  after cache eviction. Use budgeted fallible allocation; allocator failure
  returns a small bounded resource error, never an abort, and a failed
  parse leaves no half-installed Pattern.
- **Specialization containment.** Run-time specialization of untrusted
  pattern text runs under the compiled tier's budgets and the pattern
  limits' code-size cap. Exhausting either leaves the pattern on the
  unspecialized matcher and never fails the request.
- **Matching work and cancellation.** Every operation charges one monotonic work
  account: transitions, state-set and capture work, compared bytes, decoding,
  backreference comparisons and balanced scans. `gmatch` keeps one account for
  the iterator's life and `gsub` one for the whole substitution, including
  rescans and nested matching from callbacks. Exhaustion is an error, never a
  failed match, and never a silent switch to an unlimited path. The matcher's
  loops and helpers check work and cancellation at most every 4096 work
  units, and specialized code charges the same units at the same points.
- **Admission and retention.** Reserve capacity before specializing or growing
  large scratch or output. Cap concurrent specializations, queued requests,
  transient specialization bytes, scratch, retained code and live Patterns.
  Coalesce concurrent specializations of one key, bound negative caching
  and key retention, and use collision-safe lookup. Cache eviction never
  frees live code; a full quota refuses or queues new work.
- **Adversarial gates.** Cover ambiguous failure (`%{a|aa}+b`), nested repetition
  (`%{a+}+b`), greedy rescans (`%{.*[^A-Z]|[A-Z]}`), counted expansion
  (`%{a%{1000}}%{1000}`), deep nesting, huge counts, many captures, wide Unicode
  classes, late-failing backreferences, unclosed balanced runs, output
  amplification and unique-pattern floods. Each test states its expected
  acceptance, rejection or resource error. Run every limit at limit-1, limit
  and limit+1 and inject allocation failure at each site. Use the constrained
  test profile: 16 KiB source, depth 64, 4096 AST nodes, 64 captures, 8192
  matcher states, 1 MiB specialized code, 8 MiB scratch and output each,
  32 MiB retained patterns and code, two simultaneous specializations, eight
  queued requests, and a one-million-unit task budget. These are test
  settings, not shipping defaults.

No safety gate is met by a timeout, an OS-killed application, an unhandled
out-of-memory, silently truncated output or a no-match answer in place of
exhaustion.

### Delivery order

The order is the task list's. The optional-capture policy closes in
`patterns-syntax`. Each item is one task or group in [Tasks](#tasks), with
acceptance under each task.

- **`patterns-syntax` Freeze syntax and compatibility.** Grammar and
  precedence; Lua matching, capture and replacement fixtures; the list of
  extension-opening conflicts with the legacy form as the migration path;
  result and absence rules; the AST contract; the resource policy format;
  and an audit of Nupp's own pattern strings, fixing accidental extension
  openings by parsing, never by deleting escapes.
- **`patterns-parser-ast` Shared parser and AST.** One Nupp parser for
  extended and exact Lua modes, with canonical immutable nodes, source maps,
  capture metadata, capability class and conservative analysis facts. It
  replaces the capture scanner in `lua.d.nupp`.
- **`patterns-matcher` The matcher.** One Nupp matcher over the AST. The
  regular subset runs a priority-preserving tagged automaton over the AST's
  states, or another algorithm with a stated bound, preserving
  leftmost-first priority and capture results. Balanced and backreference
  items run with the legacy class's budgets. Every path charges the work
  account and uses fallible scratch.
- **`patterns-string-and-unicode` String APIs, then Unicode.** The factory,
  the string overloads and the resource policy options, running every
  pattern on the unspecialized matcher, with dynamic text parsed once and
  cached with bounded growth. Then explicit UTF-8 mode on that factory,
  with versioned tables generated from Unicode data and implemented in
  Nupp. Grapheme matching and normalization are not implied.
- **`patterns-specialization` Specialization.** Static patterns specialized
  during the build, and dynamic patterns specialized by the graph stage
  at run time and published by the compiled tier, as
  [Specialization](#specialization) says.
- **`patterns-optimization` Scalar and SIMD optimization.** Literal
  comparisons, class tests, first-byte filters, capture-free paths and SIMD
  scans through ordinary Nupp SIMD, written in the matcher so that
  specialization folds them, each kept only with a measured benefit.
- **`patterns-tests` Tests.** Semantic, AST, matcher and specialization
  suites; specialized and unspecialized equivalence fuzzing; and the
  resource gates above. They run beside `patterns-optimization`.
- **`patterns-timing` Measurements.** Paired timing against
  `corepattern.nupp` and Rust regex, once the kept optimizations have
  landed.
- **`patterns-adoption` Adoption.** Audit callers' pattern constructs and
  migrate them to `string.pattern` and the standard string functions.
  Update declarations and documentation and publish the resource profiles.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_patterns_core["patterns-core Freeze the syntax and build the parser, matcher and string APIs"]
    patterns_syntax["patterns-syntax Freeze pattern syntax, results and compatibility"]
    patterns_parser_ast["patterns-parser-ast Build the shared pattern parser and immutable AST"]
    patterns_regular_automaton["patterns-regular-automaton Match the regular class in the matcher with a stated work bound"]
    patterns_legacy_class["patterns-legacy-class Match balanced and backreference items in the matcher"]
    patterns_work_account["patterns-work-account Charge the shared work account and use fallible scratch"]
    patterns_string_api["patterns-string-api Route the string functions through Pattern and the matcher"]
    patterns_unicode["patterns-unicode Add explicit UTF-8 pattern mode"]
  end
  subgraph phase_patterns_specialization_phase["patterns-specialization-phase Specialize the matcher with the partial evaluator"]
    patterns_specialization_start["patterns-specialization-start Confirm the matcher specialization may start"]
    patterns_static_specialization["patterns-static-specialization Specialize the matcher on static patterns at build time"]
    patterns_dynamic_templates["patterns-dynamic-templates Specialize the matcher's graph on a dynamic Pattern"]
    patterns_dynamic_specialization["patterns-dynamic-specialization Publish specialized code for hot dynamic patterns"]
  end
  subgraph phase_patterns_finish["patterns-finish Optimize, test, time and adopt Pattern"]
    patterns_optimization["patterns-optimization Optimize the matcher's specialized code"]
    patterns_semantic_suites["patterns-semantic-suites Add the semantic, AST, matcher and specialization suites and equivalence fuzzing"]
    patterns_resource_gates["patterns-resource-gates Test every resource gate in both matching classes"]
    patterns_timing["patterns-timing Measure paired timing against corepattern.nupp and Rust regex"]
    patterns_adoption["patterns-adoption Complete Pattern adoption and migrate remaining legacy callers"]
  end
  spec_graph_stage[["spec graph-stage"]]
  spec_compiled_tiers[["spec compiled-tiers"]]
  patterns_syntax --> patterns_parser_ast
  patterns_parser_ast --> patterns_regular_automaton
  patterns_regular_automaton --> patterns_legacy_class
  patterns_legacy_class --> patterns_work_account
  patterns_work_account --> patterns_string_api
  patterns_string_api --> patterns_unicode
  patterns_unicode --> patterns_specialization_start
  patterns_specialization_start --> patterns_static_specialization
  patterns_specialization_start --> patterns_dynamic_templates
  patterns_dynamic_templates --> patterns_dynamic_specialization
  patterns_static_specialization --> patterns_optimization
  patterns_dynamic_specialization --> patterns_optimization
  patterns_static_specialization --> patterns_semantic_suites
  patterns_dynamic_specialization --> patterns_semantic_suites
  patterns_semantic_suites --> patterns_resource_gates
  patterns_optimization --> patterns_timing
  patterns_resource_gates --> patterns_timing
  patterns_timing --> patterns_adoption
  spec_graph_stage --> patterns_static_specialization
  spec_graph_stage --> patterns_dynamic_templates
  spec_compiled_tiers --> patterns_dynamic_specialization
  spec_compiled_tiers --> patterns_optimization
  spec_compiled_tiers --> patterns_timing
```
<!-- /task-graph -->

## Tasks

- [ ] `patterns-core` Freeze the syntax and build the parser, matcher and string APIs (**PHASE**)
  - [ ] `patterns-syntax` Freeze pattern syntax, results and compatibility
    - Door: one-way: plain-string `%{` changes meaning for every existing caller of `string.find`, `match`, `gmatch` and `gsub`, and the frozen pattern language is what user code is written in.
    - Every language and result decision has a fixture.
    - Unknown syntax is read the same way by the checker, the static compiler and the runtime parser.
    - The optional-capture policy is decided and tested for strings and Patterns.
  - [ ] `patterns-parser-ast` Build the shared pattern parser and immutable AST
    - Door: one-way: `Pattern.ast` is a public, versioned data contract user code reads.
    - The same text and settings give equivalent ASTs and diagnostics through literal calls, constructor calls and dynamic strings.
    - Pattern.ast is deeply immutable and unchanged by matching and specialization.
  - [ ] `patterns-matcher` Write the Pattern matcher in Nupp
    - [ ] `patterns-regular-automaton` Match the regular class in the matcher with a stated work bound
      - The matcher interprets the Pattern AST, and its results agree with `corepattern.nupp` on Lua-syntax fixtures in the regular class.
      - Deterministic work counters show the stated bound on hostile ambiguous inputs.
    - [ ] `patterns-legacy-class` Match balanced and backreference items in the matcher
      - Results agree with `corepattern.nupp` on Lua-syntax fixtures that use balanced matching or backreferences, and each run stays within the legacy class's budgets.
    - [ ] `patterns-work-account` Charge the shared work account and use fallible scratch
      - Every matcher path charges the shared work account and uses fallible scratch.
  - [ ] `patterns-string-and-unicode` Wire string APIs, then implement UTF-8 mode
    - [ ] `patterns-string-api` Route the string functions through Pattern and the matcher
      - Door: one-way: adds `string.pattern`, the `Pattern` type, the Pattern overloads of the string functions, the `regularOnly` option and the `PatternLimits` contract, which user code calls and passes.
      - find, match, gmatch and gsub agree across static and dynamic strings and Patterns on the unspecialized matcher, including exact Lua mode and nested callbacks.
      - A dynamic pattern is parsed once per cache key, and the cache's retained entries stay under its bound on a stream of distinct patterns.
      - `regularOnly=true` refuses a legacy-class pattern with a recoverable error, and a `PatternLimits` value with an omitted or non-finite limit is refused.
    - [ ] `patterns-unicode` Add explicit UTF-8 pattern mode
      - Door: one-way: adds the public `unicode=true` mode of `string.pattern`, which user code selects.
      - Static and dynamic results agree for the specified Unicode feature set.
      - `docs/reference/patterns.md` lists the Unicode table bytes and the package size delta.

`patterns-specialization-start` is the owner's hold on the task issues
of `patterns-dynamic-templates` and `patterns-dynamic-specialization`
(#751, #752), and the owner lifts it.

`patterns-dynamic-templates` adds no templates: it specializes the
matcher's graph. A slug and its issue (#751) never change.

- [ ] `patterns-specialization-phase` Specialize the matcher with the partial evaluator (**PHASE**)
  - [ ] `patterns-specialization-start` Confirm the matcher specialization may start (**MANUAL**)
    - A person ticks this task on the phase PR once the owner lets the matcher specialization start.
  - [ ] `patterns-specialization` Specialize the matcher with the partial evaluator (**PARALLEL**)
    - [ ] `patterns-static-specialization` Specialize the matcher on static patterns at build time
      - Depends on spec: `graph-stage`
      - The graph stage folds reads of a known, deeply immutable object at build time, the evaluator tracks no field values, and a static pattern call compiles to the matcher's residual graph with the pattern known, which reads no Pattern AST node.
      - `docs/learn/performance/patterns.md` records the matcher's residual graph size and instructions run with and without that folding.
      - A program whose patterns are all static parses and specializes no pattern at startup.
      - Specialized and unspecialized runs agree on matches, captures, errors, positions and work charged on the semantic fixtures, and two builds of the same input are byte-identical.
    - [ ] `patterns-dynamic` Specialize dynamic patterns through the graph stage
      - [ ] `patterns-dynamic-templates` Specialize the matcher's graph on a dynamic Pattern
        - Depends on spec: `graph-stage`
        - The bundle carries the matcher's graph, and the graph stage gains a rule that folds reads of a known, deeply immutable object, which it applies to the Pattern AST. No per-node template and no stitcher is added.
        - The graph stage specializes the matcher on a Pattern parsed at run time, the owned backend lowers the result, and the code agrees with the unspecialized matcher on matches, captures, errors, positions and work charged on the semantic fixtures.
      - [ ] `patterns-dynamic-specialization` Publish specialized code for hot dynamic patterns
        - Depends on spec: `compiled-tiers`
        - With the JIT on, a hot dynamic Pattern is compiled on the worker, its code is published through the bridge's code export with the Pattern as its traced owner, and later calls run it.
        - With the JIT off, or with the pattern code-size cap exhausted, the unspecialized matcher runs the pattern with the same matches, captures, errors, positions and work charged.
- [ ] `patterns-finish` Optimize, test, time and adopt Pattern (**PHASE**)
  - [ ] `nupp-text-patterns-group-3` Optimize and test side by side (**PARALLEL**)
    - [ ] `patterns-optimization` Optimize the matcher's specialized code
      - Depends on spec: `compiled-tiers`
      - Outputs and bounded-work properties of specialized and unspecialized runs are unchanged by optimization.
      - Each kept optimization has a paired measured benefit on its intended workload.
    - [ ] `patterns-tests` Test patterns, including the resource gates
      - [ ] `patterns-semantic-suites` Add the semantic, AST, matcher and specialization suites and equivalence fuzzing
        - The semantic, AST, matcher and specialization suites and the fuzzing that compares specialized with unspecialized runs, for static and dynamic patterns, run in CI and pass.
      - [ ] `patterns-resource-gates` Test every resource gate in both matching classes
        - Every resource gate in the design passes in both matching classes, specialized and unspecialized.
  - [ ] `patterns-timing` Measure paired timing against `corepattern.nupp` and Rust regex
    - Depends on spec: `compiled-tiers`
    - `docs/learn/performance/patterns.md` records the paired timing of specialized and unspecialized runs against `corepattern.nupp` and Rust regex, in a section separate from the work-counter complexity results.
  - [ ] `patterns-adoption` Complete Pattern adoption and migrate remaining legacy callers
    - Migrated callers use `string.pattern` and the standard string functions. Verify the package closure stays free of the retired regex provider.
    - Door: one-way: the published numeric resource profiles are limits user code is written against.
    - `docs/reference/patterns.md` lists the numeric resource profiles and the regular versus legacy guarantees.
