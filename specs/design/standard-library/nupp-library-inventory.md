---
category: Standard library
---

# Nupp standard library inventory

Only public APIs belong in these tables. Use them to plan the
[language migration](../../todo/language/nupp-language-contract.md#design).
Use `math.u32.rotateleft` for rotation and [`math.Random`](../../../docs/learn/runtime/math.md#random-sequences)
for independent random sequences.

## Reading the tables

Combine the owner with each name in its row. `Global` has no prefix.
Rows include functions, explicit constructors, methods, metamethods and
compile-time operations. The last column includes types, constants, fields
and callback slots. Overloads share a name. Inherited members appear on the
declaring type. `assert` is a callable global. `math.geometry`
is a namespace whose three children have their own entries.

- **Keep** the operation for its Nupp use case. Preserve its checked
  semantics, including effects, lifetimes and target availability.
- **Change** the public contract as described below.
- **Retire** the public name after migrating callers. Omit it immediately
  if it exists only as an unused declaration.

These are migration decisions. A row does not establish runtime support.
The checked module owns the signature. Keep this inventory in sync while
the migration is open, then use the generated reference for the living API.

## Changes and replacements

- Replace `pcall` and `xpcall` with typed results, task boundaries and
  `assert.raises`, as [error handling](../../todo/language/error-handling.md)
  says.
- Compile text with `compiler.compile<T>` and files with `compiler.load<T>`.
  Both return `unit, nil` or `nil, err`. Evaluate with
  `unit:run(imports)`. Retire binary dumping and loading.
  Replace `require` with `import` statements, as
  [imports](../../todo/language/imports.md) says. Replace environment and
  `package` mutation with instance configuration. Remove Lua version probes and
  use explicit host capabilities where needed.
- Replace `setmetatable` and `getmetatable` with methods of the
  [method protocol](../../todo/language/retire-metatables.md#design), and
  `rawget`, `rawset`, `rawequal` and `rawlen` with indexing, `==` and `#`.
  A `.nupp` module can't use the six names. `.lua` files keep them.
- Restrict `debug.getinfo` to read-only function and source metadata.
  Keep `debug.traceback` and the logging, benchmark and reload modules.
  Use runtime tooling for instrumentation and compiler metadata for
  captures. Do not expose LuaJIT controls or stack mutation.
- Keep `collectgarbage()`, `collect` and `count`. Use `count` in place
  of `gcinfo`. Keep `stop`, `restart` and `isrunning` internal. Retire
  `step`, `incremental`, `generational` and `param` including `minormul`,
  `majorminor`, `minormajor`, `pause`, `stepmul` and `stepsize`.
  Use owned resources and `defer` in place of proxies and finalizers.
- Replace `bytes.allocator` and the `allocator` option on arrays and buffers
  with [`Region<T>`](../../todo/runtime/regions.md#replacing-bytesallocator),
  once a region can hold their bytes.
- Use `table.unpack` for `unpack`. Replace `table.maxn` with explicit
  iteration for sparse numeric keys. Sequence length answers a different
  question.
- Use `math.atan(y, x)` for `math.atan2(y, x)` and `x ^ y` for
  `math.pow(x, y)` after checking the numeric conversions and edge cases.
  Keep `math.random` and `math.randomseed` local to an instance.
  To import a saved four-word checkpoint, pass it to
  [`math.Random:setstate`](../../../docs/learn/runtime/math.md#random-sequences)
  once. Save the opaque string returned by `state()` for subsequent runs.
- Replace `bit` calls with typed operators and `math.i32` or `math.u32`.
  Check signed results, rotations, shift counts and variadic folds.
  Migrate byte swaps and hex formatting explicitly with byte operations
  and formatting. Preserve width, order, padding and case.
- Use checked `cdef` bindings, `types` layout queries, owned buffers and
  registered providers for native access. Private host adapters may use
  an older host's `ffi` while migrating. Keep callback lifetimes explicit.

## Coverage

The inventory covers 3,286 names. Keep or change 1,911 operations and
1,258 types, fields and values. Retire 92 operations and 25 other names.
Count each overload set once and count renamed operations under the new
name. Proposed additions are counted separately.

Generate the public modules with the same source list as the site.

```sh
./bin/nupp doc --target docs --kind json -o build/library.json
./bin/nupp test --case=doctest/everyPublishedModuleSaysWhatItIs
```

The [inventory check](../../../tests/helpers/libraryinventory.nupp) walks
each module's items and members, then adds the globals and ambient types
from the built-in index. Every retained path must appear in the right
column, including callable aliases. Every published path needs a decision.
A retired name can disappear as soon as its callers migrate.

### Migration status

The public reference still includes 22 operations marked for retirement.
The four [string pattern functions](../../todo/standard-library/nupp-text-patterns.md#tasks)
remain available during migration. The loaders `dofile`, `load`, `loadfile`
and `loadstring` and the global `unpack` have
[callers to migrate](#callers-to-migrate). The other 13 belong to the
optional `ffi` module. Its `errno`, `metatype`, `offsetof`
and `typeinfo` declarations are gone. The remaining noncallable names are
`_G`, `_VERSION`, the three `ffi` values and six `package` fields.

The initial comparison at `74a608ea0` needed a separate source audit
for exported geometry methods, generator methods, frame measurement,
the command-line parser and SIMD overloads. These entries now appear
under their public owners. See
[public visibility](../../../docs/learn/tooling/documentation.md#public-surface)
for the rules that keep implementation details private.

## Proposed public additions

The [snapshot design](../runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#restore-policies)
adds these to `nupp.snapshot`. `policy` and `RestoreContext` have
shipped; the rest are proposed.

| Public call | Purpose |
| --- | --- |
| `nupp.snapshot.policy<T, D>` | Declare a type's restore policy in its own package, as an exported constant. |
| `nupp.snapshot.capture` | Capture a game at its next capture point, with the `drain` deadline and `ontimeout` choice. |
| `nupp.snapshot.point` | Say where a program can be captured, such as at the end of a frame. |
| `nupp.snapshot.atomic` | Delay a capture until a function returns. |
| `nupp.snapshot.recompute` | Rebuild one value from a captured recipe on restore. |
| `nupp.snapshot.readback` | Copy one value's contents at capture. |
| `nupp.snapshot.lose` | Make one value fail on use after restore. |

| Owner | Types, fields and values |
| --- | --- |
| `nupp.snapshot` | `RestoreContext`, `SizeReport` |
| `nupp.snapshot.RestoreContext` | `mode`, `path` |

## Globals and assertions

| Owner | Decision | Operations | Types, fields and values |
| --- | --- | --- | --- |
| Global | Keep | `assert`, `error`, `ipairs`, `next`, `pairs`, `print`, `select`, `tonumber`, `tostring`, `type` | `Add`, `Bits`, `Close`, `Concat`, `Div`, `Drop`, `Eq`, `FromLiteral`, `FromMapLiteral`, `Hash`, `IDiv`, `Index`, `IndexMut`, `Iterable`, `Iterator`, `Len`, `Mod`, `Mul`, `Neg`, `Numeric`, `Ord`, `Pow`, `Set`, `Sub`, `ToString` |
| `errors` | Keep | `settle` | `Text` |
| `errors.Text` | Keep | `chain`, `find`, `message` | `cause`, `error`, `text`, `typename` |
| Global | Change | `collectgarbage` |  |
| Global | Retire | `getmetatable`, `pcall`, `rawequal`, `rawget`, `rawlen`, `rawset`, `require`, `setmetatable`, `xpcall` |  |
| `assert` | Keep | `contains`, `deepeq`, `eq`, `fail`, `falsy`, `ge`, `gt`, `isnil`, `istype`, `le`, `lt`, `matches`, `ne`, `near` |  |
| `assert` | Keep | `notcontains`, `notmatches`, `notnil`, `raises`, `truthy` |  |
| `assert.suite` | Keep | `cases`, `fact`, `fixture`, `isnotexecuted`, `isskip`, `metric`, `notexecuted`, `notexecutedreason`, `requirecapability`, `skip`, `skipreason`, `work` |  |
| `Set` | Keep | `__len` |  |

## Collections and text

| Owner | Decision | Operations | Types, fields and values |
| --- | --- | --- | --- |
| `grammar` | Keep | `buffer`, `compile` | `Buffer`, `Change`, `Cursor`, `Document`, `Options`, `Parser`, `Tape` |
| `grammar.Buffer` | Keep |  | `choice`, `count`, `far`, `frame`, `limit`, `pos`, `scratch`, `space`, `stop`, `text`, `top`, `words` |
| `grammar.Change` | Keep |  | `first`, `inserted`, `parsed`, `removed` |
| `grammar.Cursor` | Keep | `length`, `lexeme`, `next`, `start` | `offset`, `tape` |
| `grammar.Document` | Keep | `edit` | `parser`, `tape` |
| `grammar.Options` | Keep |  | `budget`, `emit`, `restart`, `root` |
| `grammar.Parser` | Keep | `document`, `parse`, `parseinto` | `budget`, `code`, `entry`, `restart` |
| `grammar.Tape` | Keep | `cursor` | `count`, `text`, `words` |
| `grammar.abnf` | Keep | `grammar` | `Node`, `Rules` |
| `grammar.abnf.Node` | Keep |  | `body`, `exact`, `first`, `hi`, `items`, `kind`, `last`, `lo`, `name`, `points` |
| `grammar.analysis` | Keep | `analyze`, `boundary` | `First`, `Index` |
| `grammar.analysis.First` | Keep |  | `bytes`, `empty`, `single` |
| `grammar.automaton` | Keep | `build` | `Options`, `State` |
| `grammar.automaton.Options` | Keep |  | `literals`, `root`, `symbols` |
| `grammar.automaton.State` | Keep |  | `accept`, `edges` |
| `grammar.machine` | Keep | `buffer`, `compile`, `run` | `Buffer`, `Code` |
| `grammar.machine.Buffer` | Keep |  | `choice`, `count`, `far`, `frame`, `limit`, `pos`, `scratch`, `space`, `stop`, `text`, `top`, `words` |
| `regex` | Keep | `compile`, `escape`, `trycompile` | `Error`, `Match`, `Options`, `Regex` |
| `regex.Error` | Keep |  | `message`, `start`, `stop` |
| `regex.Match` | Keep | `get`, `span` | `start`, `stop`, `text` |
| `regex.Options` | Keep |  | `cancelled`, `crlf`, `dotall`, `extended`, `ignorecase`, `lazy`, `multiline`, `nestlimit`, `patternlimit`, `repetitionlimit`, `sizelimit`, `unicode`, `worklimit` |
| `regex.Regex` | Keep | `each`, `find`, `replace`, `split`, `test` | `groups`, `names`, `source` |
| `region` | Keep | `create` | `Region` |
| `region.Region` | Keep | `close` | `root` |
| `string` | Keep | `byte`, `char`, `codes`, `count`, `cutprefix`, `cutsuffix`, `endswith`, `fields`, `format`, `fromcodes`, `has`, `index` |  |
| `string` | Keep | `len`, `lines`, `lower`, `rep`, `replace`, `reverse`, `rindex`, `split`, `startswith`, `sub`, `trim`, `trimend`, `trimstart`, `upper` |  |
| `string` | Keep | `byteat` |  |
| `string` | Retire | `find`, `gmatch`, `gsub`, `match` |  |
| `table` | Keep | `capacity`, `clear`, `clone`, `concat`, `contains`, `createset`, `fill`, `freeze`, `insert`, `isfrozen`, `keyset`, `move`, `new`, `newhashset` | `Array`, `Pool`, `Set` |
| `table` | Keep | `pack`, `remove`, `reserve`, `setintersect`, `setsubtract`, `setunion`, `sort`, `unpack` |  |
| `table` | Keep | `extend`, `getorinsert`, `toset` | `keys`, `sortedkeys` |
| `table.Array` | Keep | `alloc`, `bytes`, `destroy`, `layoutof`, `newarray`, `read`, `scalar`, `write` | `count`, `FieldLayout`, `fingerprint`, `float`, `InstanceLayout`, `int16`, `int32`, `int64`, `int8`, `Layout`, `number`, `Scalar`, `SegmentLayout`, `storagekind` |
| `table.Array` | Keep |  | `Token`, `uint16`, `uint32`, `uint64`, `uint8` |
| `table.Array.FieldLayout` | Keep |  | `alignment`, `ctype`, `elementsize`, `identity`, `name`, `ordinal` |
| `table.Array.InstanceLayout` | Keep |  | `bytesize`, `count`, `segments` |
| `table.Array.Layout` | Keep | `forcount` | `alignment`, `fields`, `fingerprint`, `name` |
| `table.Array.SegmentLayout` | Keep |  | `bytecount`, `field`, `offset` |
| `table.Pool` | Keep | `acquire`, `constructor`, `free`, `live`, `pages`, `release`, `reserve`, `reset`, `used` | `capacity` |
| `utf8` | Keep | `decodeat`, `decodebefore`, `encode`, `isvalid`, `len`, `offset`, `truncate`, `validprefixlen` |  |

## Math and geometry

`math.geometry` groups `f32`, `f64` and `camera`. Each precision owns
the methods on its exported types.

| Owner | Decision | Operations | Types, fields and values |
| --- | --- | --- | --- |
| `math` | Keep | `abs`, `acos`, `asin`, `ceil`, `cos`, `dtangle`, `exp`, `floor`, `fmod`, `lerp`, `log`, `max`, `min`, `sin` | `huge`, `maxinteger`, `mininteger`, `pi` |
| `math` | Keep | `sqrt`, `tan`, `tointeger`, `type`, `wrapangle` |  |
| `math` | Keep | `deg`, `frexp`, `ldexp`, `modf`, `rad` |  |
| `math` | Change | `atan`, `random`, `randomseed` | `Random` |
| `math.f32` | Keep | `add`, `div`, `exp`, `fma`, `frombf16bits`, `frombits`, `fromf16bits`, `max`, `min`, `mul`, `narrow`, `round`, `sqrt`, `sub` |  |
| `math.f32` | Keep | `tobf16bits`, `tobits`, `tof16bits` |  |
| `math.geometry.camera` | Keep | `tryMatricesInto` |  |
| `math.geometry.f32` | Keep |  | `Aabb2`, `Aabb3`, `Mat3`, `Mat4`, `Quat`, `Transform3`, `Vec2`, `Vec3`, `Vec4` |
| `math.geometry.f32.Aabb2` | Keep | `contains`, `empty`, `expand`, `expandInto`, `isValid`, `merge`, `mergeInto`, `overlaps`, `tryTransform`, `tryTransformInto` | `max`, `min` |
| `math.geometry.f32.Aabb3` | Keep | `contains`, `empty`, `expand`, `expandInto`, `isValid`, `merge`, `mergeInto`, `overlaps`, `tryTransform`, `tryTransformInto` | `max`, `min` |
| `math.geometry.f32.Mat3` | Keep | `basis`, `basisInto`, `identity`, `identityInto`, `mul`, `mulInto`, `scale`, `scaleInto`, `translation`, `translationInto`, `transpose`, `transposeInto`, `tryInverse`, `tryInverseInto` | `m` |
| `math.geometry.f32.Mat4` | Keep | `basis`, `basisInto`, `identity`, `identityInto`, `mul`, `mulInto`, `scale`, `scaleInto`, `transformDirection`, `transformDirectionInto`, `transformPoint`, `transformPointInto`, `translation`, `translationInto` | `m` |
| `math.geometry.f32.Mat4` | Keep | `transpose`, `transposeInto`, `tryInverse`, `tryInverseInto`, `tryPerspective`, `tryPerspectiveInto`, `tryProject`, `tryProjectInto` |  |
| `math.geometry.f32.Quat` | Keep | `axisAngle`, `axisAngleInto`, `conjugate`, `conjugateInto`, `identity`, `identityInto`, `mul`, `mulInto`, `nlerp`, `nlerpInto`, `rotate`, `rotateInto`, `slerp`, `slerpInto` | `w`, `x`, `y`, `z` |
| `math.geometry.f32.Quat` | Keep | `toAxisAngle`, `toAxisAngleInto`, `tryInverse`, `tryInverseInto`, `tryNormalize`, `tryNormalizeInto` |  |
| `math.geometry.f32.Transform3` | Keep | `compose`, `composeInto`, `toMatrix`, `toMatrixInto`, `transformDirection`, `transformDirectionInto`, `transformPoint`, `transformPointInto`, `tryInverse`, `tryInverseInto` | `rotation`, `scale`, `translation` |
| `math.geometry.f32.Vec2` | Keep | `add`, `addInPlace`, `addInto`, `copy`, `copyInto`, `dot`, `length`, `lerp`, `lerpInto`, `mul`, `mulInto`, `narrow`, `narrowInto`, `scale` | `x`, `y` |
| `math.geometry.f32.Vec2` | Keep | `scaleInto`, `sub`, `subInto`, `tryNormalize`, `tryNormalizeInto`, `widen`, `widenInto` |  |
| `math.geometry.f32.Vec3` | Keep | `add`, `addInPlace`, `addInto`, `copy`, `copyInto`, `cross`, `crossInto`, `dot`, `length`, `lerp`, `lerpInto`, `mul`, `mulInto`, `narrow` | `x`, `y`, `z` |
| `math.geometry.f32.Vec3` | Keep | `narrowInto`, `scale`, `scaleInto`, `sub`, `subInto`, `tryNormalize`, `tryNormalizeInto`, `widen`, `widenInto` |  |
| `math.geometry.f32.Vec4` | Keep | `add`, `addInPlace`, `addInto`, `copy`, `copyInto`, `dot`, `length`, `lerp`, `lerpInto`, `mul`, `mulInto`, `narrow`, `narrowInto`, `scale` | `w`, `x`, `y`, `z` |
| `math.geometry.f32.Vec4` | Keep | `scaleInto`, `sub`, `subInto`, `tryNormalize`, `tryNormalizeInto`, `widen`, `widenInto` |  |
| `math.geometry.f64` | Keep |  | `Aabb2`, `Aabb3`, `Mat3`, `Mat4`, `Quat`, `Transform3`, `Vec2`, `Vec3`, `Vec4` |
| `math.geometry.f64.Aabb2` | Keep | `contains`, `empty`, `expand`, `expandInto`, `isValid`, `merge`, `mergeInto`, `overlaps`, `tryTransform`, `tryTransformInto` | `max`, `min` |
| `math.geometry.f64.Aabb3` | Keep | `contains`, `empty`, `expand`, `expandInto`, `isValid`, `merge`, `mergeInto`, `overlaps`, `tryTransform`, `tryTransformInto` | `max`, `min` |
| `math.geometry.f64.Mat3` | Keep | `basis`, `basisInto`, `identity`, `identityInto`, `mul`, `mulInto`, `scale`, `scaleInto`, `translation`, `translationInto`, `transpose`, `transposeInto`, `tryInverse`, `tryInverseInto` | `m` |
| `math.geometry.f64.Mat4` | Keep | `basis`, `basisInto`, `identity`, `identityInto`, `mul`, `mulInto`, `scale`, `scaleInto`, `transformDirection`, `transformDirectionInto`, `transformPoint`, `transformPointInto`, `translation`, `translationInto` | `m` |
| `math.geometry.f64.Mat4` | Keep | `transpose`, `transposeInto`, `tryInverse`, `tryInverseInto`, `tryPerspective`, `tryPerspectiveInto`, `tryProject`, `tryProjectInto` |  |
| `math.geometry.f64.Quat` | Keep | `axisAngle`, `axisAngleInto`, `conjugate`, `conjugateInto`, `identity`, `identityInto`, `mul`, `mulInto`, `nlerp`, `nlerpInto`, `rotate`, `rotateInto`, `slerp`, `slerpInto` | `w`, `x`, `y`, `z` |
| `math.geometry.f64.Quat` | Keep | `toAxisAngle`, `toAxisAngleInto`, `tryInverse`, `tryInverseInto`, `tryNormalize`, `tryNormalizeInto` |  |
| `math.geometry.f64.Transform3` | Keep | `compose`, `composeInto`, `toMatrix`, `toMatrixInto`, `transformDirection`, `transformDirectionInto`, `transformPoint`, `transformPointInto`, `tryInverse`, `tryInverseInto` | `rotation`, `scale`, `translation` |
| `math.geometry.f64.Vec2` | Keep | `add`, `addInPlace`, `addInto`, `copy`, `copyInto`, `dot`, `length`, `lerp`, `lerpInto`, `mul`, `mulInto`, `scale`, `scaleInto`, `sub` | `x`, `y` |
| `math.geometry.f64.Vec2` | Keep | `subInto`, `tryNormalize`, `tryNormalizeInto` |  |
| `math.geometry.f64.Vec3` | Keep | `add`, `addInPlace`, `addInto`, `copy`, `copyInto`, `cross`, `crossInto`, `dot`, `length`, `lerp`, `lerpInto`, `mul`, `mulInto`, `scale` | `x`, `y`, `z` |
| `math.geometry.f64.Vec3` | Keep | `scaleInto`, `sub`, `subInto`, `tryNormalize`, `tryNormalizeInto` |  |
| `math.geometry.f64.Vec4` | Keep | `add`, `addInPlace`, `addInto`, `copy`, `copyInto`, `dot`, `length`, `lerp`, `lerpInto`, `mul`, `mulInto`, `scale`, `scaleInto`, `sub` | `w`, `x`, `y`, `z` |
| `math.geometry.f64.Vec4` | Keep | `subInto`, `tryNormalize`, `tryNormalizeInto` |  |
| `math.i32` | Keep | `add`, `andbits`, `fromu32`, `lessorequal`, `lessthan`, `mul`, `notbits`, `orbits`, `rotateleft`, `rotateright`, `shiftleft`, `shiftrightarithmetic`, `sub`, `tou32` |  |
| `math.i32` | Keep | `wrap`, `xorbits` |  |
| `math.quat` | Keep | `add`, `basis`, `conjugate`, `dot`, `fromaxisangle`, `fromto`, `identity`, `inverse`, `len`, `lengthsquared`, `mul`, `nlerp`, `normalize`, `rotate` |  |
| `math.quat` | Keep | `scale`, `slerp`, `sub`, `toaxisangle`, `tomatrix` |  |
| `math.Random` | Change | `constructor`, `integer`, `next`, `range`, `reseed`, `setstate`, `shuffle`, `state` |  |
| `math.u32` | Keep | `add`, `andbits`, `div`, `fromi32`, `leadingzeros`, `lessorequal`, `lessthan`, `mod`, `mul`, `notbits`, `orbits`, `popcount`, `rotateleft`, `rotateright` |  |
| `math.u32` | Keep | `shiftleft`, `shiftrightlogical`, `sub`, `toi32`, `trailingzeros`, `wrap`, `xorbits` |  |
| `math.u64` | Keep | `andbits`, `leadingzeros`, `popcount`, `prefixxor`, `rotateleft`, `rotateright`, `sub`, `trailingzeros` |  |
| `math.vec2` | Keep | `add`, `angle`, `anglebetween`, `cross`, `dist`, `distancesquared`, `dot`, `len`, `lengthsquared`, `lerp`, `movetowards`, `normalize`, `project`, `reflect` |  |
| `math.vec2` | Keep | `rotate`, `scale`, `signedanglebetween`, `sub` |  |

## Vector operations

| Owner | Decision | Operations | Types, fields and values |
| --- | --- | --- | --- |
| `simd` | Keep | `species`, `transpose`, `vectors` | `AlgebraicDot`, `AlgebraicProduct`, `AlgebraicSum`, `All`, `AndBits`, `Any`, `CompensatedSum`, `Count`, `Fixed`, `horizontal`, `IntegerArgMax`, `IntegerArgMin`, `IntegerMax`, `IntegerMin` |
| `simd` | Keep |  | `lane`, `Mask`, `NumberArgMax`, `NumberArgMin`, `NumberMax`, `NumberMin`, `OrBits`, `OrderedDot`, `OrderedProduct`, `OrderedSum`, `PairwiseDot`, `PairwiseProduct`, `PairwiseSum`, `Preferred` |
| `simd` | Keep |  | `PropagatingArgMax`, `PropagatingArgMin`, `PropagatingMax`, `PropagatingMin`, `Reducer`, `reducer`, `Species`, `Vector`, `WrappingProduct`, `WrappingSum`, `XorBits` |
| `simd.AlgebraicDot` | Keep | `add`, `value` |  |
| `simd.AlgebraicProduct` | Keep | `add`, `value` |  |
| `simd.AlgebraicSum` | Keep | `add`, `value` |  |
| `simd.All` | Keep | `add`, `value` |  |
| `simd.AndBits` | Keep | `add`, `value` |  |
| `simd.Any` | Keep | `add`, `value` |  |
| `simd.CompensatedSum` | Keep | `add`, `value` |  |
| `simd.Count` | Keep | `add`, `value` |  |
| `simd.horizontal` | Keep | `algebraicdot`, `algebraicproduct`, `algebraicsum`, `andbits`, `integermax`, `integermin`, `numberargmax`, `numberargmin`, `numbermax`, `numbermin`, `orbits`, `ordereddot`, `orderedproduct`, `orderedsum` |  |
| `simd.horizontal` | Keep | `pairwisedot`, `pairwiseproduct`, `pairwisesum`, `propagatingargmax`, `propagatingargmin`, `propagatingmax`, `propagatingmin`, `wrappingproduct`, `wrappingsum`, `xorbits` |  |
| `simd.IntegerArgMax` | Keep | `add`, `value` |  |
| `simd.IntegerArgMin` | Keep | `add`, `value` |  |
| `simd.IntegerMax` | Keep | `add`, `value` |  |
| `simd.IntegerMin` | Keep | `add`, `value` |  |
| `simd.lane` | Keep | `binary`, `fromstorage`, `intostorage`, `method`, `unary` |  |
| `simd.Mask` | Keep | `__eq`, `__unm`, `all`, `any`, `bits`, `count`, `first`, `select` |  |
| `simd.NumberArgMax` | Keep | `add`, `value` |  |
| `simd.NumberArgMin` | Keep | `add`, `value` |  |
| `simd.NumberMax` | Keep | `add`, `value` |  |
| `simd.NumberMin` | Keep | `add`, `value` |  |
| `simd.OrBits` | Keep | `add`, `value` |  |
| `simd.OrderedDot` | Keep | `add`, `value` |  |
| `simd.OrderedProduct` | Keep | `add`, `value` |  |
| `simd.OrderedSum` | Keep | `add`, `value` |  |
| `simd.PairwiseDot` | Keep | `add`, `value` |  |
| `simd.PairwiseProduct` | Keep | `add`, `value` |  |
| `simd.PairwiseSum` | Keep | `add`, `value` |  |
| `simd.PropagatingArgMax` | Keep | `add`, `value` |  |
| `simd.PropagatingArgMin` | Keep | `add`, `value` |  |
| `simd.PropagatingMax` | Keep | `add`, `value` |  |
| `simd.PropagatingMin` | Keep | `add`, `value` |  |
| `simd.reducer` | Keep | `algebraicdot`, `algebraicproduct`, `algebraicsum`, `all`, `andbits`, `any`, `compensatedsum`, `count`, `integerargmax`, `integerargmin`, `integermax`, `integermin`, `numberargmax`, `numberargmin` |  |
| `simd.reducer` | Keep | `numbermax`, `numbermin`, `orbits`, `ordereddot`, `orderedproduct`, `orderedsum`, `pairwisedot`, `pairwiseproduct`, `pairwisesum`, `propagatingargmax`, `propagatingargmin`, `propagatingmax`, `propagatingmin`, `wrappingproduct` |  |
| `simd.reducer` | Keep | `wrappingsum`, `xorbits` |  |
| `simd.Reducer` | Keep | `add`, `value` |  |
| `simd.Species` | Keep | `convert`, `gather`, `iota`, `load`, `loadpairs`, `loadquads`, `loadtriples`, `map`, `mask`, `narrow`, `over`, `reinterpret`, `scatter`, `scatterunchecked` | `lanes` |
| `simd.Species` | Keep | `splat`, `store`, `storepairs`, `storequads`, `storetriples`, `tail`, `widen` |  |
| `simd.Vector` | Keep | `__add`, `__div`, `__eq`, `__le`, `__lt`, `__mod`, `__mul`, `__sub`, `__unm`, `align`, `compress`, `deinterleave`, `expand`, `extract` |  |
| `simd.Vector` | Keep | `fma`, `insert`, `interleave`, `mulhigh`, `numbermax`, `numbermin`, `orderedprefixsum`, `popcount`, `prefixxor`, `propagatingmax`, `propagatingmin`, `reverse`, `rotateleft`, `rotateright` |  |
| `simd.Vector` | Keep | `saturatingadd`, `saturatingsub`, `swizzle` |  |
| `simd.WrappingProduct` | Keep | `add`, `value` |  |
| `simd.WrappingSum` | Keep | `add`, `value` |  |
| `simd.XorBits` | Keep | `add`, `value` |  |

## Bytes and storage

| Owner | Decision | Operations | Types, fields and values |
| --- | --- | --- | --- |
| `bytes` | Keep | `base64decode`, `base64encode`, `checksum`, `compress`, `digest`, `fnv1a64`, `formats`, `hexdecode`, `hexencode`, `mac` | `Bitset`, `Buffer`, `BufferWriteLease`, `Checksum`, `ChecksumFormat`, `CompressionFormat`, `CompressionReaderOptions`, `CompressionWriter`, `CompressionWriterOptions`, `DeflateRawWriterOptions`, `Digest`, `DigestFormat`, `FormatKind`, `GzipReaderOptions` |
| `bytes` | Keep |  | `GzipWriterOptions`, `Mac`, `MacFormat`, `SharedBytes`, `ZlibWriterOptions` |
| `bytes` | Keep | `u16be`, `u16le`, `u32be`, `u32le`, `u64be`, `u64le` |  |
| `bytes.allocator` | Retire | `arena`, `limit` | `Allocator`, `Arena`, `Block`, `system` |
| `bytes.allocator.Allocator` | Retire | `allocate` |  |
| `bytes.allocator.Arena` | Retire | `allocate`, `close`, `reset` |  |
| `bytes.allocator.Block` | Retire | `close`, `read`, `write` | `alignment`, `size` |
| `bytes.Bitset` | Keep | `andnotwith`, `andwith`, `clear`, `clearall`, `constructor`, `containsall`, `copyfrom`, `count`, `disjoint`, `get`, `isempty`, `nextsetbit`, `orwith`, `overlaps` |  |
| `bytes.Bitset` | Keep | `positionsinto`, `reserve`, `set`, `setonly`, `setrange`, `wordat`, `wordcount`, `xorwith` |  |
| `bytes.Bitset` | Keep | `difference`, `intersection`, `union` |  |
| `bytes.Buffer` | Keep | `__len`, `__tostring`, `capacity`, `close`, `copy`, `create`, `ensure`, `fill`, `freeze`, `get`, `isreleased`, `len`, `put`, `putf` |  |
| `bytes.Buffer` | Keep | `readbits`, `reader`, `readf32`, `readf32be`, `readf64`, `readf64be`, `readi16`, `readi16be`, `readi32`, `readi32be`, `readi64`, `readi64be`, `readi8`, `readstring` |  |
| `bytes.Buffer` | Keep | `readu16`, `readu16be`, `readu32`, `readu32be`, `readu64`, `readu64be`, `readu8`, `reserve`, `reset`, `resize`, `skip`, `span`, `tostring`, `writebits` |  |
| `bytes.Buffer` | Keep | `writef32`, `writef32be`, `writef64`, `writef64be`, `writei16`, `writei16be`, `writei32`, `writei32be`, `writei64`, `writei64be`, `writei8`, `writer`, `writestring`, `writeu16` |  |
| `bytes.Buffer` | Keep | `writeu16be`, `writeu32`, `writeu32be`, `writeu64`, `writeu64be`, `writeu8` |  |
| `bytes.Buffer` | Keep | `putu16be`, `putu16le`, `putu32be`, `putu32le`, `putu64be`, `putu64le`, `putu8` |  |
| `bytes.BufferWriteLease` | Keep | `commit`, `drop`, `span` |  |
| `bytes.Checksum` | Keep | `algorithm`, `close`, `scalar`, `value`, `width` |  |
| `bytes.ChecksumFormat` | Keep | `compute`, `create` | `name`, `width` |
| `bytes.CompressionFormat` | Keep | `compress`, `decompress`, `reader`, `writer` | `name` |
| `bytes.CompressionReaderOptions` | Keep |  | `gzip`, `maxexpansionratio`, `maxoutputbytes`, `unbounded`, `workspacebytes` |
| `bytes.CompressionWriter` | Keep | `close`, `finish` |  |
| `bytes.CompressionWriterOptions` | Keep |  | `deflateraw`, `gzip`, `workspacebytes`, `zlib`, `zstd` |
| `bytes.DeflateRawWriterOptions` | Keep |  | `level` |
| `bytes.Digest` | Keep | `algorithm`, `close`, `digest`, `digestsize`, `hexdigest`, `scalar` |  |
| `bytes.DigestFormat` | Keep | `compute`, `computehex`, `create` | `digestsize`, `name` |
| `bytes.GzipReaderOptions` | Keep |  | `concatenatedmembers` |
| `bytes.GzipWriterOptions` | Keep |  | `level` |
| `bytes.Mac` | Keep | `algorithm`, `close`, `digest`, `digestsize`, `hexdigest`, `scalar` |  |
| `bytes.MacFormat` | Keep | `compute`, `computehex`, `create` | `digestsize`, `name` |
| `bytes.SharedBytes` | Keep | `copy`, `len`, `readfile`, `slice`, `tostring`, `view`, `viewas` |  |
| `bytes.span` | Keep | `destroywritespan`, `fromcarray`, `fromfixedcarray`, `fromstring`, `range`, `writecarray`, `writefixedcarray` | `ByteWriteSpan`, `ChunkSize`, `FixedSpan`, `FixedWritable`, `FixedWriteSpan`, `Range`, `Span`, `Writable`, `WriteChunks`, `WriteSpan`, `WriteSplit`, `WriteToken` |
| `bytes.span.ByteWriteSpan` | Keep | `__index`, `__len`, `__newindex`, `chunks`, `copyfrom`, `drop`, `ref`, `shared`, `slice`, `splitat` | `storagekind` |
| `bytes.span.FixedSpan` | Keep | `__len` |  |
| `bytes.span.FixedWriteSpan` | Keep | `__len`, `shared` |  |
| `bytes.span.Range` | Keep |  | `first`, `last` |
| `bytes.span.Span` | Keep | `__index`, `__len`, `ref`, `slice` | `storagekind` |
| `bytes.span.WriteChunks` | Keep | `__index`, `__len` | `count` |
| `bytes.span.WriteSpan` | Keep | `__index`, `__len`, `__newindex`, `chunks`, `copyfrom`, `drop`, `ref`, `shared`, `slice`, `splitat` | `storagekind` |
| `bytes.span.WriteSplit` | Keep |  | `left`, `right` |
| `bytes.span.WriteToken` | Keep | `drop` |  |
| `bytes.ZlibWriterOptions` | Keep |  | `level` |

## Tasks and events

| Owner | Decision | Operations | Types, fields and values |
| --- | --- | --- | --- |
| `coroutine` | Keep | `cansuspend`, `ChannelLimits`, `checkpoint`, `close`, `create`, `deadline`, `gather`, `iscancellation`, `iscancelled`, `isyieldable`, `MessageArguments`, `newcancellation`, `Parameters`, `race` | `Cancellation`, `Context`, `Nullary`, `ProgressReport`, `Receiver`, `Scope`, `ScopeSnapshot`, `Sender`, `Source`, `Status`, `Task`, `TaskSnapshot`, `Worker` |
| `coroutine` | Keep | `report`, `resume`, `run`, `running`, `scope`, `sleep`, `sleepuntil`, `source`, `status`, `Submitted`, `suspend`, `wakeat`, `wrap`, `yield` |  |
| `coroutine.Cancellation` | Keep |  | `operation`, `reason` |
| `coroutine.Context` | Keep | `source`, `uses` |  |
| `coroutine.host` | Keep | `consumeturn`, `deferturn`, `delegatedcanpark`, `delegatedpark`, `derive`, `install`, `installdriver`, `poll`, `turnavailable` | `Handler`, `Installed`, `Waiting` |
| `coroutine.host.Handler` | Keep | `canpark`, `park`, `shutdown` |  |
| `coroutine.host.Installed` | Keep | `close` | `handler` |
| `coroutine.host.Waiting` | Keep | `onresume`, `ready` | `operation` |
| `coroutine.ProgressReport` | Keep |  | `completed`, `observed`, `percentage`, `phase`, `total`, `unit` |
| `coroutine.Receiver` | Keep | `close`, `receive`, `tryreceive` |  |
| `coroutine.Scope` | Keep | `cancel`, `channel`, `close`, `inspect`, `spawn`, `work`, `worker` |  |
| `coroutine.ScopeSnapshot` | Keep |  | `active`, `admission`, `captured`, `id` |
| `coroutine.Sender` | Keep | `close`, `send`, `trysend` |  |
| `coroutine.Source` | Keep | `release` | `active`, `name`, `order`, `wait` |
| `coroutine.Task` | Keep | `await`, `cancel`, `inspect`, `isdone`, `status` |  |
| `coroutine.TaskSnapshot` | Keep |  | `cancellationReason`, `cancellationRequested`, `cancellationTime`, `captured`, `enqueued`, `id`, `name`, `observed`, `report`, `scope`, `settled`, `started`, `status`, `wait` |
| `events` | Keep | `event`, `id`, `name` | `Allocator`, `Emittable`, `MessageBus`, `Observer` |
| `events.Allocator` | Keep | `acquire`, `release` |  |
| `events.MessageBus` | Keep | `clear`, `constructor`, `contains`, `count`, `deliver`, `emit`, `observe`, `once`, `reset`, `setallocator`, `stop` |  |

## Files, processes and devices

| Owner | Decision | Operations | Types, fields and values |
| --- | --- | --- | --- |
| `io` | Keep | `close`, `cwd`, `input`, `lines`, `open`, `output`, `popen`, `read`, `sep`, `tmpfile`, `type`, `validateuri`, `write` | `Error`, `File`, `Lines`, `Path`, `Process`, `Reader`, `ScalarReader`, `ScalarStream`, `ScalarWriter`, `stderr`, `stdin`, `stdout`, `URI`, `Writer` |
| `io.cli` | Keep | `application`, `arguments`, `colorenabled`, `columns`, `command`, `descriptor`, `getopt`, `isterminal`, `optparser`, `parse`, `schema`, `setcolormode`, `severity`, `style` | `Application`, `ApplicationOptions`, `args`, `argument`, `ArgumentRecord`, `attachedonly`, `ColorMode`, `CommandType`, `Completer`, `CompletionCandidate`, `CompletionRequest`, `DecodeError`, `Invocation`, `longoption` |
| `io.cli` | Keep | `table`, `withcolormode` | `none`, `optionalattached`, `OptParser`, `OptParserConfig`, `Pattern`, `required`, `Runnable`, `shortoption`, `Style`, `SyntaxError`, `Table`, `terminator`, `TokenKind`, `ValueArity` |
| `io.cli.Application` | Keep | `commandhelp`, `complete`, `completion`, `help`, `main`, `resolve` |  |
| `io.cli.ApplicationOptions` | Keep |  | `cwd`, `environment`, `indent`, `labellimit`, `name`, `stderr`, `stdout`, `version`, `width` |
| `io.cli.Completer` | Keep | `complete` |  |
| `io.cli.CompletionCandidate` | Keep |  | `description`, `kind`, `value` |
| `io.cli.CompletionRequest` | Keep |  | `argv`, `commandpath`, `cwd`, `environment`, `field`, `prefix`, `wordindex` |
| `io.cli.DecodeError` | Keep |  | `destination`, `field`, `index`, `kind`, `message`, `option`, `raw` |
| `io.cli.Invocation` | Keep |  | `argv`, `commandpath`, `commandtype`, `options` |
| `io.cli.OptParser` | Keep | `attached`, `index`, `key`, `kind`, `next`, `original`, `pattern`, `raw`, `remaining`, `value` |  |
| `io.cli.OptParserConfig` | Keep |  | `arity`, `exposeterminator`, `patterns`, `stopatfirstargument` |
| `io.cli.Pattern` | Keep |  | `key`, `pattern` |
| `io.cli.Runnable` | Keep | `run` |  |
| `io.cli.Style` | Keep | `blue`, `cyan`, `faint`, `gray`, `green`, `gutter`, `heading`, `magenta`, `path`, `red`, `strong`, `white`, `yellow` | `severity` |
| `io.cli.SyntaxError` | Keep |  | `index`, `key`, `kind`, `message`, `raw` |
| `io.cli.Table` | Keep | `cell`, `clear`, `column`, `gap`, `headings`, `indent`, `row`, `style`, `tostring`, `width`, `write` |  |
| `io.Error` | Keep | `__concat`, `__tostring` | `Kind`, `kind`, `message`, `Mode` |
| `io.File` | Keep | `close`, `flush`, `lines`, `read`, `reader`, `seek`, `setvbuf`, `write`, `writer` |  |
| `io.gamepad` | Keep | `open` | `Axis`, `AxisMoved`, `Button`, `ButtonDown`, `ButtonUp`, `Connected`, `Disconnected`, `Pad`, `Pads` |
| `io.gamepad.AxisMoved` | Keep |  | `axis`, `slot`, `value` |
| `io.gamepad.ButtonDown` | Keep |  | `button`, `slot` |
| `io.gamepad.ButtonUp` | Keep |  | `button`, `slot` |
| `io.gamepad.Connected` | Keep |  | `name`, `slot` |
| `io.gamepad.Disconnected` | Keep |  | `slot` |
| `io.gamepad.Pad` | Keep | `axis`, `button` | `name`, `slot` |
| `io.gamepad.Pads` | Keep | `close`, `get`, `slots` | `events` |
| `io.gpu` | Keep | `workgroups` | `Buffer`, `Context`, `Layout`, `Phases`, `portablescratchbytes`, `portableworkgroupthreads`, `Shared` |
| `io.gpu.device` | Keep | `available`, `open` |  |
| `io.gpu.Buffer` | Keep | `close`, `dimensions`, `isdense`, `isinjective`, `layout`, `strides`, `subview`, `view` | `count` |
| `io.gpu.Context` | Keep | `buffer`, `close`, `download`, `driver`, `enqueuedownload`, `readdownloaded`, `synchronize`, `tensor`, `upload` |  |
| `io.gpu.Layout` | Keep | `asstrided`, `broadcast`, `constructor`, `dimensions`, `extent`, `isdense`, `isinjective`, `offset`, `strides`, `subview`, `transpose` | `count` |
| `io.gpu.Phases` | Keep | `inclusivescan`, `reducesum`, `run`, `scratch` |  |
| `io.gpu.Shared` | Keep | `__index`, `__len`, `__newindex` | `count` |
| `io.http` | Keep | `capabilities`, `file`, `reader` | `Capabilities`, `Client`, `FileBody`, `Options`, `ReaderBody`, `Request`, `RequestBody`, `Response`, `Version` |
| `io.http.Capabilities` | Keep |  | `connectionpolicy`, `protocolversion`, `streamingrequest`, `streamingresponse`, `transportpolicy` |
| `io.http.Client` | Keep | `create`, `pending`, `pump`, `send` |  |
| `io.http.FileBody` | Keep |  | `contenttype`, `path` |
| `io.http.Options` | Keep |  | `compressed`, `connecttimeoutms`, `headers`, `insecurehosts`, `maxbytes`, `maxconnections`, `maxconnectionsperhost`, `maxpendingrequests`, `maxredirects`, `noproxy`, `proxy`, `proxycredentials`, `stalltimeoutms`, `timeoutms` |
| `io.http.Options` | Keep |  | `useragent` |
| `io.http.ReaderBody` | Keep | `close` | `contenttype`, `len`, `reader` |
| `io.http.Request` | Keep | `close` | `body`, `headers`, `maxbytes`, `method`, `stalltimeoutms`, `timeoutms`, `url` |
| `io.http.Response` | Keep | `header`, `headers`, `headervalues`, `ok` | `body`, `status`, `url`, `version` |
| `io.Lines` | Keep | `close`, `isreleased`, `read` |  |
| `io.net` | Keep | `bind`, `connect`, `listen`, `pump` | `Address`, `ConnectOptions`, `Datagram`, `DatagramOptions`, `DirectionView`, `Listener`, `ListenOptions`, `Message`, `Stream` |
| `io.net.tls` | Keep | `tlsclient`, `tlsserver` | `TlsClientOptions`, `TlsServerOptions`, `TlsSession` |
| `io.net.Address` | Keep |  | `host`, `port` |
| `io.net.ConnectOptions` | Keep |  | `host`, `path`, `port`, `sendhighwater`, `timeoutms` |
| `io.net.Datagram` | Keep | `close`, `isreleased`, `joinmulticast`, `leavemulticast`, `port`, `receivefrom`, `sendto`, `setbroadcast`, `setmulticastloop`, `setmulticastttl` |  |
| `io.net.DatagramOptions` | Keep |  | `host`, `port`, `reuseport` |
| `io.net.DirectionView` | Keep | `close`, `flush`, `read`, `readspan`, `scalar`, `write`, `writespan` |  |
| `io.net.Listener` | Keep | `accept`, `close`, `isreleased`, `port` |  |
| `io.net.ListenOptions` | Keep |  | `backlog`, `host`, `path`, `port`, `reuseport` |
| `io.net.Message` | Keep |  | `address`, `len`, `truncated` |
| `io.net.Stream` | Keep | `asreader`, `aswriter`, `close`, `flush`, `isended`, `isreleased`, `localaddress`, `peeraddress`, `pending`, `read`, `readspan`, `scalar`, `setkeepalive`, `setnodelay` |  |
| `io.net.Stream` | Keep | `shutdownwrite`, `write`, `writespan` |  |
| `io.net.tls.TlsClientOptions` | Keep |  | `authority`, `hostname`, `protocols`, `verify` |
| `io.net.tls.TlsServerOptions` | Keep |  | `certificate`, `privatekey`, `protocols` |
| `io.net.tls.TlsSession` | Keep | `close`, `flush`, `handshake`, `isconnected`, `isended`, `isready`, `isreleased`, `isresumed`, `isverified`, `protocol`, `read`, `readspan`, `scalar`, `step` |  |
| `io.net.tls.TlsSession` | Keep | `write`, `writespan` |  |
| `io.Path` | Keep | `__eq`, `__tostring`, `absolute`, `canonicalize`, `extension`, `filename`, `isabsolute`, `isrelative`, `join`, `normalize`, `of`, `parent`, `relativeto`, `resolve` |  |
| `io.Path` | Keep | `stem`, `tostring`, `withextension`, `withfilename` |  |
| `io.Process` | Keep | `close`, `communicate`, `flush`, `isrunning`, `kill`, `lines`, `read`, `reader`, `seek`, `setvbuf`, `wait`, `write`, `writer` | `CommunicateOptions`, `Exit`, `Interest`, `Options`, `pid`, `Provider`, `Reader`, `Result`, `stderr`, `stdin`, `stdout`, `StreamMode`, `Writer` |
| `io.Process.CommunicateOptions` | Keep |  | `input`, `maxoutputbytes` |
| `io.Process.Exit` | Keep |  | `exitcode`, `killed`, `signal`, `timedout` |
| `io.Process.Interest` | Keep |  | `child`, `read`, `write` |
| `io.Process.Options` | Keep |  | `clearenv`, `cwd`, `env`, `mode`, `stderr`, `stdin`, `stdout`, `timeoutms` |
| `io.Process.Provider` | Keep | `closestream`, `kill`, `now`, `poll`, `read`, `reap`, `spawn`, `waitready`, `write` | `readspan`, `writespan` |
| `io.Process.Reader` | Keep | `asreader`, `close`, `isended`, `isreleased`, `poll`, `read`, `readspan` |  |
| `io.Process.Result` | Keep | `succeeded` | `erroroutput`, `exit`, `output` |
| `io.Process.Writer` | Keep | `aswriter`, `close`, `flush`, `isended`, `isreleased`, `offer`, `send`, `write`, `writespan` |  |
| `io.Reader` | Keep | `lines`, `of`, `read`, `readall`, `readinto`, `readspan`, `scalar`, `transferto` |  |
| `io.ScalarReader` | Keep | `atend`, `close`, `readbytes`, `readfloat32`, `readfloat64`, `readint16`, `readint32`, `readint64`, `readint8`, `readuint16`, `readuint32`, `readuint64`, `readuint8`, `remaining` |  |
| `io.ScalarReader` | Keep | `skip` |  |
| `io.ScalarStream` | Keep | `close` |  |
| `io.ScalarWriter` | Keep | `close`, `flush`, `writebytes`, `writefloat32`, `writefloat64`, `writeint16`, `writeint32`, `writeint64`, `writeint8`, `writeuint16`, `writeuint32`, `writeuint64`, `writeuint8` |  |
| `io.URI` | Keep | `__eq`, `__tostring`, `authority`, `concatpath`, `fragment`, `host`, `of`, `password`, `path`, `port`, `query`, `resolve`, `scheme`, `tostring` | `Components` |
| `io.URI` | Keep | `userinfo`, `username`, `withendpoint`, `withfragment`, `withhost`, `withpath`, `withport`, `withquery`, `withscheme`, `withuserinfo` |  |
| `io.URI.Components` | Keep |  | `fragment`, `host`, `path`, `port`, `query`, `scheme`, `userinfo` |
| `io.window` | Keep | `close`, `open` | `OpenOptions`, `Window` |
| `io.window.OpenOptions` | Keep |  | `height`, `title`, `tracksContainer`, `userResizable`, `width` |
| `io.window.Window` | Keep | `frames`, `nextFrame` | `closed`, `height`, `pixelHeight`, `pixelWidth`, `revision`, `scale`, `width` |
| `io.Writer` | Keep | `flush`, `of`, `scalar`, `write`, `writespan` |  |
| `os` | Keep | `appdir`, `appid`, `clock`, `copy`, `date`, `difftime`, `execute`, `exists`, `exit`, `getenv`, `glob`, `info`, `list`, `mkdir` | `AppDir`, `DateFields`, `FileKind`, `FsCaps`, `Info`, `Path`, `TemporaryPath` |
| `os` | Keep | `mktemp`, `mktempdir`, `monotonic`, `persiststorage`, `randombytes`, `readlink`, `remove`, `rename`, `setappid`, `stat`, `symlink`, `time`, `tmpname`, `uuid` |  |
| `os` | Keep | `walltime`, `writeatomic` |  |
| `os.DateFields` | Keep |  | `day`, `hour`, `isdst`, `min`, `month`, `sec`, `wday`, `yday`, `year` |
| `os.FsCaps` | Keep |  | `arbitrarypaths`, `atomicwrite`, `available`, `concurrentopenhandles`, `cwd`, `glob`, `persist`, `rename`, `symlinks`, `tmppaths` |
| `os.host` | Keep | `attached`, `bind`, `bindpost`, `bindsend`, `call`, `post`, `route`, `send` | `Late`, `Policy`, `Pump`, `Route` |
| `os.host.Pump` | Keep | `cancel`, `constructor`, `parked`, `poll`, `start` | `State` |
| `os.host.Route` | Keep | `close`, `dropped` |  |
| `os.Info` | Keep | `__index` | `arch`, `endianness`, `fs`, `parallelism`, `platform`, `pointerbits` |
| `os.TemporaryPath` | Keep | `close`, `isreleased`, `path`, `persist`, `tostring` |  |

## Serialization

| Owner | Decision | Operations | Types, fields and values |
| --- | --- | --- | --- |
| `serde` | Keep | `access`, `binding` | `Access`, `Adapter`, `Atom`, `Binding`, `Bound`, `Child`, `Consumer`, `Context`, `Decimal`, `Description`, `Direction`, `Discard`, `DocumentAdapter`, `DocumentElement` |
| `serde` | Keep |  | `DocumentEntry`, `DocumentMember`, `DocumentReader`, `ElementConsumer`, `EntryConsumer`, `Error`, `ErrorCode`, `FieldOptions`, `FieldView`, `Float`, `Integer`, `IntoConsumer`, `iso8601seconds`, `Kind` |
| `serde` | Keep |  | `Member`, `MemberConsumer`, `Members`, `Options`, `OwnedBound`, `Presence`, `Reader`, `ScalarKind`, `Timestamp`, `UnknownConsumer`, `UnknownReader`, `WireField`, `Writer` |
| `serde.Access` | Keep | `begin`, `constructionerror`, `finish`, `get`, `nested` | `fields`, `info`, `parameters`, `typeindex` |
| `serde.Adapter` | Keep | `describe`, `read`, `write` |  |
| `serde.adapters` | Keep | `atom`, `biginteger`, `bool`, `borrowedget`, `bytes`, `convert`, `copiedget`, `decimal`, `document`, `field`, `float`, `inspect`, `integer`, `layout` | `BorrowGet`, `Construction`, `Conversion`, `CopyGet`, `Field`, `FieldConsumer`, `Get`, `Has`, `IndexedValue`, `Layout`, `Set`, `Slot`, `StructureConsumer` |
| `serde.adapters` | Keep | `list`, `structure`, `text`, `timestamp` |  |
| `serde.adapters.Construction` | Keep | `begin`, `finish` |  |
| `serde.adapters.Conversion` | Keep | `project`, `restore` |  |
| `serde.adapters.Field` | Keep | `accept`, `read`, `write` |  |
| `serde.adapters.FieldConsumer` | Keep | `apply` |  |
| `serde.adapters.IndexedValue` | Keep | `get`, `has`, `remove`, `set` |  |
| `serde.adapters.Layout` | Keep | `add`, `adddefault`, `binding`, `value` |  |
| `serde.adapters.StructureConsumer` | Keep | `apply` |  |
| `serde.Atom` | Keep | `snapshot` | `family` |
| `serde.Binding` | Keep | `accept`, `acceptinto` |  |
| `serde.Bound` | Keep | `accept`, `acceptinto`, `discard` | `adapter` |
| `serde.Child` | Keep | `describe` | `hasdefault`, `member`, `required` |
| `serde.codec` | Keep | `contextbuilder`, `discardfailed`, `float`, `formatdatetime`, `formatepoch`, `integer`, `parsedatetime`, `parseepoch`, `prefixerror`, `wraperror` | `ContextBuilder` |
| `serde.codec.ContextBuilder` | Keep | `freeze`, `set` |  |
| `serde.Consumer` | Keep | `apply` |  |
| `serde.Context` | Keep | `get` | `codec`, `parent`, `profile` |
| `serde.debug` | Keep | `binding`, `derived`, `render`, `renderer`, `write` | `Renderer` |
| `serde.debug.Renderer` | Keep | `cachedbindings`, `clear`, `render`, `write` |  |
| `serde.Decimal` | Keep |  | `coefficient`, `exponent` |
| `serde.Description` | Keep |  | `canread`, `children`, `kind`, `member`, `nullable`, `signed`, `width` |
| `serde.Discard` | Keep | `discard` |  |
| `serde.document` | Keep | `adapter`, `atom`, `biginteger`, `bool`, `boundary`, `bytes`, `cachedbindings`, `clear`, `decimal`, `decoder`, `float`, `from`, `integer`, `into` | `Decoder`, `Document`, `Entry`, `MapEntry`, `Migration`, `StoreEntry`, `StoreRegistry`, `StoreSnapshot`, `View` |
| `serde.document` | Keep | `list`, `map`, `null`, `numbertoken`, `object`, `reader`, `snapshot`, `storebinding`, `storeregistry`, `string`, `timestamp`, `tuple`, `union`, `view` |  |
| `serde.document` | Keep | `viewadapter`, `withcontext` |  |
| `serde.document.Decoder` | Keep | `read` |  |
| `serde.document.Document` | Keep | `at`, `atom`, `biginteger`, `bool`, `bytes`, `context`, `decimal`, `document`, `entry`, `field`, `float`, `get`, `integer`, `numbertoken` | `kind` |
| `serde.document.Document` | Keep | `size`, `string`, `timestamp` |  |
| `serde.document.Entry` | Keep |  | `name`, `value` |
| `serde.document.MapEntry` | Keep |  | `key`, `value` |
| `serde.document.Migration` | Keep | `apply` |  |
| `serde.document.StoreEntry` | Keep |  | `name`, `value`, `version` |
| `serde.document.StoreRegistry` | Keep | `load`, `register`, `save` |  |
| `serde.document.StoreSnapshot` | Keep |  | `entries`, `format` |
| `serde.document.View` | Keep | `context`, `document`, `snapshot` | `binding` |
| `serde.DocumentAdapter` | Keep | `contents`, `context`, `readcontents` |  |
| `serde.DocumentElement` | Keep | `apply` |  |
| `serde.DocumentEntry` | Keep | `apply` |  |
| `serde.DocumentMember` | Keep | `apply` |  |
| `serde.DocumentReader` | Keep | `context`, `kind`, `readatom`, `readbiginteger`, `readbool`, `readbytes`, `readdecimal`, `readdocument`, `readfloat`, `readinteger`, `readlist`, `readmap`, `readnull`, `readnumbertoken` |  |
| `serde.DocumentReader` | Keep | `readstring`, `readstruct`, `readtimestamp`, `readtuple`, `readunion` |  |
| `serde.ElementConsumer` | Keep | `apply` |  |
| `serde.EntryConsumer` | Keep | `apply` |  |
| `serde.Error` | Keep | `__tostring` | `byte`, `cause`, `code`, `column`, `line`, `message`, `path`, `rule`, `suppressed` |
| `serde.FieldOptions` | Keep |  | `name`, `omitempty`, `representation` |
| `serde.FieldView` | Keep | `resolve` |  |
| `serde.Float` | Keep |  | `value`, `width` |
| `serde.Integer` | Keep |  | `decimal`, `signed`, `width` |
| `serde.IntoConsumer` | Keep | `apply` |  |
| `serde.json` | Keep | `arrayof`, `asarray`, `asobject`, `codec`, `decode`, `decodebuffer`, `decodedocument`, `decodevalue`, `documentpolicy`, `encode`, `encoded`, `encodedocument`, `encodedstring`, `encodeinto` | `Codec`, `defaultpolicy`, `EMPTY_ARRAY`, `EMPTY_OBJECT`, `EncodedString`, `EncodedValue`, `FieldName`, `identity`, `JSONEncodable`, `membernamepolicy`, `NULL`, `Policy`, `PolicyFactory`, `Selection` |
| `serde.json` | Keep | `encodevalue`, `fieldname`, `isarray`, `numbertoken`, `pull`, `verified`, `verifiedstring`, `writevalue` | `Writer` |
| `serde.json.Codec` | Keep | `cachedbindings`, `clear`, `decode`, `decodebuffer`, `decodedocument`, `encode`, `encodedocument`, `encodeinto`, `writevalue` |  |
| `serde.json.FieldName` | Keep | `diagnosticlabel` | `name` |
| `serde.json.JSONEncodable` | Keep | `writejson` |  |
| `serde.json.Policy` | Keep | `name`, `parsetimestamp`, `select`, `timestamp` |  |
| `serde.json.PolicyFactory` | Keep | `policy` |  |
| `serde.json.Writer` | Keep | `abort`, `close`, `endarray`, `endobject`, `flush`, `key`, `null`, `of`, `startarray`, `startobject`, `write` |  |
| `serde.Member` | Keep |  | `index`, `name` |
| `serde.MemberConsumer` | Keep | `apply` |  |
| `serde.Members` | Keep | `apply` |  |
| `serde.native` | Keep | `codec`, `decode`, `decodedocument`, `decodevalue`, `decodevaluefrom`, `encode`, `encodedocument`, `encodevalue`, `encodevalueinto` | `Codec`, `identity` |
| `serde.native.Codec` | Keep | `cachedbindings`, `clear`, `decode`, `decodedocument`, `encode`, `encodedocument` |  |
| `serde.Options` | Keep |  | `fields`, `naming`, `unknownmembers`, `view` |
| `serde.OwnedBound` | Keep | `accept`, `acceptinto`, `discard`, `drop` | `adapter` |
| `serde.Reader` | Keep | `containersize`, `context`, `isnull`, `readatom`, `readbiginteger`, `readbool`, `readbytes`, `readdecimal`, `readdocument`, `readfloat`, `readinteger`, `readlist`, `readmap`, `readnull` |  |
| `serde.Reader` | Keep | `readnumbertoken`, `readstring`, `readstruct`, `readtimestamp`, `readtuple`, `readunion` |  |
| `serde.Timestamp` | Keep |  | `nanos`, `seconds` |
| `serde.UnknownConsumer` | Keep | `apply` |  |
| `serde.UnknownReader` | Keep | `capturevalue`, `skipvalue` |  |
| `serde.valuebuilder` | Keep | `bool`, `byte`, `byteat`, `bytes`, `close`, `count`, `decimal64`, `depth`, `finish`, `integer64`, `integerslice`, `key`, `keyscratch`, `kind` |  |
| `serde.valuebuilder` | Keep | `len`, `new`, `newbytescratch`, `newfixedbytescratch`, `newfixedwordscratch`, `newsized`, `newwordscratch`, `null`, `number`, `numberslice`, `openarray`, `openobject`, `resetbytescratch`, `scratchbyte` |  |
| `serde.valuebuilder` | Keep | `scratchlen`, `scratchword`, `setscratchbyte`, `setscratchbytes4`, `setscratchword`, `state`, `string`, `stringscratch`, `word` |  |
| `serde.WireField` | Keep | `diagnosticlabel` |  |
| `serde.Writer` | Keep | `include`, `writeatom`, `writebiginteger`, `writebool`, `writebytes`, `writedecimal`, `writedocument`, `writeentry`, `writefloat`, `writeinteger`, `writelist`, `writemap`, `writenull`, `writenumbertoken` |  |
| `serde.Writer` | Keep | `writestring`, `writestruct`, `writetimestamp`, `writetuple`, `writeunion`, `writeunknown` |  |
| `serde.xml` | Keep | `codec`, `decode`, `encode`, `escapeattribute`, `escapetext`, `isname`, `parse`, `reader`, `writer` | `Attribute`, `Chunks`, `Codec`, `CodecOptions`, `COMMENT`, `DOCTYPE`, `Element`, `END`, `FieldOptions`, `PI`, `Reader`, `ReaderOptions`, `START`, `TEXT` |
| `serde.xml` | Keep |  | `Writer` |
| `serde.xml.Attribute` | Keep |  | `localname`, `name`, `space`, `value` |
| `serde.xml.Codec` | Keep | `decode`, `decodefrom`, `encode` |  |
| `serde.xml.CodecOptions` | Keep |  | `anyroot`, `declarations`, `encoding`, `fields`, `maxdepth`, `name`, `namespace`, `namespaces`, `records`, `serde`, `strict`, `unknownmembers`, `wrappers` |
| `serde.xml.Element` | Keep | `attr`, `check`, `child`, `children`, `find`, `text` | `attributes`, `localname`, `name`, `nodes`, `space` |
| `serde.xml.FieldOptions` | Keep |  | `attribute`, `base64`, `entry`, `flattened`, `key`, `member`, `name`, `namespace`, `omitempty`, `representation`, `timestamp`, `value` |
| `serde.xml.Reader` | Keep | `attr`, `attributes`, `childtext`, `depth`, `elementtext`, `kind`, `localname`, `name`, `nameis`, `next`, `offset`, `prefix`, `skip`, `space` |  |
| `serde.xml.Reader` | Keep | `text` |  |
| `serde.xml.ReaderOptions` | Keep |  | `comments`, `encoding`, `maxdepth`, `maxtokenbytes`, `namespaces`, `pis`, `strict` |
| `serde.xml.Writer` | Keep | `attribute`, `cdata`, `closeStart`, `comment`, `element`, `finish`, `finishelement`, `flush`, `pi`, `put`, `ready`, `start`, `text` |  |
| `serde.yaml` | Keep | `decode`, `decodeall`, `decodevalue`, `encode`, `encodevalue` | `DecodeOptions` |
| `serde.yaml.DecodeOptions` | Keep |  | `maxbytes`, `maxdepth`, `maxnodes` |

## Database

| Owner | Decision | Operations | Types, fields and values |
| --- | --- | --- | --- |
| `sqlite` | Keep | `blob`, `open`, `version` | `ABORT`, `AUTH`, `Blob`, `BUSY`, `CANTOPEN`, `Column`, `Connection`, `CONSTRAINT`, `CORRUPT`, `EMPTY`, `Error`, `ERROR`, `FORMAT`, `FULL` |
| `sqlite` | Keep |  | `INTERNAL`, `INTERRUPT`, `IOERR`, `LOCKED`, `MISMATCH`, `MISUSE`, `Mode`, `NOLFS`, `NOMEM`, `NOTADB`, `NOTFOUND`, `NOTICE`, `OpenOptions`, `PERM` |
| `sqlite` | Keep |  | `PROTOCOL`, `RANGE`, `READONLY`, `Row`, `Rows`, `SCHEMA`, `Statement`, `StorageClass`, `TOOBIG`, `Value`, `WARNING` |
| `sqlite.Blob` | Keep |  | `bytes` |
| `sqlite.Connection` | Keep | `changes`, `close`, `exec`, `first`, `firstas`, `lastrowid`, `prepare`, `rows`, `rowsas`, `run`, `totalchanges`, `transaction` |  |
| `sqlite.Error` | Keep | `__tostring` | `code`, `message`, `name`, `offset`, `primary`, `sql`, `suppressed` |
| `sqlite.OpenOptions` | Keep |  | `busytimeout`, `create`, `foreignkeys`, `journal`, `readonly` |
| `sqlite.Rows` | Keep | `advance`, `close`, `current`, `currentas` |  |
| `sqlite.Statement` | Keep | `bind`, `bindall`, `bindrecord`, `clearbindings`, `close`, `column`, `columns`, `columntype`, `reset`, `row`, `step` | `sql` |

## Types and ownership

| Owner | Decision | Operations | Types, fields and values |
| --- | --- | --- | --- |
| `own` | Keep | `adopt`, `attemptall`, `borrow`, `borrowfrom`, `drop`, `manage`, `partition`, `pin`, `recoveralias`, `region`, `release` | `Affine`, `Alias`, `AliasError`, `Closeable`, `Copyable`, `Managed`, `SelfContained` |
| `own.AliasError` | Keep |  | `code`, `message` |
| `own.Closeable` | Keep | `close` |  |
| `types` | Keep | `admit`, `affine`, `alignof`, `arguments`, `array`, `borrowed`, `carray`, `constof`, `construction`, `debug`, `describe`, `elements`, `error`, `fields` | `any`, `bool`, `cdata`, `cstring`, `Debug`, `derive`, `float`, `int16`, `int32`, `int64`, `int8`, `integer`, `Key`, `Layout` |
| `types` | Keep | `formatarguments`, `functiontype`, `indexer`, `intersection`, `kind`, `layoutof`, `len`, `literal`, `map`, `nonexhaustive`, `offsetof`, `optional`, `pack`, `parameters` | `never`, `niltype`, `number`, `reflect`, `Store`, `string`, `tabletype`, `thread`, `uint16`, `uint32`, `uint64`, `uint8`, `unknown`, `userdata` |
| `types` | Keep | `pinned`, `pointer`, `range`, `readat`, `readkeys`, `results`, `samenominal`, `shape`, `sizeof`, `tuple`, `union`, `writeat`, `writekeys` | `voidptr` |
| `types.Debug` | Keep | `debug` |  |
| `types.derive` | Keep | `annotationtype`, `argument`, `array`, `claims`, `constant`, `entry`, `error`, `field`, `file`, `forward`, `helper`, `implement`, `member`, `receiver` | `Argument`, `DebugOptions`, `EventOptions`, `Field`, `Forward`, `Info`, `Member`, `Provider`, `Reference`, `Result`, `RuntimeHelper` |
| `types.derive` | Keep | `witness` |  |
| `types.derive.DebugOptions` | Keep |  | `redact`, `skip` |
| `types.derive.EventOptions` | Keep |  | `name` |
| `types.derive.Field` | Keep |  | `annotations`, `defaultvalue`, `documentation`, `hasdefault`, `name`, `readable`, `readtype`, `reference`, `writable`, `writetype` |
| `types.derive.Info` | Keep |  | `annotations`, `documentation`, `fields`, `fingerprint`, `hasconstructor`, `interfacetype`, `kind`, `name`, `owneridentity`, `ownertype`, `provideridentity`, `qualifiedname`, `reference`, `schema` |
| `types.derive.Info` | Keep |  | `visibility` |
| `types.Key` | Keep | `constructor`, `find`, `registered` | `id`, `name`, `Step` |
| `types.Layout` | Keep |  | `alignment`, `Field`, `fields`, `fingerprint`, `name`, `size` |
| `types.Layout.Field` | Keep |  | `alignment`, `ctype`, `name`, `offset`, `padding`, `size` |
| `types.reflect` | Keep | `__call`, `declarations`, `derived`, `extensionkey`, `fieldcodec`, `initializer`, `runtime`, `runtimetype` | `Annotation`, `AnnotationArgument`, `Entry`, `ExtensionKey`, `Field`, `FieldCodec`, `FieldCodecBlueprint`, `Info`, `Initializer`, `Node`, `SoAField`, `SoAInfo` |
| `types.reflect.Annotation` | Keep |  | `arguments`, `name` |
| `types.reflect.AnnotationArgument` | Keep |  | `kind`, `name`, `type`, `value` |
| `types.reflect.Entry` | Keep |  | `annotations`, `answer`, `bound`, `default`, `defaultvalue`, `hasdefault`, `mode`, `name`, `read`, `readable`, `stored`, `type`, `writable`, `write` |
| `types.reflect.ExtensionKey` | Keep |  | `id`, `name` |
| `types.reflect.Field` | Keep |  | `annotations`, `defaultvalue`, `hasdefault`, `kind`, `name`, `readable`, `stored`, `type`, `typename`, `writable` |
| `types.reflect.FieldCodec` | Keep | `decode`, `encode` | `fingerprint` |
| `types.reflect.Info` | Keep |  | `annotations`, `fields`, `fingerprint`, `kind`, `name`, `qualifiedname`, `root`, `schema`, `soa`, `types` |
| `types.reflect.Node` | Keep |  | `annotations`, `arrayof`, `associatedtypes`, `body`, `borrowedfrom`, `borrowedfrommany`, `borrowedresult`, `cleanups`, `constarguments`, `constparameters`, `construction`, `copyable`, `countterm`, `derivekey` |
| `types.reflect.Node` | Keep |  | `element`, `fields`, `index`, `kind`, `members`, `metamethods`, `modulename`, `name`, `nestedtypes`, `nominal`, `noreturn`, `noyield`, `of`, `origin` |
| `types.reflect.Node` | Keep |  | `packarguments`, `packparameters`, `parameterkinds`, `parameterpack`, `parameters`, `readkey`, `readvalue`, `resultkind`, `resumepack`, `returnpack`, `returns`, `startpack`, `staticfields`, `supertypes` |
| `types.reflect.Node` | Keep |  | `transferonly`, `typearguments`, `typebounds`, `typeparameters`, `varargtype`, `writekey`, `writevalue`, `yieldpack` |
| `types.reflect.SoAField` | Keep |  | `ctype`, `eligible`, `identity`, `name`, `ordinal`, `type` |
| `types.reflect.SoAInfo` | Keep |  | `eligible`, `fields`, `reason`, `schema` |
| `types.Store` | Keep | `clear`, `create`, `entries`, `get`, `remove`, `set` | `Step` |

## Diagnostics and tools

| Owner | Decision | Operations | Types, fields and values |
| --- | --- | --- | --- |
| `compiler` | Keep | `compile`, `imports`, `load` | `CompileError`, `Diagnostic`, `Diagnostics`, `Edit`, `Fix`, `Interfaces`, `Related`, `Span`, `Unit` |
| `compiler.CompileError` | Keep |  | `diagnostics` |
| `compiler.Diagnostic` | Keep |  | `code`, `fixes`, `help`, `lint`, `message`, `notes`, `related`, `severity`, `span` |
| `compiler.Diagnostics` | Keep | `position`, `text` | `held`, `read`, `texts` |
| `compiler.Edit` | Keep |  | `newText`, `span` |
| `compiler.Fix` | Keep |  | `edits`, `title` |
| `compiler.Related` | Keep |  | `message`, `span` |
| `compiler.Span` | Keep |  | `file`, `length`, `offset` |
| `compiler.Unit` | Keep | `run` | `diagnostics` |
| `debug` | Keep | `traceback` |  |
| `debug` | Change | `getinfo` |  |
| `debug.bench` | Keep | `case`, `checksumtext`, `compare`, `compilerchange`, `decode`, `format`, `frames`, `keep`, `report`, `suite` | `Case`, `FormatOptions`, `FrameSession`, `Invocation`, `Measurement`, `oldest`, `schema`, `SuiteCase`, `SuiteOptions`, `Variant` |
| `debug.bench.Case` | Keep |  | `checksum`, `n`, `name` |
| `debug.bench.FormatOptions` | Keep |  | `forks`, `geomean`, `notes` |
| `debug.bench.FrameSession` | Keep | `begin`, `finish`, `more`, `report` | `budgetms`, `done`, `name`, `samples`, `started`, `wanted` |
| `debug.bench.Invocation` | Keep |  | `data`, `name`, `parameters` |
| `debug.bench.Measurement` | Keep |  | `allocatedkb`, `baseline`, `batch`, `casename`, `checksum`, `concentration`, `coverage`, `fastest`, `forkcount`, `forksms`, `frames`, `intervalhighms`, `intervallowms`, `iqrms` |
| `debug.bench.Measurement` | Keep |  | `kind`, `maxms`, `maxsamples`, `meanms`, `medianms`, `minms`, `minsamples`, `n`, `name`, `opspercall`, `outliercount`, `outliermax`, `overbudget`, `p25ms` |
| `debug.bench.Measurement` | Keep |  | `p50ms`, `p75ms`, `p90ms`, `p999ms`, `p99ms`, `parameters`, `retainedkb`, `rounds`, `samplesms`, `stdevms`, `suite`, `trend`, `trenddrift`, `trendpvalue` |
| `debug.bench.Measurement` | Keep |  | `trendtau`, `variant`, `warmup`, `withheld` |
| `debug.bench.SuiteCase` | Keep |  | `data`, `name`, `operations`, `parameters` |
| `debug.bench.SuiteOptions` | Keep |  | `baseline`, `batch`, `cases`, `maxms`, `maxsamples`, `minms`, `minsamples`, `name`, `variants`, `warmup` |
| `debug.bench.Variant` | Keep | `run` | `name`, `setup`, `teardown` |
| `debug.log` | Keep | `callback`, `debug`, `enabled`, `error`, `info`, `level`, `levelname`, `modulelevel`, `named`, `setlevel`, `setmodulelevel`, `setsink`, `settimestampformat`, `timestamp` | `Formatter`, `Level`, `LevelOverride`, `Logger`, `Severity`, `Sink`, `SinkCallback` |
| `debug.log` | Keep | `timestampformat`, `warn`, `writersink` |  |
| `debug.log.Logger` | Keep | `debug`, `enabled`, `error`, `info`, `warn` | `name` |
| `debug.log.Sink` | Keep | `emit` |  |
| `debug.reload` | Keep | `generation`, `poll` | `ReloadPoll` |
| `debug.reload.ReloadPoll` | Keep |  | `basegeneration`, `diagnostics`, `generation`, `kind`, `patch`, `reason` |

## Edition 2 positions

Edition 2 counts positions from 0. The checker resolves each library function
that takes or reports a position by the caller's edition, and a function added
later that does either declares its edition 2 behavior here. Storage does not
change, so a binding is the edition 1 function with its positions moved. The
functions that move a reported position are in `nupp.internal.editiontwo`.

| Function | Edition 2 binding |
| --- | --- |
| `ipairs` | In a loop header, the loop binds its index from 0; elsewhere `editiontwo.positions`, whose iterator yields positions from 0 |
| `table.insert` | The position, when one is given, is one more |
| `table.remove` | The position, when one is given, is one more |
| `table.move` | The source range and the destination are one more |
| `table.concat` | The range is one more |
| `table.unpack` | The range is one more |
| `select` | A numeric count is one more; `"#"` is unchanged |
| `string.sub`, `string.byte` | The range is one more; a negative constant counts from the end |
| `string.find` | `init` is one more, and the start and end it reports, through `editiontwo.found`, one less; a constant pattern with a position capture is refused |
| `string.match` | `init` is one more |
| `utf8.codepoint` | The range is one more; a negative constant counts from the end |
| `utf8.decodeat`, `utf8.decodebefore` | The offset is one more, and the offset reported, through `editiontwo.decoded`, one less |
| `string.index`, `string.rindex` | `init` is one more, and the position reported, through `editiontwo.position`, one less |
| `string.codes` | `init` is one more, and each position yielded, through `editiontwo.counted`, one less |
| `utf8.offset` | `init` is one more, and the position reported, through `editiontwo.position`, one less |
| `regex` `test`, `find`, `each`, `replace`, `split` | No binding yet, so they count from 1 in both editions; `text-edition-offsets` adds their `init` and match span bindings |

## Migration of retired public names

These names are outside the target API. Use this list to find callers
of formerly public declarations, including ones that never had a VM
implementation. Move `math.Xoshiro128` callers to `math.Random` as
described in [random sequences](../../todo/language/nupp-language-contract.md#random-sequences).

### Retired host operations

The native runtime supplies `debug.getinfo` and `debug.traceback`.
It has no public hook, stack-local, closure-cell, registry or metatable
override functions. Template loading and the legacy watch adapter use
their host's hooks and closure cells privately. The Lua differential
runner and thread-method fixture still use their external interpreter.

The native runtime also has no `gcinfo`, `package.loadlib` or `table.maxn`.
Use `collectgarbage("count")` for allocated kilobytes, a checked `cdef`
binding for a native symbol and explicit iteration for a sparse table's
largest positive numeric key.

The native runtime has no LuaJIT control table. The checked prelude and
bundled modules omit `jit` or its children. For source
locations and stack traces, use `debug.getinfo` and `debug.traceback`.
Use `debug.bench` to measure a Nupp workload. Trace controls have no
Nupp equivalent.

The span trace and traversal benchmark that inspected LuaJIT itself are
removed. Compiler tools that
identify a legacy host, select library paths, key test builds or limit
template execution probe the host privately. The toolchain still installs
LuaJIT's own modules for external scripts.

### Callers to migrate

The native host also returns `nil` for `getfenv`, `setfenv`, `newproxy`,
`string.dump` and `package.searchers`. The checked prelude omits
those globals and fields. The [file adapter](../../../src/io/internal/portablefile.nupp),
[process adapter](../../../src/io/internal/process/init.nupp) and
[buffer adapter](../../../src/nupp/io/internal/bytes.nupp) still probe
for a private proxy on older hosts. Keep their cleanup paths until
ownership and `defer` cover errors, cancellation and abandonment.

| Facility | Where it still runs | Migration |
| --- | --- | --- |
| `load`, `loadstring`, `loadfile`, `dofile` | The [CLI](../../../src/nupp/tools/cli/run.nupp), [manifest reader](../../../src/nupp/tools/build/manifest.nupp), [templates](../../../src/nupp/tools/template.nupp) and [test runner](../../../src/nupp/tools/cli/testrunner.nupp) evaluate code. The [project reader](../../../src/nupp/compiler/project/header.nupp) also evaluates literals. | Parse literals directly. Use checked units for source once available. Preserve manifest restrictions, the pinned seed and private loading of verified images. |
| `_G`, `_VERSION`, mutable `package` fields | The [instance loader](../../../src/nupp/runtime/luaload.nupp) aliases `package.loaded`. [Worker startup](../../../src/nupp/runtime/provider/coreworkers.nupp) looks up modules. [Version reporting](../../../src/nupp/tools/version.nupp) and [test caching](../../../src/nupp/tools/test/cache.nupp) inspect the host. | Give each instance a private registry. Preserve cycles and initialization order. Pass host metadata and search paths explicitly. |
| Global `unpack` | The [CLI](../../../src/nupp/tools/cli/run.nupp) and [browser workers](../../../src/nupp/runtime/browser/workers.nupp) can run on hosts without `table.unpack`. | Use `table.unpack` for checked calls, including tuple slices. Keep a fallback inside adapters that still need it. |
| `require("bit")` | The project must supply this module. The [private implementation](../../../src/nupp/runtime/bitops.nupp) still serves constant evaluation and library fallbacks. | Use [integer operators and fixed-width math](../../../docs/learn/projects/portability/libraries.md) for integer inputs. Round fractional inputs to the nearest even integer on ties before wrapping. |
| `ffi` | [Native storage](../../../src/nupp/runtime/provider/nativestorage.nupp) allocates and copies buffers. [Packaged views](../../../tests/core/nupp/core/catalogsharedbytes.nupp) use the compiler's [scalar type witnesses](../../../src/nupp/compiler/vm/scalartypeof.nupp). | Use checked C bindings and typed views. Keep alignment and allocator selection. The checked interface also drops unused `typeinfo` and `offsetof`. |
| Collector controls and finalizers | [Benchmarks](../../../src/debug/bench.nupp) pause collection. [Guest tests](../../../tests/core/catalog-gc-options.nupp) cover modes and parameters. | Keep byte counts. Remove collection requests, tuning and modes. Use owned resources for cleanup. |

Scripts executed by a separate Lua host, including the
[CI coverage check](../../../.github/scripts/validate-ci-coverage.nupp),
can still load Lua files. The [provider test double](../../../tests/helpers/providerstate.nupp)
can still supply an environment to its host interpreter.

### Math operations

At `abcc55b29` the checker accepted `math.cosh`, `deg`, `frexp`, `ldexp`, `modf`,
`rad`, `sinh` and `tanh`. None had a direct core call, a function value or
a portable implementation. The compiler splits positive finite numbers
privately. Only a checker fixture called `math.frexp` and `math.modf`.
The compile-time environment copied the missing `math.modf` field.
For the [angle example](../../../docs/learn/runtime/math.md), multiply
degrees by `math.pi / 180` and radians by `180 / math.pi`. The remaining
names had no callers. Require a Nupp use case and tests of both call forms
on each supported target before adding any of these operations.

### Retired names

| Owner | Decision | Operations | Types, fields and values |
| --- | --- | --- | --- |
| Global | Retire | `dofile`, `gcinfo`, `getfenv`, `load`, `loadfile`, `loadstring`, `newproxy`, `setfenv`, `unpack` | `_G`, `_VERSION` |
| `bit` | Retire | `arshift`, `band`, `bnot`, `bor`, `bswap`, `bxor`, `lshift`, `rol`, `ror`, `rshift`, `tobit`, `tohex` |  |
| `debug` | Retire | `gethook`, `getlocal`, `getmetatable`, `getregistry`, `getupvalue`, `sethook`, `setlocal`, `setmetatable`, `setupvalue`, `upvaluejoin` |  |
| `ffi` | Retire | `abi`, `alignof`, `cast`, `cdef`, `copy`, `declare`, `errno`, `fill`, `gc`, `istype`, `load`, `metatype`, `new`, `offsetof`, `sizeof` | `arch`, `C`, `os` |
| `ffi` | Retire | `string`, `typeinfo`, `typeof` |  |
| `jit` | Retire | `attach`, `flush`, `off`, `on`, `security`, `status` | `arch`, `opt`, `os`, `version`, `version_num` |
| `jit.opt` | Retire | `start` |  |
| `jit.profile` | Retire | `dumpstack`, `start`, `stop` |  |
| `jit.util` | Retire | `funcbc`, `funcinfo`, `funck`, `funcuvname`, `ircalladdr`, `traceexitstub`, `traceinfo`, `traceir`, `tracek`, `tracemc`, `tracesnap` |  |
| `jit.vmdef` | Retire |  | `bcnames`, `ffnames`, `ircall`, `irfield`, `irfpm`, `irnames`, `traceerr` |
| `jit.zone` | Retire | `__call`, `flush`, `get` | `Zone` |
| `jit.zone.Zone` | Retire | `__call`, `flush`, `get` |  |
| `math` | Retire | `atan2`, `cosh`, `pow`, `sinh`, `tanh` |  |
| `package` | Retire | `loadlib` | `config`, `cpath`, `loaded`, `loaders`, `path`, `preload`, `searchers` |
| `string` | Retire | `dump` |  |
| `table` | Retire | `maxn` |  |
