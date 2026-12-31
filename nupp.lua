-- Generated from package.nupp by scripts/manifests.nupp. Edit that file instead.
-- What the compiler carries, which both the module build and the stamped binary
-- want in full. One list because they have never differed and a second copy is
-- how they would start to.
local RESOURCES = {
    {source = "src/nupp/util/internal/structpool.nupp", output = "nupp/compiler/nupp/util/internal/structpool.nupp"},
    {source = "src/warn.nupp", output = "nupp/compiler/warn.nupp"},
    {source = "src/region.nupp", output = "nupp/compiler/region.nupp"},
    {source = "src/types/init.nupp", output = "nupp/compiler/types/init.nupp"},
    {source = "src/types/derive.nupp", output = "nupp/compiler/types/derive.nupp"},
    {source = "src/types/reflect.nupp", output = "nupp/compiler/types/reflect.nupp"},
    {source = "src/own.nupp", output = "nupp/compiler/own.nupp"},
    {source = "src/nupp/runtime/contracts.nupp", output = "nupp/compiler/nupp/runtime/contracts.nupp"},
    {source = "src/serde/json/internal/contracts.nupp", output = "nupp/compiler/serde/json/internal/contracts.nupp"},
    {
        source = "src/nupp/codec/json/internal/writerprotocol.nupp",
        output = "nupp/compiler/nupp/codec/json/internal/writerprotocol.nupp"
    },
    {source = "src/nupp/codec/json/number.nupp", output = "nupp/compiler/nupp/codec/json/number.nupp"},
    {
        source = "src/nupp/codec/json/internal/recipe.nupp",
        output = "nupp/compiler/nupp/codec/json/internal/recipe.nupp"
    },
    {source = "src/io/internal/contracts.nupp", output = "nupp/compiler/io/internal/contracts.nupp"},
    {source = "src/nupp/compiler/targetbindings.nupp", output = "nupp/compiler/nupp/compiler/targetbindings.nupp"},
    {source = "src/nupp/runtime/bindings/files.nupp", output = "nupp/compiler/nupp/runtime/bindings/files.nupp"},
    {source = "src/nupp/runtime/bindings/http.nupp", output = "nupp/compiler/nupp/runtime/bindings/http.nupp"},
    {source = "src/nupp/runtime/bindings/gpu.nupp", output = "nupp/compiler/nupp/runtime/bindings/gpu.nupp"},
    {source = "src/nupp/runtime/bindings/host.nupp", output = "nupp/compiler/nupp/runtime/bindings/host.nupp"},
    {
        source = "src/nupp/runtime/bindings/suspension.nupp",
        output = "nupp/compiler/nupp/runtime/bindings/suspension.nupp"
    },
    {source = "src/nupp/runtime/bindings/system.nupp", output = "nupp/compiler/nupp/runtime/bindings/system.nupp"},
    {source = "src/nupp/runtime/bindings/entropy.nupp", output = "nupp/compiler/nupp/runtime/bindings/entropy.nupp"},
    {source = "src/nupp/runtime/optional.nupp", output = "nupp/compiler/nupp/runtime/optional.nupp"},
    {source = "src/nupp/runtime/bindings/clock.nupp", output = "nupp/compiler/nupp/runtime/bindings/clock.nupp"},
    {source = "src/nupp/runtime/bindings/workers.nupp", output = "nupp/compiler/nupp/runtime/bindings/workers.nupp"},
    {source = "src/nupp/runtime/target.nupp", output = "nupp/compiler/nupp/runtime/target.nupp"},
    {source = "src/io/cli.nupp", output = "nupp/compiler/io/cli.nupp"},
    {source = "src/assert.nupp", output = "nupp/compiler/assert.nupp"},
    {source = "src/nupp/runtime/standardio.nupp", output = "nupp/compiler/nupp/runtime/standardio.nupp"},
    {source = "src/nupp/cli/internal/optparser.nupp", output = "nupp/compiler/nupp/cli/internal/optparser.nupp"},
    {source = "src/nupp/cli/internal/decode.nupp", output = "nupp/compiler/nupp/cli/internal/decode.nupp"},
    {source = "src/nupp/cli/internal/terminal.nupp", output = "nupp/compiler/nupp/cli/internal/terminal.nupp"},
    {source = "src/nupp/cli/internal/terminalhost.nupp", output = "nupp/compiler/nupp/cli/internal/terminalhost.nupp"},
    {source = "src/nupp/cli/internal/tablebuilder.nupp", output = "nupp/compiler/nupp/cli/internal/tablebuilder.nupp"},
    {source = "src/nupp/cli/internal/application.nupp", output = "nupp/compiler/nupp/cli/internal/application.nupp"},
    {source = "src/nupp/runtime/workersprovider.nupp", output = "nupp/compiler/nupp/runtime/workersprovider.nupp"},
    {source = "src/nupp/runtime/workerlanes.nupp", output = "nupp/compiler/nupp/runtime/workerlanes.nupp"},
    {source = "src/nupp/runtime/workerentry.nupp", output = "nupp/compiler/nupp/runtime/workerentry.nupp"},
    {source = "src/nupp/runtime/uuidprovider.nupp", output = "nupp/compiler/nupp/runtime/uuidprovider.nupp"},
    {source = "src/nupp/runtime/browser/memory.nupp", output = "nupp/compiler/nupp/runtime/browser/memory.nupp"},
    {source = "src/nupp/runtime/timeprovider.nupp", output = "nupp/compiler/nupp/runtime/timeprovider.nupp"},
    {source = "src/nupp/runtime/structvalue.nupp", output = "nupp/compiler/nupp/runtime/structvalue.nupp"},
    {source = "src/nupp/workers/contracts.nupp", output = "nupp/compiler/nupp/workers/contracts.nupp"},
    {source = "src/nupp/workers/internal/support.nupp", output = "nupp/compiler/nupp/workers/internal/support.nupp"},
    {
        source = "src/nupp/workers/internal/channeltypes.nupp",
        output = "nupp/compiler/nupp/workers/internal/channeltypes.nupp"
    },
    {
        source = "src/nupp/workers/internal/valuecodec.nupp",
        output = "nupp/compiler/nupp/workers/internal/valuecodec.nupp"
    },
    {source = "src/nupp/suspension/contracts.nupp", output = "nupp/compiler/nupp/suspension/contracts.nupp"},
    {source = "src/nupp/suspension/selected.nupp", output = "nupp/compiler/nupp/suspension/selected.nupp"},
    {source = "src/io/internal/argumenterror.nupp", output = "nupp/compiler/io/internal/argumenterror.nupp"},
    {source = "src/io/internal/fileformat.nupp", output = "nupp/compiler/io/internal/fileformat.nupp"},
    {source = "src/io/internal/fileviews.nupp", output = "nupp/compiler/io/internal/fileviews.nupp"},
    {source = "src/io/internal/portablefile.nupp", output = "nupp/compiler/io/internal/portablefile.nupp"},
    {source = "src/io/internal/process/contracts.nupp", output = "nupp/compiler/io/internal/process/contracts.nupp"},
    {source = "src/nupp/io/net/contracts.nupp", output = "nupp/compiler/nupp/io/net/contracts.nupp"},
    {source = "src/nupp/io/http/contracts.nupp", output = "nupp/compiler/nupp/io/http/contracts.nupp"},
    {source = "src/io/internal/files/contracts.nupp", output = "nupp/compiler/io/internal/files/contracts.nupp"},
    {source = "src/io/internal/files/messages.nupp", output = "nupp/compiler/io/internal/files/messages.nupp"},
    {source = "src/io/internal/files/path.nupp", output = "nupp/compiler/io/internal/files/path.nupp"},
    {source = "src/nupp/gpu/contracts.nupp", output = "nupp/compiler/nupp/gpu/contracts.nupp"},
    {source = "src/nupp/suspension/cancellation.nupp", output = "nupp/compiler/nupp/suspension/cancellation.nupp"},
    {source = "src/bytes/_representation.nupp", output = "nupp/compiler/bytes/_representation.nupp"},
    {source = "src/nupp/runtime/provider/workers.nupp", output = "nupp/compiler/nupp/runtime/provider/workers.nupp"},
    {source = "src/nupp/runtime/provider/channels.nupp", output = "nupp/compiler/nupp/runtime/provider/channels.nupp"},
    {source = "src/nupp/runtime/browser/channels.nupp", output = "nupp/compiler/nupp/runtime/browser/channels.nupp"},
    {
        source = "src/nupp/runtime/provider/suspension.nupp",
        output = "nupp/compiler/nupp/runtime/provider/suspension.nupp"
    },
    {source = "src/nupp/runtime/provider/osuuid.nupp", output = "nupp/compiler/nupp/runtime/provider/osuuid.nupp"},
    {
        source = "src/nupp/runtime/provider/nativeuri.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativeuri.nupp"
    },
    {
        source = "src/nupp/runtime/provider/nativetls.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativetls.nupp"
    },
    {
        source = "src/nupp/runtime/provider/nativetime.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativetime.nupp"
    },
    {
        source = "src/nupp/runtime/provider/nativestorage.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativestorage.nupp"
    },
    {
        source = "src/nupp/runtime/provider/nativeprocess.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativeprocess.nupp"
    },
    {
        source = "src/nupp/runtime/provider/nativepath.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativepath.nupp"
    },
    {
        source = "src/nupp/runtime/provider/nativenet.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativenet.nupp"
    },
    {
        source = "src/nupp/runtime/provider/nativehttp.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativehttp.nupp"
    },
    {
        source = "src/nupp/runtime/provider/nativefiles.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativefiles.nupp"
    },
    {
        source = "src/nupp/runtime/provider/nativegpurelease.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativegpurelease.nupp"
    },
    {
        source = "src/nupp/runtime/provider/nativegpu.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativegpu.nupp"
    },
    {source = "src/nupp/runtime/bitops.nupp", output = "nupp/compiler/nupp/runtime/bitops.nupp"},
    {source = "src/nupp/gpu/api.nupp", output = "nupp/compiler/nupp/gpu/api.nupp"},
    {source = "src/nupp/gpu/types.nupp", output = "nupp/compiler/nupp/gpu/types.nupp"},
    {source = "src/nupp/gpu/operations.nupp", output = "nupp/compiler/nupp/gpu/operations.nupp"},
    {source = "vm/prelude/globals.nupp", output = "nupp/compiler/prelude/globals.nupp"},
    {source = "vm/prelude/libraries.nupp", output = "nupp/compiler/prelude/libraries.nupp"},
    {source = "vm/prelude/namespaces.nupp", output = "nupp/compiler/prelude/namespaces.nupp"},
    {source = "src/nupp/runtime/vm/atomic.nupp", output = "nupp/compiler/nupp/runtime/vm/atomic.nupp"},
    -- The tools' own files, carried beside the compiler's so that
    -- `nupp.compiler.bundled` is the one place anything carried is read from.
    {source = "src/nupp/tools/doc/theme.css", output = "nupp/compiler/doc/theme.css"},
    {source = "src/nupp/derive.nupp", output = "nupp/compiler/nupp/derive.nupp"},
    {source = "src/debug/bench.nupp", output = "nupp/compiler/debug/bench.nupp"},
    {source = "src/nupp/bench/internal/statistics.nupp", output = "nupp/compiler/nupp/bench/internal/statistics.nupp"},
    {source = "src/nupp/bench/internal/record.nupp", output = "nupp/compiler/nupp/bench/internal/record.nupp"},
    {source = "src/nupp/mem/indexed.nupp", output = "nupp/compiler/nupp/mem/indexed.nupp"},
    {source = "src/nupp/mem/span.nupp", output = "nupp/compiler/nupp/mem/span.nupp"},
    {source = "src/io/gpu/init.nupp", output = "nupp/compiler/io/gpu/init.nupp"},
    {source = "src/math/geometry/init.nupp", output = "nupp/compiler/math/geometry/init.nupp"},
    {source = "src/math/geometry/f32.nupp", output = "nupp/compiler/math/geometry/f32.nupp"},
    {source = "src/math/geometry/f64.nupp", output = "nupp/compiler/math/geometry/f64.nupp"},
    {source = "src/math/geometry/camera.nupp", output = "nupp/compiler/math/geometry/camera.nupp"},
    {source = "src/math/geometry/internal/norm.nupp", output = "nupp/compiler/math/geometry/internal/norm.nupp"},
    {
        source = "src/math/geometry/internal/vector32.nupp",
        output = "nupp/compiler/math/geometry/internal/vector32.nupp"
    },
    {
        source = "src/math/geometry/internal/vector64.nupp",
        output = "nupp/compiler/math/geometry/internal/vector64.nupp"
    },
    {
        source = "src/math/geometry/internal/matrix32.nupp",
        output = "nupp/compiler/math/geometry/internal/matrix32.nupp"
    },
    {
        source = "src/math/geometry/internal/matrix64.nupp",
        output = "nupp/compiler/math/geometry/internal/matrix64.nupp"
    },
    {
        source = "src/math/geometry/internal/quaternion32.nupp",
        output = "nupp/compiler/math/geometry/internal/quaternion32.nupp"
    },
    {
        source = "src/math/geometry/internal/quaternion64.nupp",
        output = "nupp/compiler/math/geometry/internal/quaternion64.nupp"
    },
    {
        source = "src/math/geometry/internal/transform32.nupp",
        output = "nupp/compiler/math/geometry/internal/transform32.nupp"
    },
    {
        source = "src/math/geometry/internal/transform64.nupp",
        output = "nupp/compiler/math/geometry/internal/transform64.nupp"
    },
    {
        source = "src/math/geometry/internal/bounds32.nupp",
        output = "nupp/compiler/math/geometry/internal/bounds32.nupp"
    },
    {
        source = "src/math/geometry/internal/bounds64.nupp",
        output = "nupp/compiler/math/geometry/internal/bounds64.nupp"
    },
    {source = "src/math/internal/random.nupp", output = "nupp/compiler/math/internal/random.nupp"},
    {source = "src/bytes/init.nupp", output = "nupp/compiler/bytes/init.nupp"},
    {source = "src/bytes/allocator.nupp", output = "nupp/compiler/bytes/allocator.nupp"},
    {source = "src/nupp/runtime/entropy.nupp", output = "nupp/compiler/nupp/runtime/entropy.nupp"},
    {source = "src/nupp/runtime/reflectionshape.nupp", output = "nupp/compiler/nupp/runtime/reflectionshape.nupp"},
    {source = "src/nupp/runtime/hotreload.nupp", output = "nupp/compiler/nupp/runtime/hotreload.nupp"},
    {source = "src/simd.nupp", output = "nupp/compiler/simd.nupp"},
    {source = "src/serde/valuebuilder.nupp", output = "nupp/compiler/serde/valuebuilder.nupp"},
    {
        source = "src/nupp/serde/internal/valuebuilder.nupp",
        output = "nupp/compiler/nupp/serde/internal/valuebuilder.nupp"
    },
    {source = "src/bytes/internal/bytestypes.nupp", output = "nupp/compiler/bytes/internal/bytestypes.nupp"},
    {
        source = "src/bytes/internal/allocatorcontract.nupp",
        output = "nupp/compiler/bytes/internal/allocatorcontract.nupp"
    },
    {source = "src/bytes/internal/allocatorpages.nupp", output = "nupp/compiler/bytes/internal/allocatorpages.nupp"},
    {source = "src/bytes/internal/sharedbytes.nupp", output = "nupp/compiler/bytes/internal/sharedbytes.nupp"},
    {
        source = "src/nupp/runtime/provider/coresharedbytes.nupp",
        output = "nupp/compiler/nupp/runtime/provider/coresharedbytes.nupp"
    },
    {
        source = "src/nupp/serde/internal/json/values.nupp",
        output = "nupp/compiler/nupp/serde/internal/json/values.nupp"
    },
    {
        source = "src/nupp/codec/json/internal/decode.nupp",
        output = "nupp/compiler/nupp/codec/json/internal/decode.nupp",
    },
    {
        source = "src/nupp/codec/json/internal/decoder/fused.nupp",
        output = "nupp/compiler/nupp/codec/json/internal/decoder/fused.nupp",
    },
    {
        source = "src/nupp/codec/json/internal/builder.nupp",
        output = "nupp/compiler/nupp/codec/json/internal/builder.nupp",
    },
    {
        source = "src/nupp/codec/json/internal/decoder/eager.nupp",
        output = "nupp/compiler/nupp/codec/json/internal/decoder/eager.nupp",
    },
    {
        source = "src/nupp/codec/json/internal/decoder/serde.nupp",
        output = "nupp/compiler/nupp/codec/json/internal/decoder/serde.nupp",
    },
    {source = "src/nupp/codec/json/provider.nupp", output = "nupp/compiler/nupp/codec/json/provider.nupp",},
    {source = "src/nupp/codec/json/aot.nupp", output = "nupp/compiler/nupp/codec/json/aot.nupp",},
    {source = "src/serde/init.nupp", output = "nupp/compiler/serde/init.nupp"},
    {source = "src/nupp/serde/internal/accessors.nupp", output = "nupp/compiler/nupp/serde/internal/accessors.nupp"},
    {source = "src/nupp/serde/internal/carrier.nupp", output = "nupp/compiler/nupp/serde/internal/carrier.nupp"},
    {source = "src/nupp/serde/internal/context.nupp", output = "nupp/compiler/nupp/serde/internal/context.nupp"},
    {source = "src/serde/debug.nupp", output = "nupp/compiler/serde/debug.nupp"},
    {
        source = "src/nupp/serde/internal/declaration.nupp",
        output = "nupp/compiler/nupp/serde/internal/declaration.nupp"
    },
    {
        source = "src/nupp/serde/internal/json/defaults.nupp",
        output = "nupp/compiler/nupp/serde/internal/json/defaults.nupp"
    },
    {source = "src/nupp/serde/internal/document.nupp", output = "nupp/compiler/nupp/serde/internal/document.nupp"},
    {source = "src/nupp/serde/internal/readplan.nupp", output = "nupp/compiler/nupp/serde/internal/readplan.nupp"},
    {source = "src/nupp/serde/internal/aggregate.nupp", output = "nupp/compiler/nupp/serde/internal/aggregate.nupp"},
    {
        source = "src/nupp/serde/internal/documentcodec.nupp",
        output = "nupp/compiler/nupp/serde/internal/documentcodec.nupp"
    },
    {
        source = "src/nupp/serde/internal/documentreader.nupp",
        output = "nupp/compiler/nupp/serde/internal/documentreader.nupp"
    },
    {
        source = "src/nupp/serde/internal/documentwriter.nupp",
        output = "nupp/compiler/nupp/serde/internal/documentwriter.nupp"
    },
    {source = "src/nupp/serde/internal/errors.nupp", output = "nupp/compiler/nupp/serde/internal/errors.nupp"},
    {source = "src/serde/adapters.nupp", output = "nupp/compiler/serde/adapters.nupp"},
    {source = "src/serde/codec.nupp", output = "nupp/compiler/serde/codec.nupp"},
    {source = "src/nupp/serde/internal/identity.lua", output = "nupp/compiler/nupp/serde/internal/identity.lua"},
    {source = "src/nupp/serde/internal/binarycodec.lua", output = "nupp/compiler/nupp/serde/internal/binarycodec.lua"},
    {source = "src/nupp/io/internal/nativebuffer.lua", output = "nupp/compiler/nupp/io/internal/nativebuffer.lua"},
    {source = "src/serde/document.nupp", output = "nupp/compiler/serde/document.nupp"},
    {source = "src/serde/json/init.nupp", output = "nupp/compiler/serde/json/init.nupp"},
    {source = "src/serde/xml/init.nupp", output = "nupp/compiler/serde/xml/init.nupp"},
    {source = "src/serde/xml/internal/cursor.nupp", output = "nupp/compiler/serde/xml/internal/cursor.nupp"},
    {source = "src/serde/xml/internal/text.nupp", output = "nupp/compiler/serde/xml/internal/text.nupp"},
    {source = "src/serde/xml/internal/scalars.nupp", output = "nupp/compiler/serde/xml/internal/scalars.nupp"},
    {source = "src/serde/xml/internal/plan.nupp", output = "nupp/compiler/serde/xml/internal/plan.nupp"},
    {source = "src/serde/xml/internal/encoding.nupp", output = "nupp/compiler/serde/xml/internal/encoding.nupp"},
    {source = "src/serde/xml/internal/chars.nupp", output = "nupp/compiler/serde/xml/internal/chars.nupp"},
    {source = "src/serde/xml/internal/doctype.nupp", output = "nupp/compiler/serde/xml/internal/doctype.nupp"},
    {source = "src/serde/xml/internal/tree.nupp", output = "nupp/compiler/serde/xml/internal/tree.nupp"},
    {source = "src/serde/xml/internal/writer.nupp", output = "nupp/compiler/serde/xml/internal/writer.nupp"},
    {source = "src/serde/yaml/init.nupp", output = "nupp/compiler/serde/yaml/init.nupp"},
    {source = "src/serde/yaml/internal/binding.nupp", output = "nupp/compiler/serde/yaml/internal/binding.nupp"},
    {source = "src/serde/yaml/internal/reader.nupp", output = "nupp/compiler/serde/yaml/internal/reader.nupp"},
    {source = "src/serde/yaml/internal/resolve.nupp", output = "nupp/compiler/serde/yaml/internal/resolve.nupp"},
    {source = "src/serde/yaml/internal/style.nupp", output = "nupp/compiler/serde/yaml/internal/style.nupp"},
    {source = "src/serde/yaml/internal/writer.nupp", output = "nupp/compiler/serde/yaml/internal/writer.nupp"},
    {
        source = "src/nupp/serde/internal/json/compiled.nupp",
        output = "nupp/compiler/nupp/serde/internal/json/compiled.nupp"
    },
    {
        source = "src/nupp/serde/internal/json/encoder.nupp",
        output = "nupp/compiler/nupp/serde/internal/json/encoder.nupp"
    },
    {
        source = "src/nupp/serde/internal/json/diagnostic.nupp",
        output = "nupp/compiler/nupp/serde/internal/json/diagnostic.nupp"
    },
    {
        source = "src/nupp/serde/internal/json/document.nupp",
        output = "nupp/compiler/nupp/serde/internal/json/document.nupp"
    },
    {
        source = "src/nupp/serde/internal/json/extensions.nupp",
        output = "nupp/compiler/nupp/serde/internal/json/extensions.nupp"
    },
    {source = "src/nupp/serde/internal/json/lower.nupp", output = "nupp/compiler/nupp/serde/internal/json/lower.nupp"},
    {source = "src/nupp/serde/internal/json/plan.nupp", output = "nupp/compiler/nupp/serde/internal/json/plan.nupp"},
    {
        source = "src/nupp/serde/internal/json/reader.nupp",
        output = "nupp/compiler/nupp/serde/internal/json/reader.nupp"
    },
    {
        source = "src/nupp/serde/internal/json/syntax.nupp",
        output = "nupp/compiler/nupp/serde/internal/json/syntax.nupp"
    },
    {
        source = "src/nupp/serde/internal/json/writer.nupp",
        output = "nupp/compiler/nupp/serde/internal/json/writer.nupp"
    },
    {source = "src/nupp/serde/internal/list.nupp", output = "nupp/compiler/nupp/serde/internal/list.nupp"},
    {source = "src/nupp/serde/internal/memo.nupp", output = "nupp/compiler/nupp/serde/internal/memo.nupp"},
    {source = "src/nupp/serde/internal/indexed.nupp", output = "nupp/compiler/nupp/serde/internal/indexed.nupp"},
    {source = "src/serde/native.nupp", output = "nupp/compiler/serde/native.nupp"},
    {
        source = "src/nupp/serde/internal/native/reader.nupp",
        output = "nupp/compiler/nupp/serde/internal/native/reader.nupp"
    },
    {
        source = "src/nupp/serde/internal/native/writer.nupp",
        output = "nupp/compiler/nupp/serde/internal/native/writer.nupp"
    },
    {
        source = "src/nupp/serde/internal/native/wire.nupp",
        output = "nupp/compiler/nupp/serde/internal/native/wire.nupp"
    },
    {source = "src/nupp/serde/internal/numbers.nupp", output = "nupp/compiler/nupp/serde/internal/numbers.nupp"},
    {
        source = "src/nupp/serde/internal/persistence.nupp",
        output = "nupp/compiler/nupp/serde/internal/persistence.nupp"
    },
    {
        source = "src/nupp/serde/internal/publication.nupp",
        output = "nupp/compiler/nupp/serde/internal/publication.nupp"
    },
    {source = "src/nupp/serde/internal/scalar.nupp", output = "nupp/compiler/nupp/serde/internal/scalar.nupp"},
    {source = "src/nupp/serde/internal/structure.nupp", output = "nupp/compiler/nupp/serde/internal/structure.nupp"},
    {source = "src/nupp/serde/internal/timestamps.nupp", output = "nupp/compiler/nupp/serde/internal/timestamps.nupp"},
    {source = "src/nupp/serde/internal/value.nupp", output = "nupp/compiler/nupp/serde/internal/value.nupp"},
    {source = "src/nupp/serde/internal/view.nupp", output = "nupp/compiler/nupp/serde/internal/view.nupp"},
    {source = "src/nupp/digest/internal/streaming.nupp", output = "nupp/compiler/nupp/digest/internal/streaming.nupp"},
    {
        source = "src/nupp/runtime/provider/tablestruct.nupp",
        output = "nupp/compiler/nupp/runtime/provider/tablestruct.nupp",
    },
    {source = "src/nupp/array/internal/layout.nupp", output = "nupp/compiler/nupp/array/internal/layout.nupp"},
    {source = "src/nupp/array/internal/storage.lua", output = "nupp/compiler/nupp/array/internal/storage.lua"},
    {
        source = "src/nupp/runtime/provider/arraystorage.lua",
        output = "nupp/compiler/nupp/runtime/provider/arraystorage.lua"
    },
    {source = "src/nupp/array/internal/api.nupp", output = "nupp/compiler/nupp/array/internal/api.nupp"},
    {source = "src/nupp/init.nupp", output = "nupp/compiler/nupp/init.nupp"},
    {source = "src/nupp/array.nupp", output = "nupp/compiler/nupp/array.nupp"},
    {source = "src/nupp/util/internal/pool.nupp", output = "nupp/compiler/nupp/util/internal/pool.nupp"},
    {source = "src/events.nupp", output = "nupp/compiler/events.nupp"},
    {source = "src/utf8.nupp", output = "nupp/compiler/utf8.nupp"},
    {source = "src/compiler/init.nupp", output = "nupp/compiler/compiler/init.nupp"},
    {source = "src/compiler/internal/units.nupp", output = "nupp/compiler/compiler/internal/units.nupp"},
    {source = "src/nupp/compiler/diagnostic.nupp", output = "nupp/compiler/nupp/compiler/diagnostic.nupp"},
    {source = "src/nupp/compiler/diagnosticpolicy.nupp", output = "nupp/compiler/nupp/compiler/diagnosticpolicy.nupp"},
    {source = "src/nupp/compiler/diagnosticreport.nupp", output = "nupp/compiler/nupp/compiler/diagnosticreport.nupp"},
    {source = "src/nupp/compiler/diagnostics.nupp", output = "nupp/compiler/nupp/compiler/diagnostics.nupp"},
    {source = "src/nupp/compiler/diagnosticsource.nupp", output = "nupp/compiler/nupp/compiler/diagnosticsource.nupp"},
    {source = "src/regex/init.nupp", output = "nupp/compiler/regex/init.nupp"},
    {source = "src/regex/internal/backtrack.nupp", output = "nupp/compiler/regex/internal/backtrack.nupp"},
    {source = "src/regex/internal/classes.nupp", output = "nupp/compiler/regex/internal/classes.nupp"},
    {source = "src/regex/internal/compiler.nupp", output = "nupp/compiler/regex/internal/compiler.nupp"},
    {source = "src/regex/internal/dfa.nupp", output = "nupp/compiler/regex/internal/dfa.nupp"},
    {source = "src/regex/internal/literals.nupp", output = "nupp/compiler/regex/internal/literals.nupp"},
    {source = "src/regex/internal/looks.nupp", output = "nupp/compiler/regex/internal/looks.nupp"},
    {source = "src/regex/internal/parser.nupp", output = "nupp/compiler/regex/internal/parser.nupp"},
    {source = "src/regex/internal/pikevm.nupp", output = "nupp/compiler/regex/internal/pikevm.nupp"},
    {source = "src/regex/internal/prefilter.nupp", output = "nupp/compiler/regex/internal/prefilter.nupp"},
    {source = "src/regex/internal/program.nupp", output = "nupp/compiler/regex/internal/program.nupp"},
    {source = "src/regex/internal/scanner.nupp", output = "nupp/compiler/regex/internal/scanner.nupp"},
    {source = "src/regex/internal/sets.nupp", output = "nupp/compiler/regex/internal/sets.nupp"},
    {source = "src/regex/internal/syntax.nupp", output = "nupp/compiler/regex/internal/syntax.nupp"},
    {source = "src/regex/internal/text.nupp", output = "nupp/compiler/regex/internal/text.nupp"},
    {source = "src/regex/internal/unicode.nupp", output = "nupp/compiler/regex/internal/unicode.nupp"},
    {source = "src/regex/internal/unicodedata.nupp", output = "nupp/compiler/regex/internal/unicodedata.nupp"},
    {source = "src/regex/internal/work.nupp", output = "nupp/compiler/regex/internal/work.nupp"},
    {source = "src/nupp/runtime/native.nupp", output = "nupp/compiler/nupp/runtime/native.nupp"},
    {source = "src/nupp/digest/checksum.nupp", output = "nupp/compiler/nupp/digest/checksum.nupp"},
    {source = "src/nupp/digest/digest.nupp", output = "nupp/compiler/nupp/digest/digest.nupp"},
    {source = "src/nupp/digest/mac.nupp", output = "nupp/compiler/nupp/digest/mac.nupp"},
    {source = "src/nupp/util/internal/encoding.nupp", output = "nupp/compiler/nupp/util/internal/encoding.nupp"},
    {source = "src/nupp/gpu/layout.nupp", output = "nupp/compiler/nupp/gpu/layout.nupp"},
    {source = "src/nupp/gpu/limits.nupp", output = "nupp/compiler/nupp/gpu/limits.nupp"},
    {
        source = "src/nupp/digest/internal/macprovider.nupp",
        output = "nupp/compiler/nupp/digest/internal/macprovider.nupp"
    },
    {source = "src/nupp/runtime/provider/digest.nupp", output = "nupp/compiler/nupp/runtime/provider/digest.nupp"},
    {source = "src/nupp/runtime/provider/checksum.nupp", output = "nupp/compiler/nupp/runtime/provider/checksum.nupp"},
    {source = "src/nupp/runtime/provider/mac.nupp", output = "nupp/compiler/nupp/runtime/provider/mac.nupp"},
    {
        source = "src/nupp/runtime/provider/osentropy.nupp",
        output = "nupp/compiler/nupp/runtime/provider/osentropy.nupp"
    },
    {source = "src/nupp/runtime/uuidspelling.nupp", output = "nupp/compiler/nupp/runtime/uuidspelling.nupp"},
    {
        source = "src/nupp/runtime/provider/entropybytes.nupp",
        output = "nupp/compiler/nupp/runtime/provider/entropybytes.nupp"
    },
    {
        source = "src/nupp/runtime/provider/darwinentropy.nupp",
        output = "nupp/compiler/nupp/runtime/provider/darwinentropy.nupp"
    },
    {
        source = "src/nupp/runtime/provider/linuxentropy.nupp",
        output = "nupp/compiler/nupp/runtime/provider/linuxentropy.nupp"
    },
    {
        source = "src/nupp/runtime/provider/windowsentropy.nupp",
        output = "nupp/compiler/nupp/runtime/provider/windowsentropy.nupp"
    },
    {
        source = "src/nupp/runtime/provider/nativesystem.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativesystem.nupp"
    },
    {
        source = "src/nupp/digest/internal/digestprovider.nupp",
        output = "nupp/compiler/nupp/digest/internal/digestprovider.nupp"
    },
    {source = "src/nupp/digest/internal/contracts.nupp", output = "nupp/compiler/nupp/digest/internal/contracts.nupp"},
    {source = "src/nupp/digest/internal/catalog.nupp", output = "nupp/compiler/nupp/digest/internal/catalog.nupp"},
    {source = "src/nupp/digest/internal/context.nupp", output = "nupp/compiler/nupp/digest/internal/context.nupp"},
    {source = "src/nupp/digest/internal/builtin.nupp", output = "nupp/compiler/nupp/digest/internal/builtin.nupp"},
    {source = "src/nupp/digest/internal/words.nupp", output = "nupp/compiler/nupp/digest/internal/words.nupp"},
    {source = "src/nupp/digest/internal/constants.nupp", output = "nupp/compiler/nupp/digest/internal/constants.nupp"},
    {
        source = "src/nupp/digest/internal/checksumprovider.nupp",
        output = "nupp/compiler/nupp/digest/internal/checksumprovider.nupp"
    },
    {source = "src/nupp/checksum/internal/builtin.nupp", output = "nupp/compiler/nupp/checksum/internal/builtin.nupp"},
    {source = "src/nupp/runtime/core/crccodec.nupp", output = "nupp/compiler/nupp/runtime/core/crccodec.nupp"},
    {
        source = "src/nupp/runtime/core/integerrecipe.nupp",
        output = "nupp/compiler/nupp/runtime/core/integerrecipe.nupp"
    },
    {source = "src/nupp/runtime/core/yamlcodec.nupp", output = "nupp/compiler/nupp/runtime/core/yamlcodec.nupp"},
    {
        source = "src/nupp/runtime/provider/nativecrc.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativecrc.nupp"
    },
    {source = "src/nupp/runtime/browser/crc.nupp", output = "nupp/compiler/nupp/runtime/browser/crc.nupp"},
    {source = "src/nupp/compression.nupp", output = "nupp/compiler/nupp/compression.nupp"},
    {source = "src/nupp/snapshot.nupp", output = "nupp/compiler/nupp/snapshot.nupp"},
    {source = "src/nupp/compression/contracts.nupp", output = "nupp/compiler/nupp/compression/contracts.nupp"},
    {
        source = "src/nupp/runtime/provider/nativecompression.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativecompression.nupp"
    },
    {
        source = "src/nupp/runtime/core/compressioncodec.nupp",
        output = "nupp/compiler/nupp/runtime/core/compressioncodec.nupp"
    },
    {source = "src/sqlite/init.nupp", output = "nupp/compiler/sqlite/init.nupp"},
    {source = "src/sqlite/internal/contracts.nupp", output = "nupp/compiler/sqlite/internal/contracts.nupp"},
    {
        source = "src/nupp/runtime/provider/nativesqlite.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativesqlite.nupp"
    },
    {source = "src/nupp/runtime/core/sqlitecodec.nupp", output = "nupp/compiler/nupp/runtime/core/sqlitecodec.nupp"},
    {source = "src/nupp/util/internal/hash.nupp", output = "nupp/compiler/nupp/util/internal/hash.nupp"},
    {source = "src/nupp/util/internal/uuid.nupp", output = "nupp/compiler/nupp/util/internal/uuid.nupp"},
    {source = "src/nupp/runtime/system.nupp", output = "nupp/compiler/nupp/runtime/system.nupp"},
    {source = "src/nupp/runtime/systeminfo.nupp", output = "nupp/compiler/nupp/runtime/systeminfo.nupp"},
    {source = "src/os/host.nupp", output = "nupp/compiler/os/host.nupp"},
    {
        source = "src/nupp/runtime/provider/nativehost.nupp",
        output = "nupp/compiler/nupp/runtime/provider/nativehost.nupp"
    },
    {source = "src/nupp/runtime/browser/system.nupp", output = "nupp/compiler/nupp/runtime/browser/system.nupp"},
    {source = "src/nupp/util/internal/bitset.nupp", output = "nupp/compiler/nupp/util/internal/bitset.nupp"},
    {source = "src/nupp/util/internal/store.nupp", output = "nupp/compiler/nupp/util/internal/store.nupp"},
    {source = "src/io/internal/boundedcache.nupp", output = "nupp/compiler/io/internal/boundedcache.nupp"},
    {source = "src/io/internal/path.nupp", output = "nupp/compiler/io/internal/path.nupp"},
    {source = "src/io/internal/pathtypes.nupp", output = "nupp/compiler/io/internal/pathtypes.nupp"},
    {source = "src/nupp/io/path/provider.nupp", output = "nupp/compiler/nupp/io/path/provider.nupp"},
    {source = "src/nupp/io/path/pathtext.nupp", output = "nupp/compiler/nupp/io/path/pathtext.nupp"},
    {source = "src/io/internal/uritypes.nupp", output = "nupp/compiler/io/internal/uritypes.nupp"},
    {source = "src/io/internal/uri.nupp", output = "nupp/compiler/io/internal/uri.nupp"},
    {source = "src/io/internal/files/init.nupp", output = "nupp/compiler/io/internal/files/init.nupp"},
    {source = "src/nupp/io.nupp", output = "nupp/compiler/nupp/io.nupp"},
    {source = "src/debug/log.nupp", output = "nupp/compiler/debug/log.nupp"},
    {source = "src/nupp/suspension/init.nupp", output = "nupp/compiler/nupp/suspension/init.nupp"},
    {source = "src/nupp/suspension/host.nupp", output = "nupp/compiler/nupp/suspension/host.nupp"},
    {source = "src/nupp/time.nupp", output = "nupp/compiler/nupp/time.nupp"},
    {source = "src/nupp/runtime/clocks.nupp", output = "nupp/compiler/nupp/runtime/clocks.nupp"},
    {source = "src/nupp/runtime/standardos.nupp", output = "nupp/compiler/nupp/runtime/standardos.nupp"},
    {source = "src/nupp/internal/metatable.nupp", output = "nupp/compiler/nupp/internal/metatable.nupp"},
    {source = "src/nupp/internal/editiontwo.nupp", output = "nupp/compiler/nupp/internal/editiontwo.nupp"},
    {source = "src/nupp/runtime/standardtable.nupp", output = "nupp/compiler/nupp/runtime/standardtable.nupp"},
    {source = "src/nupp/runtime/keyset.nupp", output = "nupp/compiler/nupp/runtime/keyset.nupp"},
    {source = "src/nupp/runtime/array.nupp", output = "nupp/compiler/nupp/runtime/array.nupp"},
    {source = "src/nupp/runtime/arrayspan.nupp", output = "nupp/compiler/nupp/runtime/arrayspan.nupp"},
    {source = "src/nupp/runtime/columns.nupp", output = "nupp/compiler/nupp/runtime/columns.nupp"},
    {source = "src/nupp/runtime/hashentries.nupp", output = "nupp/compiler/nupp/runtime/hashentries.nupp"},
    {source = "src/nupp/runtime/map.nupp", output = "nupp/compiler/nupp/runtime/map.nupp"},
    {source = "src/nupp/runtime/set.nupp", output = "nupp/compiler/nupp/runtime/set.nupp"},
    {source = "src/nupp/runtime/sorted.nupp", output = "nupp/compiler/nupp/runtime/sorted.nupp"},
    {source = "src/nupp/runtime/standardmath.nupp", output = "nupp/compiler/nupp/runtime/standardmath.nupp"},
    {source = "src/nupp/io/net/init.nupp", output = "nupp/compiler/nupp/io/net/init.nupp"},
    {source = "src/io/net/internal/tls.nupp", output = "nupp/compiler/io/net/internal/tls.nupp"},
    {source = "src/io/internal/process/init.nupp", output = "nupp/compiler/io/internal/process/init.nupp"},
    {source = "src/nupp/workers/init.nupp", output = "nupp/compiler/nupp/workers/init.nupp"},
    {source = "src/nupp/tasks.nupp", output = "nupp/compiler/nupp/tasks.nupp"},
    {source = "src/nupp/io/http/init.nupp", output = "nupp/compiler/nupp/io/http/init.nupp"},
    {source = "src/nupp/workers/native.nupp", output = "nupp/compiler/nupp/workers/native.nupp"},

    {source = "src/bytes/span.nupp", output = "nupp/compiler/bytes/span.nupp"},
    {source = "src/coroutine/host.nupp", output = "nupp/compiler/coroutine/host.nupp"},
    {source = "src/io/http/init.nupp", output = "nupp/compiler/io/http/init.nupp"},
    {source = "src/io/net/init.nupp", output = "nupp/compiler/io/net/init.nupp"},
    {source = "src/io/net/internal/contracts.nupp", output = "nupp/compiler/io/net/internal/contracts.nupp"},
    {source = "src/nupp/runtime/rawcoroutine.nupp", output = "nupp/compiler/nupp/runtime/rawcoroutine.nupp"},
    {source = "src/nupp/runtime/standardcoroutine.nupp", output = "nupp/compiler/nupp/runtime/standardcoroutine.nupp"},
    {source = "src/nupp/io/net/internal.nupp", output = "nupp/compiler/nupp/io/net/internal.nupp"},
    {source = "src/nupp/io/net/types.nupp", output = "nupp/compiler/nupp/io/net/types.nupp"},
    {source = "src/io/internal/process/types.nupp", output = "nupp/compiler/io/internal/process/types.nupp"},
    {source = "src/io/net/internal/tlstypes.nupp", output = "nupp/compiler/io/net/internal/tlstypes.nupp"},
    {source = "src/nupp/io/http/messages.nupp", output = "nupp/compiler/nupp/io/http/messages.nupp"},
    {source = "src/nupp/io/internal/bounds.nupp", output = "nupp/compiler/nupp/io/internal/bounds.nupp"},
    {source = "src/nupp/io/internal/bytes.nupp", output = "nupp/compiler/nupp/io/internal/bytes.nupp"},
    {source = "src/nupp/io/internal/bufferstate.nupp", output = "nupp/compiler/nupp/io/internal/bufferstate.nupp"},
    {
        source = "src/nupp/io/internal/portablebuffer.nupp",
        output = "nupp/compiler/nupp/io/internal/portablebuffer.nupp"
    },
    {
        source = "src/bytes/internal/allocatorstorage.nupp",
        output = "nupp/compiler/bytes/internal/allocatorstorage.nupp"
    },
    {source = "src/nupp/io/internal/ownedreader.nupp", output = "nupp/compiler/nupp/io/internal/ownedreader.nupp"},
    {source = "src/nupp/io/internal/scalars.nupp", output = "nupp/compiler/nupp/io/internal/scalars.nupp"},
    {
        source = "src/nupp/io/http/internal/readiness.nupp",
        output = "nupp/compiler/nupp/io/http/internal/readiness.nupp"
    },
    {
        source = "src/nupp/io/http/internal/transport.nupp",
        output = "nupp/compiler/nupp/io/http/internal/transport.nupp"
    },
    {source = "src/nupp/gpu/internal.nupp", output = "nupp/compiler/nupp/gpu/internal.nupp"},
    {source = "src/nupp/gpu/layoutfacts.nupp", output = "nupp/compiler/nupp/gpu/layoutfacts.nupp"},
    {source = "src/nupp/runtime/provider/gpucosts.nupp", output = "nupp/compiler/nupp/runtime/provider/gpucosts.nupp"},
    {
        source = "src/nupp/runtime/provider/gpudevice.nupp",
        output = "nupp/compiler/nupp/runtime/provider/gpudevice.nupp"
    },
    {source = "src/nupp/runtime/provider/wgpu.nupp", output = "nupp/compiler/nupp/runtime/provider/wgpu.nupp"},
    {
        source = "src/nupp/runtime/provider/wgpumemory.nupp",
        output = "nupp/compiler/nupp/runtime/provider/wgpumemory.nupp"
    },
    {
        source = "src/nupp/runtime/provider/wgpurender.nupp",
        output = "nupp/compiler/nupp/runtime/provider/wgpurender.nupp"
    },
    {
        source = "src/nupp/runtime/browser/webgpu/internal.nupp",
        output = "nupp/compiler/nupp/runtime/browser/webgpu/internal.nupp"
    },
    {source = "src/nupp/runtime/browser/uri.nupp", output = "nupp/compiler/nupp/runtime/browser/uri.nupp"},
    {source = "src/nupp/io/uri/whatwg.nupp", output = "nupp/compiler/nupp/io/uri/whatwg.nupp"},
    {source = "src/nupp/io/uri/provider.nupp", output = "nupp/compiler/nupp/io/uri/provider.nupp"},
    {source = "src/nupp/runtime/browser/init.nupp", output = "nupp/compiler/nupp/runtime/browser/init.nupp"},
    {source = "src/nupp/compiler/init.nupp", output = "nupp/compiler/nupp/compiler/init.nupp"},
    {source = "src/nupp/compiler/hostpid.nupp", output = "nupp/compiler/nupp/compiler/hostpid.nupp"},
    {source = "src/nupp/compiler/nativehash.nupp", output = "nupp/compiler/nupp/compiler/nativehash.nupp"},
    {
        source = "src/nupp/compiler/runtime/extensions.nupp",
        output = "nupp/compiler/nupp/compiler/runtime/extensions.nupp"
    },
    {source = "src/nupp/compiler/runtime/math.nupp", output = "nupp/compiler/nupp/compiler/runtime/math.nupp"},
    {source = "src/nupp/compiler/runtime/reflect.nupp", output = "nupp/compiler/nupp/compiler/runtime/reflect.nupp"},
    {
        source = "src/nupp/compiler/runtime/typewitness.nupp",
        output = "nupp/compiler/nupp/compiler/runtime/typewitness.nupp"
    },
    {source = "src/nupp/digest/internal/sha256.nupp", output = "nupp/compiler/nupp/digest/internal/sha256.nupp"},
    {source = "src/nupp/vm/cryptobinding.nupp", output = "nupp/compiler/nupp/vm/cryptobinding.nupp"},
    {source = "src/nupp/vm/storagebinding.nupp", output = "nupp/compiler/nupp/vm/storagebinding.nupp"},
    {source = "src/nupp/vm/systembinding.nupp", output = "nupp/compiler/nupp/vm/systembinding.nupp"},
    {source = "src/nupp/runtime/browser/effects.nupp", output = "nupp/compiler/nupp/runtime/browser/effects.nupp"},
    {source = "src/nupp/host/internal/ffi.nupp", output = "nupp/compiler/nupp/host/internal/ffi.nupp"},
    {source = "src/nupp/host/internal/values.nupp", output = "nupp/compiler/nupp/host/internal/values.nupp"},
    {source = "src/nupp/runtime/browser/host.nupp", output = "nupp/compiler/nupp/runtime/browser/host.nupp"},
    {source = "src/nupp/runtime/browser/hostwire.nupp", output = "nupp/compiler/nupp/runtime/browser/hostwire.nupp"},
    {source = "src/nupp/runtime/browser/response.nupp", output = "nupp/compiler/nupp/runtime/browser/response.nupp"},
    {source = "src/nupp/runtime/browser/crypto.nupp", output = "nupp/compiler/nupp/runtime/browser/crypto.nupp"},
    {source = "src/nupp/runtime/browser/http.nupp", output = "nupp/compiler/nupp/runtime/browser/http.nupp"},
    {source = "src/nupp/runtime/browser/files.nupp", output = "nupp/compiler/nupp/runtime/browser/files.nupp"},
    {source = "src/nupp/runtime/browser/path.nupp", output = "nupp/compiler/nupp/runtime/browser/path.nupp"},
    {
        source = "src/nupp/runtime/browser/suspension.nupp",
        output = "nupp/compiler/nupp/runtime/browser/suspension.nupp"
    },
    {source = "src/nupp/runtime/browser/time.nupp", output = "nupp/compiler/nupp/runtime/browser/time.nupp"},
    {source = "src/nupp/runtime/browser/workers.nupp", output = "nupp/compiler/nupp/runtime/browser/workers.nupp"},
    {source = "src/nupp/runtime/provider/lunajson.nupp", output = "nupp/compiler/nupp/runtime/provider/lunajson.nupp"},
    {source = "src/nupp/runtime/filesystemerror.nupp", output = "nupp/compiler/nupp/runtime/filesystemerror.nupp"},
    {source = "src/nupp/runtime/filesystemfd.nupp", output = "nupp/compiler/nupp/runtime/filesystemfd.nupp"},
    {source = "src/nupp/runtime/filesystem.nupp", output = "nupp/compiler/nupp/runtime/filesystem.nupp"},
    {source = "src/nupp/runtime/filetransfers.nupp", output = "nupp/compiler/nupp/runtime/filetransfers.nupp"},
    {source = "src/nupp/runtime/fileglob.nupp", output = "nupp/compiler/nupp/runtime/fileglob.nupp"},
    {source = "src/nupp/runtime/filepaths.nupp", output = "nupp/compiler/nupp/runtime/filepaths.nupp"},
    {source = "src/nupp/runtime/temporaryhooks.nupp", output = "nupp/compiler/nupp/runtime/temporaryhooks.nupp"},
    {source = "src/nupp/compiler/corecdecl.nupp", output = "nupp/compiler/nupp/compiler/corecdecl.nupp"},
    {source = "src/nupp/compiler/nativecdecl.nupp", output = "nupp/compiler/nupp/compiler/nativecdecl.nupp"},
    {source = "src/nupp/generator.nupp", output = "nupp/compiler/nupp/generator.nupp"},
    {source = "src/nupp/runtime/files.nupp", output = "nupp/compiler/nupp/runtime/files.nupp"},
    {source = "src/nupp/runtime/processes.nupp", output = "nupp/compiler/nupp/runtime/processes.nupp"},
    {
        source = "src/nupp/runtime/provider/coreclock.nupp",
        output = "nupp/compiler/nupp/runtime/provider/coreclock.nupp"
    },
    {source = "src/nupp/runtime/provider/corehttp.nupp", output = "nupp/compiler/nupp/runtime/provider/corehttp.nupp"},
    {
        source = "src/nupp/runtime/provider/corenethost.nupp",
        output = "nupp/compiler/nupp/runtime/provider/corenethost.nupp"
    },
    {
        source = "src/nupp/runtime/provider/coreprocesshost.nupp",
        output = "nupp/compiler/nupp/runtime/provider/coreprocesshost.nupp"
    },
    {
        source = "src/nupp/runtime/provider/coresystem.nupp",
        output = "nupp/compiler/nupp/runtime/provider/coresystem.nupp"
    },
    {
        source = "src/nupp/runtime/provider/heapstorage.nupp",
        output = "nupp/compiler/nupp/runtime/provider/heapstorage.nupp"
    },
    {source = "src/nupp/runtime/reactor.nupp", output = "nupp/compiler/nupp/runtime/reactor.nupp"},
    {source = "src/nupp/vm/clock.nupp", output = "nupp/compiler/nupp/vm/clock.nupp"},
    {source = "src/nupp/vm/files.nupp", output = "nupp/compiler/nupp/vm/files.nupp"},
    {source = "src/nupp/vm/http.nupp", output = "nupp/compiler/nupp/vm/http.nupp"},
    {source = "src/nupp/vm/net.nupp", output = "nupp/compiler/nupp/vm/net.nupp"},
    {source = "src/nupp/vm/process.nupp", output = "nupp/compiler/nupp/vm/process.nupp"},
    {source = "src/nupp/runtime/provider/coreuri.nupp", output = "nupp/compiler/nupp/runtime/provider/coreuri.nupp"},
    {source = "src/nupp/vm/uri.nupp", output = "nupp/compiler/nupp/vm/uri.nupp"},
    {
        source = "src/nupp/runtime/provider/corechannels.nupp",
        output = "nupp/compiler/nupp/runtime/provider/corechannels.nupp"
    },
    {
        source = "src/nupp/runtime/provider/corewakes.nupp",
        output = "nupp/compiler/nupp/runtime/provider/corewakes.nupp"
    },
    {
        source = "src/nupp/runtime/provider/coreworkers.nupp",
        output = "nupp/compiler/nupp/runtime/provider/coreworkers.nupp"
    },
    {
        source = "src/nupp/runtime/provider/coreworkersnative.nupp",
        output = "nupp/compiler/nupp/runtime/provider/coreworkersnative.nupp"
    },
    {source = "src/nupp/runtime/scheduler.nupp", output = "nupp/compiler/nupp/runtime/scheduler.nupp"},
    {source = "src/nupp/runtime/taskfailures.nupp", output = "nupp/compiler/nupp/runtime/taskfailures.nupp"},
    {source = "src/nupp/runtime/taskownership.nupp", output = "nupp/compiler/nupp/runtime/taskownership.nupp"},
    {source = "src/nupp/runtime/taskqueue.nupp", output = "nupp/compiler/nupp/runtime/taskqueue.nupp"},
    {
        source = "src/nupp/suspension/internal/coroutines.nupp",
        output = "nupp/compiler/nupp/suspension/internal/coroutines.nupp"
    },
    {
        source = "src/nupp/suspension/internal/provider.nupp",
        output = "nupp/compiler/nupp/suspension/internal/provider.nupp"
    },
    {source = "src/nupp/compiler/floatparts.nupp", output = "nupp/compiler/nupp/compiler/floatparts.nupp"},
    {
        source = "src/nupp/compiler/project/plaincodec.nupp",
        output = "nupp/compiler/nupp/compiler/project/plaincodec.nupp"
    },
    {source = "src/nupp/compiler/vm/imagebytes.nupp", output = "nupp/compiler/nupp/compiler/vm/imagebytes.nupp"},
    {source = "src/nupp/runtime/chunkcode.nupp", output = "nupp/compiler/nupp/runtime/chunkcode.nupp"},
    {source = "src/nupp/runtime/coderecipe.nupp", output = "nupp/compiler/nupp/runtime/coderecipe.nupp"},
    {
        source = "src/nupp/runtime/coroutineconstructors.nupp",
        output = "nupp/compiler/nupp/runtime/coroutineconstructors.nupp"
    },
    {source = "src/nupp/runtime/libraryvalues.nupp", output = "nupp/compiler/nupp/runtime/libraryvalues.nupp"},
    {source = "src/nupp/runtime/luaargs.nupp", output = "nupp/compiler/nupp/runtime/luaargs.nupp"},
    {source = "src/nupp/runtime/luaio.nupp", output = "nupp/compiler/nupp/runtime/luaio.nupp"},
    {source = "src/nupp/runtime/luaprocess.nupp", output = "nupp/compiler/nupp/runtime/luaprocess.nupp"},
    {source = "src/nupp/runtime/luastreams.nupp", output = "nupp/compiler/nupp/runtime/luastreams.nupp"},
    {
        source = "src/nupp/runtime/provider/corereflection.nupp",
        output = "nupp/compiler/nupp/runtime/provider/corereflection.nupp"
    },
    {source = "src/nupp/vm.nupp", output = "nupp/compiler/nupp/vm.nupp"},
    {source = "src/nupp/vm/snapshot.nupp", output = "nupp/compiler/nupp/vm/snapshot.nupp"},
    {source = "src/nupp/runtime/buffercalls.nupp", output = "nupp/compiler/nupp/runtime/buffercalls.nupp"},
    {source = "src/nupp/runtime/clockcalls.nupp", output = "nupp/compiler/nupp/runtime/clockcalls.nupp"},
    {source = "src/nupp/runtime/debugcalls.nupp", output = "nupp/compiler/nupp/runtime/debugcalls.nupp"},
    {source = "src/nupp/runtime/filecalls.nupp", output = "nupp/compiler/nupp/runtime/filecalls.nupp"},
    {source = "src/nupp/runtime/filesystemcalls.nupp", output = "nupp/compiler/nupp/runtime/filesystemcalls.nupp"},
    {source = "src/nupp/runtime/foreigncalls.nupp", output = "nupp/compiler/nupp/runtime/foreigncalls.nupp"},
    {source = "src/nupp/runtime/gccalls.nupp", output = "nupp/compiler/nupp/runtime/gccalls.nupp"},
    {source = "src/nupp/runtime/hashcalls.nupp", output = "nupp/compiler/nupp/runtime/hashcalls.nupp"},
    {source = "src/nupp/runtime/hostcalls.nupp", output = "nupp/compiler/nupp/runtime/hostcalls.nupp"},
    {source = "src/nupp/runtime/httpcalls.nupp", output = "nupp/compiler/nupp/runtime/httpcalls.nupp"},
    {source = "src/nupp/runtime/netcalls.nupp", output = "nupp/compiler/nupp/runtime/netcalls.nupp"},
    {source = "src/nupp/runtime/pollcalls.nupp", output = "nupp/compiler/nupp/runtime/pollcalls.nupp"},
    {source = "src/nupp/runtime/poolcalls.nupp", output = "nupp/compiler/nupp/runtime/poolcalls.nupp"},
    {source = "src/nupp/runtime/processcalls.nupp", output = "nupp/compiler/nupp/runtime/processcalls.nupp"},
    {source = "src/nupp/runtime/scalarcalls.nupp", output = "nupp/compiler/nupp/runtime/scalarcalls.nupp"},
    {source = "src/nupp/runtime/codecalls.nupp", output = "nupp/compiler/nupp/runtime/codecalls.nupp"},
    {source = "src/nupp/runtime/reportcalls.nupp", output = "nupp/compiler/nupp/runtime/reportcalls.nupp"},
    {source = "src/nupp/runtime/storagecalls.nupp", output = "nupp/compiler/nupp/runtime/storagecalls.nupp"},
    {source = "src/nupp/runtime/taskcalls.nupp", output = "nupp/compiler/nupp/runtime/taskcalls.nupp"},
    {source = "src/nupp/runtime/timecalls.nupp", output = "nupp/compiler/nupp/runtime/timecalls.nupp"},
    {source = "src/nupp/runtime/uricalls.nupp", output = "nupp/compiler/nupp/runtime/uricalls.nupp"},
    {
        source = "src/nupp/runtime/provider/corefiles.nupp",
        output = "nupp/compiler/nupp/runtime/provider/corefiles.nupp"
    },
    {
        source = "src/nupp/runtime/provider/coresnapshot.nupp",
        output = "nupp/compiler/nupp/runtime/provider/coresnapshot.nupp"
    },
    {
        source = "src/nupp/runtime/provider/checkpointencoder.nupp",
        output = "nupp/compiler/nupp/runtime/provider/checkpointencoder.nupp"
    },
    {source = "src/nupp/runtime/snapshotchain.nupp", output = "nupp/compiler/nupp/runtime/snapshotchain.nupp"},
    {
        source = "src/nupp/runtime/provider/snapshotwrites.nupp",
        output = "nupp/compiler/nupp/runtime/provider/snapshotwrites.nupp"
    },
    {
        source = "src/nupp/runtime/provider/coregames.nupp",
        output = "nupp/compiler/nupp/runtime/provider/coregames.nupp"
    },
    {
        source = "src/nupp/runtime/provider/coretemporary.nupp",
        output = "nupp/compiler/nupp/runtime/provider/coretemporary.nupp"
    },
    {
        source = "src/nupp/runtime/provider/coretaskownership.nupp",
        output = "nupp/compiler/nupp/runtime/provider/coretaskownership.nupp"
    },
    {source = "src/nupp/runtime/hashset.nupp", output = "nupp/compiler/nupp/runtime/hashset.nupp"},
    {source = "src/nupp/runtime/setoperations.nupp", output = "nupp/compiler/nupp/runtime/setoperations.nupp"},
    {source = "src/nupp/runtime/setoperators.nupp", output = "nupp/compiler/nupp/runtime/setoperators.nupp"},
    {source = "src/nupp/runtime/protocol.nupp", output = "nupp/compiler/nupp/runtime/protocol.nupp"},
    {source = "src/nupp/protocol.nupp", output = "nupp/compiler/nupp/protocol.nupp"},
    {source = "src/nupp/runtime/snapshotobjects.nupp", output = "nupp/compiler/nupp/runtime/snapshotobjects.nupp"},
    {source = "src/nupp/runtime/tableprotocol.nupp", output = "nupp/compiler/nupp/runtime/tableprotocol.nupp"},
    {source = "src/nupp/runtime/storage.nupp", output = "nupp/compiler/nupp/runtime/storage.nupp"},
    {source = "src/nupp/runtime/managed.nupp", output = "nupp/compiler/nupp/runtime/managed.nupp"},
    {source = "src/coroutine/internal/jobs.nupp", output = "nupp/compiler/coroutine/internal/jobs.nupp"},
    {source = "src/io/internal/process/restored.nupp", output = "nupp/compiler/io/internal/process/restored.nupp"},
    {
        source = "src/nupp/compiler/project/coveredgraph.nupp",
        output = "nupp/compiler/nupp/compiler/project/coveredgraph.nupp"
    },
    {source = "src/nupp/io/net/restored.nupp", output = "nupp/compiler/nupp/io/net/restored.nupp"},
    {source = "src/nupp/core/bytecode/varint.nupp", output = "nupp/compiler/nupp/core/bytecode/varint.nupp"},
    {source = "src/nupp/runtime/basedsave.nupp", output = "nupp/compiler/nupp/runtime/basedsave.nupp"},
    {source = "src/nupp/runtime/compactsave.nupp", output = "nupp/compiler/nupp/runtime/compactsave.nupp"},
    {source = "src/nupp/runtime/hostfacts.nupp", output = "nupp/compiler/nupp/runtime/hostfacts.nupp"},
    {source = "src/nupp/runtime/operations.nupp", output = "nupp/compiler/nupp/runtime/operations.nupp"},
    {
        source = "src/nupp/runtime/provider/corecovered.nupp",
        output = "nupp/compiler/nupp/runtime/provider/corecovered.nupp"
    },
    {
        source = "src/nupp/runtime/provider/corelayouts.nupp",
        output = "nupp/compiler/nupp/runtime/provider/corelayouts.nupp"
    },
    {source = "src/nupp/runtime/restorepolicies.nupp", output = "nupp/compiler/nupp/runtime/restorepolicies.nupp"},
    {source = "src/nupp/runtime/savesizes.nupp", output = "nupp/compiler/nupp/runtime/savesizes.nupp"},
    {source = "src/nupp/runtime/provider/zstd.nupp", output = "nupp/compiler/nupp/runtime/provider/zstd.nupp"},
    {
        source = "src/nupp/runtime/schedulerinspection.nupp",
        output = "nupp/compiler/nupp/runtime/schedulerinspection.nupp"
    },
    {source = "src/nupp/runtime/stringhelpers.nupp", output = "nupp/compiler/nupp/runtime/stringhelpers.nupp"},
    {source = "src/nupp/workers/inspection.nupp", output = "nupp/compiler/nupp/workers/inspection.nupp"},
    {source = "src/nupp/workers/progress.nupp", output = "nupp/compiler/nupp/workers/progress.nupp"},
    {
        source = "src/nupp/runtime/vendor/lunajson/decoder.lua",
        output = "nupp/compiler/nupp/runtime/vendor/lunajson/decoder.lua"
    },
    {
        source = "src/nupp/runtime/vendor/lunajson/encoder.lua",
        output = "nupp/compiler/nupp/runtime/vendor/lunajson/encoder.lua"
    },
    -- The built-in project templates `nupp init` scaffolds from.
    --
    -- They live outside `src` on purpose. A template's filenames carry the
    -- substitutions that make it a template -- `src/${moduleName}.nupp` -- and a
    -- tree under an include root is a tree the compiler tries to compile, so the
    -- one place these cannot go is beside the modules that read them.
    --
    -- Staged under the compiler's own modules so `nupp.compiler.bundled` finds them
    -- by one relative path whether it is reading a directory or a stamped binary's
    -- payload. That is also why each is named rather than globbed: a string
    -- resource derives its output from the include roots, which for a path outside
    -- them means staging beside the build rather than under the modules, and a
    -- resource landing there is dropped from a bundle as unreachable.
    --
    -- `tests/integration/templates/contracts/resources/templateresourcetest.nupp` holds
    -- this list to the directory, so a template file added without a line here fails
    -- the suite rather than going quietly missing from every released binary.
    {source = "templates/app/.gitignore", output = "nupp/compiler/templates/app/.gitignore"},
    {source = "templates/app/README.md", output = "nupp/compiler/templates/app/README.md"},
    {source = "templates/app/package.nupp", output = "nupp/compiler/templates/app/package.nupp"},
    {source = "templates/app/src/greeting.nupp", output = "nupp/compiler/templates/app/src/greeting.nupp"},
    {source = "templates/app/src/main.nupp", output = "nupp/compiler/templates/app/src/main.nupp"},
    {source = "templates/app/template.nupp", output = "nupp/compiler/templates/app/template.nupp"},
    {source = "templates/app/tests/greetingtest.nupp", output = "nupp/compiler/templates/app/tests/greetingtest.nupp"},
    {source = "templates/lib/package.nupp", output = "nupp/compiler/templates/lib/package.nupp"},
    {source = "templates/lib/src/${moduleName}.nupp", output = "nupp/compiler/templates/lib/src/${moduleName}.nupp"},
    {source = "templates/lib/template.nupp", output = "nupp/compiler/templates/lib/template.nupp"},
    {source = "templates/lib/tests/greettest.nupp", output = "nupp/compiler/templates/lib/tests/greettest.nupp"},
}

-- The test runner's source set: all of src but the native core. The core's
-- runtime (src/nupp/runtime/core) is compiled for the core, not for the VM
-- the runner is, but for the C codecs both runtimes bind, and no suite loads
-- its build tooling (src/nupp/core) by name. A target's sources take globs but
-- no exclusions, so the trees beside the core are named one by one;
-- bootstraptest holds the list to src.
local TEST_RUNNER_SOURCES = {
    "src/*.nupp",
    "src/nupp/*.nupp",
    "src/nupp/runtime/*.nupp",
    "src/nupp/runtime/core/compressioncodec.nupp",
    "src/nupp/runtime/core/crccodec.nupp",
    "src/nupp/runtime/core/yamlcodec.nupp",
    "src/bytes/**.nupp",
    "src/compiler/**.nupp",
    "src/coroutine/**.nupp",
    "src/debug/**.nupp",
    "src/io/**.nupp",
    "src/math/**.nupp",
    "src/os/**.nupp",
    "src/regex/**.nupp",
    "src/serde/**.nupp",
    "src/sqlite/**.nupp",
    "src/types/**.nupp",
    "src/nupp/array/**.nupp",
    "src/nupp/bench/**.nupp",
    "src/nupp/build/**.nupp",
    "src/nupp/checksum/**.nupp",
    "src/nupp/cli/**.nupp",
    "src/nupp/codec/**.nupp",
    "src/nupp/compiler/**.nupp",
    "src/nupp/compression/**.nupp",
    "src/nupp/digest/**.nupp",
    "src/nupp/gamepad/**.nupp",
    "src/nupp/gpu/**.nupp",
    "src/nupp/host/**.nupp",
    "src/nupp/internal/**.nupp",
    "src/nupp/io/**.nupp",
    "src/nupp/mem/**.nupp",
    "src/nupp/serde/**.nupp",
    "src/nupp/suspension/**.nupp",
    "src/nupp/time/**.nupp",
    "src/nupp/tools/**.nupp",
    "src/nupp/util/**.nupp",
    "src/nupp/vm/**.nupp",
    "src/nupp/window/**.nupp",
    "src/nupp/workers/**.nupp",
    "src/nupp/runtime/bindings/**.nupp",
    "src/nupp/runtime/browser/**.nupp",
    "src/nupp/runtime/provider/**.nupp",
    "src/nupp/runtime/vm/**.nupp",
}

return {
    -- No edition: the pinned compiler does not know the key.
    include = {"src", "evals/lib"},

    build = {
        outDir = "build",
        default = "dist",
        targets = {
            testRunner = {
                kind = "binary",
                description = "Build the test runner",
                outDir = "build/test-runner",
                entries = {"nupp.tools.test.main"},
                -- Lua suites load project modules by name after discovery, so no
                -- static entry graph can enumerate what a selected run will need.
                -- Carry the source set the suites test; coverage then instruments the
                -- same modules an ordinary runner can load dynamically.
                sources = TEST_RUNNER_SOURCES,

                nativeFeatures = {workers = true},
                resources = RESOURCES,
                stub = "nupp",
                output = "build/nupp-test",
            },
            dist = {
                kind = "binary",
                description = "Build the compiler launcher and runtime",
                entries = {"nupp.tools.main"},
                nativeFeatures = {gpu = true, workers = false},
                resources = RESOURCES,
                stub = "nupp",
                output = "build/dist/nupp",
            },
            docs = {
                kind = "docs",
                sources = {
                    "src/nupp",
                    "vm/prelude/namespaces.nupp",
                    "src/serde",
                    "src/sqlite",
                    "src/bytes",
                    "src/types",
                    "src/own.nupp",
                    "src/io",
                    "src/os",
                    "src/math",
                    "src/package",
                    "src/coroutine",
                    "src/debug",
                    "src/regex",
                    "src/utf8.nupp",
                    "src/assert.nupp",
                    "src/warn.nupp",
                    "src/region.nupp",
                    -- The facade re-exports types defined by its internal units.
                    "src/compiler/init.nupp",
                    "src/compiler/internal",
                    "src/simd.nupp",
                    "src/events.nupp"
                },
                format = "both",
                outDir = "build/docs",
                title = "Nupp API",
                name = "Nupp",
                description = "A statically typed language with refinement types, native compilation, SIMD and GPU compute.",
                github = "https://github.com/nupp-lang/nupp",
                logo = "images/nupp.svg",
                favicon = "images/nupp-icon-32.png",
                public = "docs/public",
                customCss = "docs/public/nupp.css",
                -- Every diagnostic code, generated from what `nupp explain` knows and
                -- appended to the handwritten page that says what a diagnostic is.
                -- Listing them here instead would be a copy of the compiler's own
                -- table, stale the first time a code is added.
                diagnostics = {
                    path = "reference/diagnostics",
                    title = "Diagnostics",
                    source = "docs/reference/diagnostics.md",
                },
                -- The standard library on one page, read from the declarations the
                -- checker itself loads. The prelude is public API written in a
                -- private tree, so without this the one library every program uses
                -- is the one the site never shows. It sits in the API reference
                -- under the standard module that owns each declaration.
                stdlib = {path = "api", title = "API reference",},
                -- Publish the home page and the reader guides. Keep engineering
                -- notes and CI reports out of navigation, search and page output.
                pages = {
                    {
                        base = "docs",
                        glob = {
                            "docs/index.md",
                            "docs/getting-started/**.md",
                            "docs/learn/**.md",
                            "docs/reference/**.md",
                        },
                    },
                    -- What deriving adds to a declaration reads as one page
                    -- whether a reader arrives from the reference or from the
                    -- module route, so the reference page is also the overview
                    -- above `types.derive`'s generated field list. Every other
                    -- standard module says what it has to say in its own blurb.
                    {path = "modules/types/derive", title = "types.derive", source = "docs/reference/derives.md",},
                },
            },
        },
    },

    test = {build = "testRunner", argv = {"build/nupp-test"}},

    tasks = {
        runtime = {
            description = "Generate C from the runtime sources and build the core bridge",
            argv = {"sh", "scripts/core-c", "--no-format"},
        },
        proofs = {
            description = "Run all CBMC proofs or the named proofs",
            argv = {"sh", "bin/nupp", "run", "native/proofs/proofs.nupp"},
        },
        [
            "syntax-tree"
        ] = {
            description = "Write the syntax tree accessors from the production files",
            argv = {"sh", "bin/nupp", "run", "scripts/syntax-tree.nupp"},
        },
        [
            "docs-serve"
        ] = {
            description = "Build the docs site and serve it until stopped",
            argv = {"node", "scripts/docs-serve.mjs"},
        },
        [
            "annotated-lua-corpus"
        ] = {
            description = "Fetch the pinned LuaLS corpus and exercise annotation ingestion",
            argv = {"sh", "scripts/annotated-lua-corpus.sh"},
        },
    },

    selfHost = {
        target = "dist",
        -- The matching execution runtime and compiler image that lower a cold
        -- checkout. Both are fetched and verified against the host's immutable
        -- seed pins before any source-built execution runtime is needed.
        -- Sources may use a new language feature only after a seed carrying it
        -- is available and its consuming pin moves with the source change.
        --
        -- Run through `sh`, because this is a shell script and the command is
        -- spawned rather than handed to a shell: Windows cannot execute it by name
        -- and reported it as an unrecognized program, which is where `nupp fixpoint`
        -- stopped there. Every host that can run `bin/nupp` at all has `sh`.
        bootstrap = "sh scripts/toolchain stage0-seed",
        -- The target `nupp fixpoint --binary` stamps twice. Naming it here rather
        -- than in the command keeps the compiler from knowing anything about how
        -- this particular project chose to package itself.
        binary = "dist",
    }
}
