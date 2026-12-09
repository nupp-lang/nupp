---
repo: nupp
category: Standard library
projected: true
---

# Nupp patterns

## Requirements

The proposed pattern facility covers find, match, gmatch, gsub and
compiled patterns. The [design](#design) describes the shared parser,
matching contract and resource limits.

1. **One facility.** Strings and compiled Pattern objects share one language,
   one parser and one generated matcher written in Nupp. No regex, PEG, LPeg
   or native matcher is added.
2. **Lua compatible, extended by default.** Lua's pattern features keep their
   behavior; counts, alternatives, groups and named captures are added within
   Rust regex's feature ceiling. An exact Lua mode is available.
3. **Same results everywhere.** A string and an equivalent Pattern give the same
   matches, captures, errors and positions, statically and dynamically.
4. **Inspectable.** A Pattern exposes a deeply immutable, versioned source AST
   with source ranges and capture metadata.
5. **Bounded.** Regular patterns match within a stated work bound; every pattern
   has finite work, memory, output and retention budgets with recoverable
   errors.
6. **Explicit Unicode.** Byte mode is the default; UTF-8 mode is opt-in with
   specified semantics.
7. **Adoption.** Migrate applicable legacy regex callers to the shared pattern facility.

## Design

This is a proposal for the native core. String functions and compiled
patterns use a shared implementation, with Lua-compatible matching
and the resource limits described below.

```lua
local date = string.pattern(
    "%{year=%d%{4}}-%{month=%d%{2}}-%{day=%d%{2}}"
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
The shared Pattern parser, public immutable AST and generated matcher
remain proposed. Use the native matcher as a behavior control. The old
Rust regex host and CLIF tiers are migration history. PAT08 inventories
any remaining legacy main callers.

### Decisions

1. Pattern is the shared text-matching facility. There is no separate PEG
   grammar API, PEG VM, pattern-bytecode interpreter or native matching engine.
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
5. Regular patterns get bounded matching algorithms. Nonregular Lua features
   form a separately identified execution class, not a promise that every Lua
   pattern has the regular bound.
6. Static text is parsed, validated and compiled during the build. Dynamic text
   goes through the same frontend and generator, then ordinary checked eval.
   Static calls do not compile or eval patterns at startup.
7. A Pattern exposes a deeply immutable source AST with source positions and
   capture metadata. Compiled code and per-call state are separate.
8. Regex-to-Pattern translation is deferred. A later frontend may produce the
   same AST; it is not part of this plan.
9. Resource limits are part of the execution contract. Compilation, matching,
   output, retained code and aggregate concurrent work have finite budgets and
   recoverable exhaustion behavior in every execution tier.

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
  named capture; the rest of the block is its pattern.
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
  Counts can quantify completed captures under explicit capture rules.
  Empty-match repetition terminates by defined rules.
- Alternatives are leftmost-first, and a later failure can reconsider an
  earlier choice; they are not PEG's committed choice. Captures are numbered in
  source order, whichever alternative participates.

Any further block prefix or escape needs a language decision and fixtures.

### Public API and results

- `string.find`, `match`, `gmatch` and `gsub`, and their method forms, accept a
  string or a Pattern with identical behavior. The argument's representation
  never selects a different language or result convention.
- `string.pattern(source, extended=true, unicode=false)` compiles or reuses a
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
- Before signatures freeze, settle how a tuple API reports an absent capture.
  An optional first capture must never end `gmatch` early, and behavior must not
  depend on the argument type.
- Anchors, start offsets, negative offsets, byte positions and empty-match
  progress keep each function's Lua contract.
- Compile-time errors carry source locations; dynamic errors use the matching
  runtime error. Static and dynamic acceptance agree.

### Inspectable AST

The source AST is a public, versioned data contract, separate from any
optimized form:

```text
Literal(bytes)                 ByteClass(set/ranges)
Sequence(children)             Alternative(children)
Repeat(child, min, max, mode)  Group(child)
Capture(id, name?, child)      PositionCapture(id)
Anchor(kind)                   Frontier(set)
Balanced(open, close)          Backreference(captureId)
```

Every node has its source byte range. Capture metadata records numbering,
names, position or text captures, and optional or repeated participation. The
root records the syntax and Unicode settings and a capability class (regular or
legacy Lua). The tree is deeply read-only. Public AST construction, mutation,
regex translation and serialization are later APIs.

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
- **Compilation and allocation.** Check before expanding or allocating, with
  checked arithmetic: source bytes before parsing or caching; AST nesting,
  nodes, literal bytes, alternatives and captures; normalized states before
  count expansion; generated Nupp size; eval work, memory and cancellation;
  match scratch; result count and bytes; and retained ASTs, metadata and code,
  including live Patterns after cache eviction. Use budgeted fallible
  allocation; allocator failure returns a small bounded resource error, never an
  abort, and a failed compile leaves no half-installed Pattern.
- **Eval containment.** Generated-source size does not bound the compiler's own
  scratch. Where the shared compiler cannot enforce a hard ceiling, compile
  untrusted dynamic source in an isolated compiler worker with OS limits; a
  killed worker fails the request, not the application. This is generic eval
  containment, not a Pattern-only compiler.
- **Matching work and cancellation.** Every operation charges one monotonic work
  account: transitions, state-set and capture work, compared bytes, decoding,
  backreference comparisons and balanced scans. `gmatch` keeps one account for
  the iterator's life and `gsub` one for the whole substitution, including
  rescans and nested matching from callbacks. Exhaustion is an error, never a
  failed match, and never a silent switch to an unlimited path. Generated loops
  and helpers check work and cancellation at most every 4096 work units.
- **Admission and retention.** Reserve capacity before compiling or growing large
  scratch or output. Cap concurrent compiles, queued requests, transient compile
  bytes, scratch, retained code and live Patterns. Coalesce concurrent compiles
  of one key, bound negative caching and key retention, and use collision-safe
  lookup. Cache eviction never frees live code; a full quota refuses or queues
  new work.
- **Adversarial gates.** Cover ambiguous failure (`%{a|aa}+b`), nested repetition
  (`%{a+}+b`), greedy rescans (`%{.*[^A-Z]|[A-Z]}`), counted expansion
  (`%{a%{1000}}%{1000}`), deep nesting, huge counts, many captures, wide Unicode
  classes, late-failing backreferences, unclosed balanced runs, output
  amplification and unique-pattern floods. Each test states its expected
  acceptance, rejection or resource error. Run every limit at limit-1, limit
  and limit+1 and inject allocation failure at each site. Use the constrained
  test profile: 16 KiB source, depth 64, 4096 AST nodes, 64 captures, 8192
  normalized states, 1 MiB generated source, 8 MiB scratch and output each,
  32 MiB retained patterns and code, two simultaneous compiles, eight queued
  requests, and a one-million-unit task budget. These are test settings, not
  shipping defaults.

No safety gate is met by a timeout, an OS-killed application, an unhandled
out-of-memory, silently truncated output or a no-match answer in place of
exhaustion.

### Delivery order

The order is the task list's. The
optional-capture policy closes in PAT00. Each gate is one task in
[Tasks](#tasks), with acceptance under each item.

- **PAT00 Freeze syntax and compatibility.** Grammar and precedence; Lua
  matching, capture and replacement fixtures; the list of extension-opening
  conflicts with the legacy form as the migration path; result and absence
  rules; the AST contract; the resource policy format; and an audit of Nupp's
  own pattern strings, fixing accidental extension openings by parsing, never
  by deleting escapes.
- **PAT01 Checked eval.** An explicitly selected checked eval path for generated
  Nupp, using the normal checker, imports and graph lowering, with eval
  admission, accounting and containment. Compiled-tier publication of
  evaluated code is later work, outside these tasks.
- **PAT02 Shared parser and AST.** One Nupp parser for extended and exact Lua
  modes, with canonical immutable nodes, source maps, capture metadata,
  capability class and conservative analysis facts. It replaces the capture
  scanner in `lua.d.nupp`.
- **PAT03 Bounded generated matching.** The regular subset lowers to a
  priority-preserving tagged automaton, or another algorithm with a stated
  bound, emitted as ordinary typed Nupp. Leftmost-first priority and capture
  results are preserved. Balanced and backreference items compile to Nupp with
  the legacy class's budgets. Nothing falls back to a regex engine.
- **PAT04 String APIs and static compilation.** The factory and string overloads;
  static patterns recognized by resolved standard function identity and
  compiled during the build; dynamic text parsed and generated once and cached
  by text, settings, Unicode version and compiler identity, with bounded cache
  growth.
- **PAT05 Unicode.** Explicit UTF-8 mode with versioned tables generated from
  Unicode data and implemented in Nupp. Grapheme matching and normalization are
  not implied.
- **PAT06 Scalar and SIMD optimization.** On the derived tiers:
  literal comparisons, class tests, first-byte filters, capture-free paths and
  SIMD scans through ordinary Nupp SIMD, each kept only with a measured benefit.
- **PAT07 Tests and measurements.** Semantic, AST, generator and eval suites;
  static and dynamic equivalence fuzzing; the resource gates above; and
  paired timing against `corepattern.nupp` and Rust regex.
- **PAT08 Adoption.** Audit callers' pattern constructs and migrate them to
  `string.pattern` and the standard string functions. Update declarations
  and documentation and publish the resource profiles.

## Tasks

- [ ] `patterns-syntax` PAT00 Freeze pattern syntax, results and compatibility
  - Depends on spec: `landing-stage-2`
  - Door: one-way: plain-string `%{` changes meaning for every existing caller of `string.find`, `match`, `gmatch` and `gsub`, and the frozen pattern language is what user code is written in.
  - Every language and result decision has a fixture.
  - Unknown syntax is read the same way by the checker, the static compiler and the runtime parser.
  - The optional-capture policy is decided and tested for strings and Patterns.
- [ ] `nupp-text-patterns-group-1` Complete the prerequisites (**PARALLEL**)
  - [ ] `patterns-checked-eval` PAT01 Add a checked eval path for generated Nupp
    - Generated typed source evaluates through the normal checker and runs on the core.
    - Eval compile admission, memory, work and cancellation limits are enforced and tested.
  - [ ] `patterns-parser-ast` PAT02 Build the shared pattern parser and immutable AST
    - Door: one-way: `Pattern.ast` is a public, versioned data contract user code reads.
    - The same text and settings give equivalent ASTs and diagnostics through literal calls, constructor calls and dynamic strings.
    - Pattern.ast is deeply immutable and unchanged by compilation.
- [ ] `patterns-bounded-matching` PAT03 Generate bounded pattern matchers in Nupp
  - [ ] `patterns-regular-automaton` Generate the regular-class tagged automaton
    - Results agree with corepattern.nupp on Lua-syntax fixtures in the regular class.
    - Deterministic work counters show the stated bound on hostile ambiguous inputs.
  - [ ] `patterns-legacy-class` Generate legacy-class balanced and backreference matching
    - Results agree with corepattern.nupp on Lua-syntax fixtures that use balanced matching or backreferences, and each run stays within the legacy class's budgets.
  - [ ] `patterns-work-account` Charge the shared work account and use fallible scratch
    - Every generated path charges the shared work account and uses fallible scratch.
- [ ] `patterns-string-and-unicode` Wire string APIs and implement UTF-8 mode (**PARALLEL**)
  - [ ] `patterns-string-api` PAT04 Route the string functions and static patterns through Pattern
    - Door: one-way: adds `string.pattern`, the `Pattern` type and the Pattern overloads of the string functions, which user code calls.
    - find, match, gmatch and gsub agree across static and dynamic strings and Patterns, including exact Lua mode and nested callbacks.
    - A static-only matcher needs no runtime pattern compilation.
  - [ ] `patterns-unicode` PAT05 Add explicit UTF-8 pattern mode
    - Door: one-way: adds the public `unicode=true` mode of `string.pattern`, which user code selects.
    - Static and dynamic results agree for the specified Unicode feature set.
    - `docs/reference/patterns.md` lists the Unicode table bytes and the package size delta.
- [ ] `nupp-text-patterns-group-3` Run independent work (**PARALLEL**)
  - [ ] `patterns-optimization` PAT06 Optimize generated matchers on the derived tiers
    - Depends on spec: `partial-evaluation-compiler`
    - Outputs and bounded-work properties are unchanged by optimization.
    - Each kept optimization has a paired measured benefit on its intended workload.
  - [ ] `nupp-text-patterns-group-2` Adopt patterns after testing
    - [ ] `patterns-tests` PAT07 Test and measure patterns, including the resource gates
      - [ ] `patterns-semantic-suites` Add the semantic, AST, generator and eval suites and equivalence fuzzing
        - The semantic, AST, generator and eval suites and the static and dynamic equivalence fuzzing run in CI and pass.
      - [ ] `patterns-resource-gates` Test every resource gate in both matching classes
        - Every resource gate in the design passes in both matching classes on every available tier.
      - [ ] `patterns-timing` Measure paired timing against `corepattern.nupp` and Rust regex
        - Depends on spec: `partial-evaluation-compiler`
        - `docs/learn/performance/patterns.md` records the paired timing against `corepattern.nupp` and Rust regex, in a section separate from the work-counter complexity results.
    - [ ] `patterns-adoption` PAT08 Complete Pattern adoption and migrate remaining legacy callers
      - Migrated callers use `string.pattern` and the standard string functions. Verify the package closure stays free of the retired regex provider.
      - Door: one-way: the published numeric resource profiles are limits user code is written against.
      - `docs/reference/patterns.md` lists the numeric resource profiles and the regular versus legacy guarantees.
