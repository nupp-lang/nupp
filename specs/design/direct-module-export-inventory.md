# Remaining direct module export inventory

Entries marked remaining are ordinary namespaces or descriptors that still need
a binding audit before conversion. Retained entries rely on the existing module
value's identity or behavior. Keep this list in lockstep with source when
converting a module.

- `src/assert.nupp` — retained, callable value. The global and `require("assert")` share the helper table and its call metamethod. Protected by `asserttest.theCallableIsTheGlobalAndRequiredModule`.
- `src/debug/internal/clock.nupp` — retained, callable value. `debug.log` calls the selected clock value directly to cache its timestamps. Protected by `logtest.theTimestampIsCachedToTheSecond`.
- `src/events.nupp` — remaining.
- `src/io/cli.nupp` — remaining.
- `src/io/internal/process/init.nupp` — remaining.
- `src/math/geometry/init.nupp` — remaining.
- `src/nupp/bench/internal/statistics.nupp` — remaining.
- `src/nupp/codec/json/aot.nupp` — remaining.
- `src/nupp/codec/json/provider.nupp` — retained, true alias. JSON value and compiled serde consumers use the original portable codec provider and its shared markers. Protected by `providerconformancetest.directAliasesKeepTheProviderObject`.
- `src/nupp/compiler/check/receiverintrinsics.nupp` — retained, dynamic keys. The call checker indexes the receiver method map by the callee name. Protected by `benchtest.bundledBenchmarkChecksWithItsFinalNamesWithoutCheckoutModuleRoots`.
- `src/nupp/compiler/cinterop/cdecl.nupp` — retained, true alias. C header importers use the same model table extended with declaration operations. Protected by `cdecltest.declarationFunctionsExtendTheModelTableInPlace`.
- `src/nupp/compiler/cinterop/model.nupp` — retained, mutable value. `nupp.compiler.cinterop.cdecl` installs its declaration operations into this exact table. Protected by `cdecltest.declarationFunctionsExtendTheModelTableInPlace`.
- `src/nupp/compiler/init.nupp` — retained, namespace table. Consumers of `require("nupp.compiler")` share one empty table. Omitting the export returns a boolean. Protected by `moduleexportstest.namespaceMarkersRetainTheirTableIdentity`.
- `src/nupp/compiler/stable.nupp` — retained, callable value. Checker and build caches invoke the memoization formatter directly. Protected by `cachestamptest.stableTextDoesNotDependOnCollidingKeyInsertionOrder`.
- `src/nupp/compiler/syntax/filedirectives.nupp` — retained, dynamic keys. The parser looks up an arbitrary source directive by name, including unknown names. Protected by `parsertest` and `fmtwidthtest.internalInnerAnnotationStaysTightAndAtFileScope`.
- `src/nupp/derive.nupp` — remaining.
- `src/nupp/digest/internal/streaming.nupp` — remaining.
- `src/nupp/gpu/operations.nupp` — remaining.
- `src/nupp/gpu/types.nupp` — remaining.
- `src/nupp/io/http/init.nupp` — remaining.
- `src/nupp/io/net/internal.nupp` — retained, dynamic registry. The network stream implementation installs the handle accessor that TLS subsequently reads from the same table. Protected by `tlstest.aVerifiedHandshakeCarriesBytesBothWays`.
- `src/nupp/io/path/pathtext.nupp` — remaining.
- `src/nupp/io/path/provider.nupp` — retained, true alias. `nupp.io.path` shares the selected environmental path provider by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/io/uri/provider.nupp` — retained, true alias. `nupp.io.uri` shares the selected URI parser by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/mem/span.nupp` — remaining.
- `src/nupp/runtime/bindings/entropy.nupp` — retained, true alias. `nupp.runtime.entropy` uses the selected entropy provider by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/runtime/bindings/files.nupp` — retained, true alias. `io.internal.files` and `io.internal.portablefile` use the selected file provider by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/runtime/bindings/gpu.nupp` — retained, true alias. `io.gpu` loads the selected GPU provider by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/runtime/bindings/host.nupp` — retained, true alias. `os.host` uses the selected host-services provider by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/runtime/bindings/http.nupp` — retained, true alias. `nupp.io.http` uses the selected HTTP transport by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/runtime/bindings/suspension.nupp` — retained, true alias. `nupp.suspension.selected` shares the selected provider with the suspension facade and host API by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/runtime/bindings/system.nupp` — retained, true alias. `nupp.runtime.system` uses the selected system provider by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/runtime/bitops.nupp` — retained, true alias. Compiler and standard library consumers use the built-in `bit` table directly. Protected by `providerconformancetest.directAliasesKeepTheProviderObject`.
- `src/nupp/runtime/browser/memory.nupp` — retained, true alias. Browser HTTP, files and GPU borrow memory through the active guest transport, including its installed lease bookkeeping. Protected by `hostfacadestest.browserMemoryIsTheActiveGuestTransport`.
- `src/nupp/runtime/browser/suspension.nupp` — retained, mutable value. Browser handler installations replace a slot on the provider table and restore it when closed. Protected by `providerconformancetest.browserInstallationRestoresItsProviderSlot`.
- `src/nupp/runtime/browser/workers.nupp` — retained, dynamic registry. Browser channel and worker bundles inspect the registration count through the provider’s dynamically installed `__registered` hook. Protected by `bundlechanneltest.aStampedBinaryParksChannelWaitsWithoutBlockingSiblingTasks`.
- `src/nupp/runtime/coveragecounter.nupp` — retained, mutable value. Probe writes use the dynamic file and site metatables read by the test runner. Protected by `coveragetest.theCountersModuleCountsWhereTheRunnerReads`.
- `src/nupp/runtime/hotreload.nupp` — retained, mutable value. Generated watch modules access the same reload API through `_G.__nuppHotReload` and module loading. Protected by `providerconformancetest.reloadPublishesItsOwnTable`.
- `src/nupp/runtime/provider/bufferfallback.nupp` — retained, dynamic registry. The VM maps the native-buffer module onto an open empty table so optional hooks select the checked buffer path. Protected by `bufferapitest`.
- `src/nupp/runtime/provider/checksum.nupp` — retained, dynamic registry. The checksum facade loads the provider and retains dynamically keyed algorithm descriptors. Protected by `digestprovidertest.builtinChecksumProviderRetainsCanonicalDescriptors`.
- `src/nupp/runtime/provider/corelogclock.nupp` — retained, callable value. Core-built logging calls the clock function directly for timestamps. Protected by `corewarnlogtest.currentLoggerRetainsTimestampControls`.
- `src/nupp/runtime/provider/digest.nupp` — retained, dynamic registry. The digest facade retains the provider and its canonical algorithm descriptors across operations. Protected by `digestprovidertest.builtinDigestProviderRetainsCanonicalDescriptors`.
- `src/nupp/runtime/provider/mac.nupp` — retained, dynamic registry. The MAC facade retains the keyed provider catalog across operations. Protected by `digestprovidertest.checksumAndMacRetainCatalogsDuringOperations`.
- `src/nupp/runtime/provider/nativecompression.nupp` — retained, dynamic registry. The compression facade resolves and retains the catalog of native format instances. Protected by `compressionprovidertest.targetBindingRetainsCatalogWithoutDiscovery`.
- `src/nupp/runtime/provider/nativecrc.nupp` — retained, true alias. The native CRC facility receives the exact selected C symbol namespace. Protected by `providerconformancetest.directAliasesKeepTheProviderObject`.
- `src/nupp/runtime/provider/nativetime.nupp` — retained, mutable value. The scheduler and core-clock facade share one timer provider instance, including its pending wakeups. Protected by `timerstest.timeSelectsTheRustBaseProvider`.
- `src/nupp/runtime/provider/suspension.nupp` — retained, true alias. The native suspension binding reuses the internal provider and its handler registrations. Protected by `providerconformancetest.directAliasesKeepTheProviderObject`.
- `src/nupp/runtime/structvalue.nupp` — retained, true alias. Struct lowering uses the selected memory representation's exact struct constructor table. Protected by `providerconformancetest.directAliasesKeepTheProviderObject`.
- `src/nupp/runtime/uuidprovider.nupp` — retained, true alias. The UUID facade loads the selected provider once and calls its original operations. Protected by `hostfacadestest.hostAndVmBindingsSelectTheTargetImplementationOnce`.
- `src/nupp/serde/internal/valuebuilder.nupp` — remaining.
- `src/nupp/suspension/host.nupp` — remaining.
- `src/nupp/suspension/init.nupp` — remaining.
- `src/nupp/tasks.nupp` — remaining.
- `src/nupp/tools/doc/annotationprose.nupp` — retained, dynamic registry. The annotation API indexes documentation by annotation name, including `!internal`. Protected by `moduleexportstest.annotationProseRetainsItsDynamicallyKeyedTable`.
- `src/nupp/tools/init.nupp` — retained, namespace table. Consumers of `require("nupp.tools")` receive the same empty table. Omitting the export returns a boolean. Protected by `moduleexportstest.namespaceMarkersRetainTheirTableIdentity`.
- `src/nupp/workers/init.nupp` — remaining.
- `src/simd.nupp` — remaining.
- `src/types/init.nupp` — remaining.
- `src/warn.nupp` — retained, true alias. The global and the module are the same debug logger function and share the warning controls. Protected by `warntest.checkedGlobalAndRequireShareOneFunction`.
