---
order: 135
title: Serialization bindings
---

# Serialization bindings

A binding defines how a value is read and constructed, and a codec chooses its
wire representation. Select the binding at the call site:

```nupp
local json = serde.json
local record User
    id: uint32
    name: string?
end
local users = serde.binding(User)
local bytes = json.encode(users, User(id = 41, name = "Ada"))
local restored = json.decode(users, bytes)
assert(restored.id == 41 and restored.name == "Ada")
```

## Declaration bindings

`serde.binding(T)` uses the declaration's field access and construction rules.
It supports records, structs, defaults, and recursive types without a derive.
Missing required fields and unsupported construction fail explicitly; a custom
binding supplies different construction rules when needed.

Nullable values and homogeneous literal unions use their declared carriers.
Record unions need an explicit adapter that chooses their discriminator and
wire representation; the declaration binding does not infer a protocol.

Structs are read field by field. Pointer fields need an explicit adapter that
establishes their ownership and extent.

A declaration can have several bindings. The binding selected for a saved game
can differ from the one selected by a service model, even when both use the
same Nupp record.

## JSON mappings

Mapping options belong to a binding. A field mapping is a whitelist:

```nupp
local json = serde.json
local record User
    name: string
    token: string?
end
local publicuser = serde.binding(User, serde.Options(
    fields = {name = serde.FieldOptions(name = "displayName")},
    unknownmembers = "ignore"
))
assert(json.encode(publicuser, User(name = "Ada")) == "{\"displayName\":\"Ada\"}")
assert(json.decode(publicuser, "{\"displayName\":\"Ada\"}").token == nil)
```

Omitted fields must have a default or compatible construction mapping before
decoding is selected. An encode-only mapping can omit required fields.
`serde.iso8601seconds` maps an integer epoch-seconds field to a timestamp;
other conversions use an explicit adapter.

`json.encodeinto(binding, value, buffer)` appends to an [](bytes.Buffer) and
restores its previous contents if serialization fails; `json.decodebuffer`
decodes the text one holds. `json.codec(policy)`
makes a codec with a model-owned policy and its own bounded cache.

## XML

[XML](xml.md) covers `serde.xml`: a typed codec that decodes elements straight
into records and takes a binding made here, a pull reader, an element tree and
a writer, and the options that cost speed.

## Schema-free JSON

`serde.json.encode` and `serde.json.decode` use a binding. Use
`serde.json.encodevalue` and `serde.json.decodevalue` for tables and scalar
values without a schema:

```nupp
local bytes = serde.json.encodevalue({name = "Ada"})
local value, reason = serde.json.decodevalue(bytes)
assert(reason == nil and value.name == "Ada")
```

`decodevalue` returns `nil` and a reason for malformed input. Pass
`serde.json.NULL` as its second argument to retain JSON nulls.

## YAML

`serde.yaml` reads and writes YAML through the pinned libyaml, with the same
verbs as `serde.json`: `decode` and `encode` for a binding, `decodevalue`,
`decodeall` and `encodevalue` for values without a schema. A binding's renames,
defaults and strictness apply unchanged:

```nupp:fragment
local record Config
    name: string
    port: integer = 8080
end
local configs = serde.binding(Config)
local config = serde.yaml.decode(configs, "name: watchashow\n")
assert(config.port == 8080)
print(serde.yaml.encode(configs, config)) -- name: watchashow
                                          -- port: 8080
```

Decoding reads the YAML 1.2 core schema and refuses what lies outside it
rather than guess: `yes`, `no`, `on` and `off` are strings, and a tag beyond
the core schema's, YAML 1.1's merge key `<<`, a key that is a collection,
null or a float, and a key repeated after resolution are errors that name the
construct. Input bytes, collection depth and materialized nodes are bounded --
64 MiB, 256 and a million by default, aliases expanded, which
`{maxbytes = ..., maxdepth = ..., maxnodes = ...}` changes per call -- so a
document of nested aliases stops at the limit rather than growing. A failure is
a `serde.Error` with the path, byte offset, line and column where it happened.

Encoding writes block-style YAML. A string is plain only when it reads back as
the same string under both YAML 1.2 and YAML 1.1, and double-quoted otherwise,
so `"yes"` stays a string for every reader; keys are sorted and a record keeps
its field order, so the same value always writes the same text.

`serde.yaml` runs on the native core and is a builtin: a program that never
requires it carries none of it, and `nupp build --without yaml` strips it
([builtins](../../projects/builtins.md)). `serde` itself does not require it,
so a JSON program carries no YAML.

## Model-owned bindings

A model library owns its member identities, schemas, traits, and registry.
Its adapter implements the shared Reader/Writer contract, while its codec
policy interprets protocol traits such as names, timestamp representations,
XML namespaces, and numbered binary fields.

The erased `Binding<T>` keeps the value type invariant and hides the model's
member type. Generic consumers can use it without importing that model or
turning its schema into a standard-library schema first. `serde.access(T)`
exposes a declaration's fields and constructor to a model that maps an existing
record.

[](serde.adapters) builds scalar, list, and structure adapters over the
model's own member type:

```nupp
local adapters = serde.adapters
local json = serde.json
local record Member is serde.Member
    @readonly name: string
    @readonly index: integer?
    @readonly shapeId: string
end
local function textbinding(member: Member): serde.Binding<string>
    return serde.Bound<string, Member>(adapter = adapters.text(member))
end
local binding = textbinding(Member(name = "title", shapeId = "example#Title"))
assert(json.codec(json.membernamepolicy):encode(binding, "Dune") == "\"Dune\"")
```

A new codec implements `serde.Writer` and `serde.Reader`;
[](serde.codec) supplies the number, timestamp, error-path, and context
rules the built-in codecs follow.

The model's JSON policy interprets those handles. Callers pass that policy to
`json.codec(policy)`; the default JSON policy only selects standard declaration
and document conventions, and refuses other members rather than guess at their
traits. `json.membernamepolicy` writes a model's members under their own names.

Operation routing remains with the model library. A Smithy request can select
separate header, query, and body writers, with streaming members handled by
the transport.

## Documents

Documents retain semantic values, schema context, and their source codec and
profile. They distinguish a document boundary from its contents, so a protocol
can interpret a document-valued member separately from the value inside it.

```nupp
local document = serde.document
local json = serde.json
local adapter = document.adapter()
local value = document.object({
    document.Entry(name = "count", value = document.numbertoken("18446744073709551615")),
    document.Entry(name = "payload", value = document.null())
})
assert(json.encodedocument(adapter, value) == "{\"count\":18446744073709551615,\"payload\":null}")
```

The value vocabulary includes exact integers, numeric tokens, decimals,
width-preserving floats, bytes, timestamps, lists, tuples, maps, structures,
unions, and model-defined atoms. A codec rejects values it cannot represent.
Absent members, explicit null, and present values remain distinct.
`json.decodedocument(adapter, bytes)` reads contents and attaches source
context.

Context values are keyed by [](types.Key)s. Child documents retain
inherited model and member context after the input reader is dropped; borrowed
reader handles expire when the callback returns. Unknown content can be retained as an owned value with
its original identity and profile, and an incompatible target protocol can
refuse replay.

## Typed views

A typed view retains its value and explicit binding without building a document
tree. Serialization reads the current value through that binding:

```nupp
local document = serde.document
local json = serde.json
local record Counter
    count: integer
end
local binding = serde.binding(Counter)
local owner = Counter(count = 1)
local view = document.view(binding, owner)
local snapshot = view:snapshot()
owner.count = 2
local adapter = document.viewadapter(binding)
assert(json.encodedocument(adapter, view) == "{\"count\":2}")
assert(json.encodedocument(adapter, snapshot) == "{\"count\":1}")
```

Views require Copyable values and retain their binding and optional context.
`view:document()` materializes logical contents for exploration. `snapshot()`
reconstructs a detached value through the same binding, retaining its model and
context; it requires that binding to support reconstruction. Model libraries
can provide their own document adapters for other snapshot semantics.

Use `codec:decode(adapter:contents(), bytes)` when reading a typed view through
its model's wire policy. `decodedocument` reads logical document contents; a
model-specific document adapter owns any additional interpretation of those
contents.

## Caching

A codec works out what a binding needs the first time it sees it: names, field
dispatch, construction, and conversions, or a compiled decoder on native AOT.
It keeps that work per binding, so later calls skip it. A failed selection is
kept too, so a bad binding fails the same way each time without being retried.

Caches are bounded at 256 bindings by default and retain no serialized values
or borrowed reader handles. `json.codec(policy, capacity)` and
`native.codec(capacity)` make a codec with a cache of its own, which
`codec:clear()` empties; `document.clear()` empties the cache behind
`document.into`. Decoders already handed out keep working after a clear.

## Owned results

A successful decode transfers an owning result to its caller. An owning
binding provides a typed consuming `drop` function, so a codec can drop a result
it rejects after an adapter returns, such as when the adapter leaves its reader
unconsumed.

`serde.Bound<T, Member>` requires Copyable values. `serde.OwnedBound<T, Member>`
also takes the `drop` function, and document adapters carry the same contract.
A construction failure drops the partial draft. A failure raised while dropping
is kept in the error's `suppressed` list, beside the original cause.

## Native persistence

`serde.native` reads and writes a versioned binary frame through the
same bindings. It preserves rich scalar values and document boundaries, and
refuses unsupported hosts before selecting a binding.

```nupp
local native = serde.native
local record Save
    level: integer
    inventory: {string}
end
local saves = serde.binding(Save)
local bytes = native.encode(saves, Save(level = 12, inventory = {"key"}))
assert(native.decode(saves, bytes).inventory[1] == "key")
```

Native persistence stores finite value trees. It does not preserve shared
object identity, execute code from the input, or save process handles.
`document.storeregistry()` saves a [](types.Store) through an explicit
registry of entry names, bindings, versions, and migrations, and any codec
carries the snapshot through `document.storebinding()`.

A value with no binding uses `serde.native.encodevalue` and `decodevalue`.
The native core reads and writes LuaJIT's plain-value wire format without a
binding frame. `encodevalueinto` appends a value to a `bytes.Buffer`, and
`decodevaluefrom` reads one value at a time. Values can share a stream with
raw bytes.

```nupp
local native = serde.native
local stream = bytes.Buffer.create()
native.encodevalueinto({name = "Transform2D", count = 3}, stream)
stream:put("\1\2\3")
assert(native.decodevaluefrom(stream).count == 3)
assert(stream:get(3) == "\1\2\3" and #stream == 0)
```

Unbound values carry no schema identifier or version. The application decides
how to use the decoded value. Decode only bytes from a source you trust.

The frame is not compatible with the previous JSON store snapshot format.
Read old snapshots with the previous codec and write them through an explicit
binding and registry before changing the reader. Native frames reject unknown
versions rather than guessing a layout.

## Runtime support

JSON and native persistence both run on the native core. Custom adapters use the
visitor path.

## Migration

Use `serde.binding(T)` in place of `serde.of(T)` and pass the binding to a
codec. Type-level JSON methods and serialization derives are replaced by
explicit mappings; declaration defaults and custom construction remain part
of the selected binding.

Run `nupp migrate path/to/model.nupp` to migrate local declarations and
their JSON calls. The command checks the replacement before changing the file.
It removes JSON annotations, creates explicit field mappings, and preserves
`fromJSON`'s old value/error convention with a local `pcall` helper.

Generic declarations, imported callers, record unions, and nested declarations
with distinct JSON policies need explicit binding selection. Migration refuses
ambiguous rewrites instead of dropping their policies. Handwritten methods named
`writejson` or `fromJSON` remain ordinary methods.

| Previous API | Explicit binding API |
| --- | --- |
| `serde.of(User)` | `serde.binding(User)` |
| `codec:prepare(binding):encode(value)` | `codec:encode(binding, value)` |
| `User.fromJSON(bytes)` | `json.decode(binding, bytes)` |
| `value:writejson(writer)` | `json.writevalue(binding, value, writer)` |
| `@json(name = "id")` | `serde.FieldOptions(name = "id")` |
| `@json(omit = true)` | Leave the field out of the mapping whitelist |

Serialization errors are raised with their logical path and original cause.
Use `pcall` when the surrounding API returns errors as values. There is no
public preparation step or serialization derive to add to the declaration.
