local testAssert = require("assert")
local T = require("nupp.compiler.types")
local generics = require("nupp.compiler.types.generics")
local interfaceimage = require("nupp.compiler.project.interfaceimage")
local interfacehash = require("nupp.compiler.project.interfacehash")
local reflection = require("nupp.compiler.reflection")
local stable = require("nupp.compiler.stable")

local HERE = require("helpers.paths").tests
local PROJECT_PATHS = {"/project/producer.nupp", "/project/consumer.nupp", "/project/sample.nupp"}

local function semantic(name, exported)
    return {
        interface = {
            type = T.shape({
                {name = "value", read = exported}
            }),
        },
        exports = {
            types = {Value = exported},
            typeDefs = {},
            values = {value = exported},
            valueDefs = {},
            comptimeFunctions = {},
            callGuarantees = {},
        },
        path = "/project/" .. name:gsub("%.", "/") .. ".nupp",
    }
end

local function encode(semantics, options)
    options = options or {}
    options.projectPaths = options.projectPaths or PROJECT_PATHS
    return interfaceimage.encode(semantics, options)
end

-- The key the project index gives the first module-visible record `name` in `path`.
local function indexKey(path, name)
    return path .. "\0" .. name .. "\0record\0module\0" .. "1"
end

local function indexed(name, path, kind)
    local nominal = T.nominal(name, kind or "record", indexKey(path, name))
    nominal.indexedPath = path
    nominal.fieldOrder = {}
    nominal.fieldDefs, nominal.writeFieldDefs = {}, {}
    nominal.staticFieldDefs, nominal.staticWriteFieldDefs = {}, {}

    return nominal
end

local function roundTrip(value)
    local image, encodeProblem = encode({sample = semantic("sample", value)})
    assert(image, encodeProblem)
    local decoded, decodeProblem = interfaceimage.decode(image)
    assert(decoded, decodeProblem)

    return decoded.sample.exports.types.Value, image
end

local M = {}

function M.roundTripsStructBitWidths()
    local packed = indexed("Packed", "/project/sample.nupp", "struct")
    packed.byname = {ready = T.boolean}
    packed.writeByname = {ready = T.boolean}
    packed.fieldOrder = {"ready"}
    packed.fieldDefs = {ready = {name = "ready", bitWidth = 1}}
    packed.writeFieldDefs = packed.fieldDefs
    local loaded = roundTrip(packed)
    testAssert.eq(loaded.fieldDefs.ready.bitWidth, 1, "stored bit width")
    testAssert.eq(loaded.writeFieldDefs.ready.bitWidth, 1, "writable bit width")
end

function M.vmLayoutsSupportUnionsAndRejectGenericStructs()
    local metadata = require("nupp.compiler.vm.metadata")
    local aggregate = indexed("Foreign", "/project/sample.nupp", "struct")
    aggregate.runtimeDeclarationKey = "sample\0runtime\0" .. "1"
    aggregate.byname = {value = T.int32}
    aggregate.fieldOrder = {"value"}
    aggregate.cdefKind = "union"
    local foreign = metadata.structLayout({resolvedType = aggregate}, "aarch64-apple-darwin")
    assert(foreign.supported and foreign.size == 4 and foreign.kind == "union")
    testAssert.eq(foreign.fields[1].offset, 0)
    aggregate.cdefKind = nil
    aggregate.typeParams = {T.typevar("Unused", "vm-layout:unused")}
    local generic = metadata.structLayout({resolvedType = aggregate}, "aarch64-apple-darwin")
    assert(not generic.supported and generic.size == nil)
    assert(generic.error:find("generic struct", 1, true))
end

-- A record's stored fields are its slots and the order its construction takes
-- them in. Its methods are members too, but neither: a decoded record that
-- counted them reflected a construction contract with a parameter for every
-- method, and a VM image lowered against it described a different record.
function M.storedFieldOrderLeavesMethodsOut()
    local command = indexed("Command", "/project/sample.nupp")
    command.byname = {verbose = T.boolean, run = T.func({}, {T.integer}), file = T.string,}
    command.writeByname = {verbose = T.boolean, run = T.func({}, {T.integer}), file = T.string}
    command.fieldOrder = {"verbose", "file"}
    local loaded = roundTrip(command)
    assert(
        table.concat(loaded.fieldOrder, ",") == "verbose,file",
        "decoded stored fields: " .. table.concat(loaded.fieldOrder, ",")
    )
    local checked = reflection.describe(command, "Command")
    local decoded = reflection.describe(loaded, "Command")
    local before = checked.types[checked.root].construction.params
    local after = decoded.types[decoded.root].construction.params
    assert(#before == 2 and #after == #before, "a method became a construction parameter")
end

function M.roundTripsDeferredFunctionThreadTypes()
    local body = T.typevar("F", "interface-image:thread-body")
    local deferred = roundTrip(T.threadOf(body))
    testAssert.eq(deferred.op, "threadOf", "deferred operation")
    testAssert.eq(deferred.subject.identity, body.identity, "function binder")
    local signature = T.func({T.number}, {T.string})
    local reduced, problem = generics.reduce(deferred, {[deferred.subject] = signature})
    testAssert.eq(problem, nil, "concrete function reduction")
    testAssert.eq(reduced, T.threadOf(signature), "the imported protocol is interned identically")
    testAssert.eq(roundTrip(reduced), reduced, "concrete protocol round trip")
    local _, invalid = generics.reduce(deferred, {[deferred.subject] = T.number})
    assert(invalid and invalid:find("function type", 1, true), "an imported constructor validates its argument")
end

function M.copyabilityIsPreservedAcrossInterfaceImages()
    local copyable = indexed("Copyable", "/project/sample.nupp", "interface")
    copyable.intrinsicCopyable = true
    local loaded = roundTrip(copyable)
    assert(loaded.intrinsicCopyable == true)
    local relations = require("nupp.compiler.types.relations")
    assert(relations.isA(T.string, loaded))
    assert(not relations.isA(T.borrowed(T.string), loaded))
end

-- One producer image may be restored into several independent environments.
local function selfBinderImage(name)
    local path = "/project/self-binder-" .. name .. ".nupp"
    local producer = indexed(name, path)
    local binder = T.typevar(name, path .. ":49:self:producer")
    producer.selfType, binder.bound = binder, producer
    local image, problem = encode({sample = semantic("sample", producer)})
    assert(image, problem)

    return image, producer, binder, path
end

function M.restoringASelfBinderBindsEachRecipientAndNeverItsProducer()
    local image, producer, binder, path = selfBinderImage("SelfRecipient")
    local first = indexed("SelfRecipient", path)
    local second = indexed("SelfRecipient", path)
    assert(first ~= second and first ~= producer and second ~= producer, "separate environments own their nominals")

    local function restore(recipient)
        local decoded, problem = interfaceimage.decode(image, {nominals = {[producer.declarationKey] = recipient}})
        assert(decoded, problem)

        return decoded
    end

    local decoded = restore(first)
    assert(binder.bound == producer, "restoring must not rebind the producer environment")
    assert(first.selfType ~= binder, "the recipient owns a separate self binder")
    assert(first.selfType.bound == first, "restored self binds the receiving nominal")
    assert(decoded.sample.exports.types.Value == first, "the exported edge uses the receiving nominal")

    local firstSelf = first.selfType
    restore(first)
    assert(first.selfType == firstSelf, "restoring into one recipient reuses its self binder")
    assert(firstSelf.bound == first, "the reused binder stays bound to its recipient")

    restore(second)
    assert(first.selfType == firstSelf and firstSelf.bound == first, "a later recipient leaves the first unchanged")
    assert(second.selfType ~= firstSelf and second.selfType.bound == second, "the second owns its self binder")
    assert(binder.bound == producer, "repeated restores leave the producer bound unchanged")
end

function M.restoringDuplicateSelfIdentitiesKeepsEachOwnerBound()
    local firstPath = "/project/duplicate-self-first.nupp"
    local secondPath = "/project/duplicate-self-second.nupp"
    local first = indexed("DuplicateFirst", firstPath)
    local second = indexed("DuplicateSecond", secondPath)
    local firstBinder = T.typevar("DuplicateFirst", firstPath .. ":49:self:producer")
    local secondBinder = T.typevar("DuplicateSecond", secondPath .. ":49:self:producer")
    first.selfType, firstBinder.bound = firstBinder, first
    second.selfType, secondBinder.bound = secondBinder, second
    local image, problem = encode({first = semantic("first", first), second = semantic("second", second)})
    assert(image, problem)
    local sharedIdentity = "/project/duplicate-self:49:self:unbound"
    local binders = 0
    for _, node in ipairs(image.descriptor.types) do
        if node.kind == "typevar"
            and (node.identity == firstBinder.identity or node.identity == secondBinder.identity)
        then
            node.identity = sharedIdentity
            binders = binders + 1
        end
    end
    assert(binders == 2, "the fixture gives two reciprocal self binders one raw identity")
    local json = require("serde.json")
    local before = json.encodevalue(image)
    local firstRecipient = indexed("DuplicateFirst", firstPath)
    local secondRecipient = indexed("DuplicateSecond", secondPath)
    local decoded
    decoded, problem = interfaceimage.decode(image, {
        nominals = {[first.declarationKey] = firstRecipient, [second.declarationKey] = secondRecipient,}
    })
    assert(decoded, problem)
    assert(
        firstRecipient.selfType ~= secondRecipient.selfType,
        "owners do not share an initially unbound interned binder"
    )
    assert(firstRecipient.selfType.bound == firstRecipient and secondRecipient.selfType.bound == secondRecipient)
    assert(firstBinder.bound == first and secondBinder.bound == second, "producer bounds remain unchanged")
    assert(json.encodevalue(image) == before, "decoding does not rewrite the serialized payload")
end

function M.roundTripsRecursiveNominalMetadata()
    local self = T.typevar("self", "interface-image:self")
    local element = T.typevar("Element", "interface-image:element")
    local node = indexed("Node", "/project/sample.nupp")
    node.selfType = self
    node.typeParams = {element}
    node.typeBounds = {T.any}
    node.paramKinds = {"type"}
    node.paramDefaults = {T.string}
    node.byname = {value = element, next = T.optional(node)}
    node.writeByname = {value = element, next = T.optional(node)}
    node.fieldOrder = {"value", "next"}
    node.fieldDefs = {
        value = {
            name = "value",
            annotations = {{name = "wire", arguments = {{name = "name", kind = "value", value = "payload"},}},},
        },
    }
    node.writeFieldDefs = {}
    node.staticFieldDefs = {}
    node.staticWriteFieldDefs = {}
    node.predicate = {op = "truthy", path = {"value"}}
    node.associatedRequirements = {{name = "Item", bound = T.string, selfBinder = self, definition = {name = "Item"}}}
    node.associatedAnswers = {
        Item = {type = T.string, selfBinder = self, kind = "default", definition = {name = "Item"}},
    }

    local got = roundTrip(node)
    assert(got ~= node, "the decoder allocated its own nominal declaration")
    testAssert.eq(got.declarationKey, node.declarationKey, "declaration identity")
    testAssert.eq(got.byname.next.members[2], got, "recursive edge")
    testAssert.eq(got.typeParams[1].identity, element.identity, "generic binder identity")
    testAssert.eq(got.paramDefaults[1], T.string, "nominal generic default")
    testAssert.eq(got.predicate.path[1], "value", "refinement predicate")
    testAssert.eq(got.associatedRequirements[1].bound, T.string, "associated bound")
    testAssert.eq(got.associatedRequirements[1].definition.name, "Item", "associated requirement definition")
    testAssert.eq(got.associatedAnswers.Item.type, T.string, "associated answer")
    testAssert.eq(got.associatedAnswers.Item.kind, "default", "associated provenance")
    testAssert.eq(got.associatedAnswers.Item.definition.name, "Item", "associated answer definition")
    testAssert.eq(got.fieldDefs.value.annotations[1].name, "wire", "field annotations")
end

function M.roundTripsCallableContractsAndOverloadProvenance()
    local cleanup = T.methodCleanup("close")
    local signature = T.func(
        {T.ptr(T.string)},
        {T.string},
        false,
        {"borrows"},
        {param = 1, type = T.ptr(T.string)},
        nil,
        nil,
        1,
        true,
        {1},
        {
            {
                kind = "affine",
                name = "output",
                cleanups = {cleanup},
                transferOnly = true,
                valueType = T.string,
                cIndex = 2,
                hasStatus = true,
                success = "zero",
                sourceParams = {1},
                returnIndex = 1,
            }
        },
        nil,
        false,
        nil,
        nil,
        nil,
        nil,
        nil,
        true,
        {"source"},
        {1},
        true,
        nil,
        nil,
        nil,
        false,
        {[1] = true},
        true,
        1
    )
    local api = indexed("Api", "/project/sample.nupp", "interface")
    api.byname = {read = signature}
    api.writeByname = {}
    api.staticByname = {}
    api.staticWriteByname = {}
    api.fieldOrder = {"read"}
    api.fieldDefs = {read = {name = "read"}}
    api.writeFieldDefs = {}
    api.staticFieldDefs = {}
    api.staticWriteFieldDefs = {}
    api.methodEntries = {
        read = {{signature = signature, member = 3, parameterKey = "source", definition = {name = "read"},}},
    }
    api.methodDispatchEntries = api.methodEntries
    api.staticEntries = {}
    api.overloadedMethods = {read = true}
    api.overloadedStatics = {}
    api.defaultEntries = {}

    local got = roundTrip(api)
    local fn = got.byname.read
    testAssert.eq(fn.paramNames[1], "source", "parameter name")
    testAssert.eq(fn.paramModes[1], "borrows", "parameter mode")
    testAssert.eq(fn.predicate.param, 1, "predicate parameter")
    testAssert.eq(fn.borrowsParam, 1, "borrow source")
    testAssert.eq(fn.borrowsSelf, true, "receiver borrow")
    testAssert.eq(fn.noYield, true, "suspension contract")
    testAssert.eq(fn.foreign, true, "foreign contract")
    testAssert.eq(fn.sendable, true, "sendability contract")
    testAssert.eq(fn.ffiOut[1].success, "zero", "foreign output success policy")
    testAssert.eq(fn.ffiOut[1].cleanups[1].name, "close", "foreign output cleanup")
    testAssert.eq(got.methodEntries.read[1].member, 3, "overload runtime member")
    testAssert.eq(got.methodEntries.read[1].definition.name, "read", "overload definition")
    testAssert.eq(got.overloadedMethods.read, true, "overload marker")
end

function M.roundTripsABorrowSharedByEveryFixedResult()
    local signature = T.funcWith(
        T.func({T.string}, {T.borrowed(T.string), T.borrowed(T.string)}, false, {
            "borrows"
        }),
        {
            borrowsParam = 1,
            borrowsResult = 0,
        }
    )
    local loaded = roundTrip(signature)
    testAssert.eq(loaded.borrowsParam, 1)
    testAssert.eq(loaded.borrowsResult, 0)
    local descriptor = reflection.describe(loaded, "SharedBorrow")
    testAssert.eq(descriptor.types[descriptor.root].borrowedResult, 0)
    local onlyFirst = T.funcWith(signature, {borrowsResult = 1})
    local relations = require("nupp.compiler.types.relations")
    assert(not relations.isA(loaded, onlyFirst), "an image erased the second result's lifetime")
    assert(not relations.isA(onlyFirst, loaded), "an image invented the second result's lifetime")
end

function M.referencesPreviouslyLoadedStructuralArenas()
    local origins, encodedArenas = {}, {}
    local shared = T.func(
        {T.string},
        {T.integer},
        false,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        {"text"}
    )
    local producer = assert(
        encode({producer = semantic("producer", shared)}, {
            origins = origins,
            arenas = encodedArenas
        })
    )
    local consumer = assert(
        encode({consumer = semantic("consumer", shared)}, {
            origins = origins,
            arenas = encodedArenas
        })
    )
    assert(producer.fingerprint ~= consumer.fingerprint, "each image names its own arena")
    local external = false
    for _, node in ipairs(consumer.descriptor.types) do
        external = external or node.kind == "external" and node.arena == producer.fingerprint
    end
    assert(external, "the consumer references the producer arena")

    local decodedArenas, decodedOrigins = {}, {}
    local first = assert(
        interfaceimage.decode(producer, {
            nominals = {},
            arenas = decodedArenas,
            origins = decodedOrigins
        })
    )
    local second = assert(
        interfaceimage.decode(consumer, {
            nominals = {},
            arenas = decodedArenas,
            origins = decodedOrigins
        })
    )
    testAssert.eq(second.consumer.exports.types.Value, first.producer.exports.types.Value, "mounted arena identity")

    local decoded, problem = interfaceimage.decode(consumer, {arenas = {}})
    testAssert.eq(decoded, nil, "missing arena")
    assert(problem:find("unavailable arena", 1, true), problem)
end

function M.roundTripsDefinitionsComptimeProgramsEffectsAndDiagnostics()
    local value = T.func(
        {T.string},
        {T.integer},
        false,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        {"text"}
    )
    local sample = semantic("sample", value)
    sample.exports.typeDefs.Value = {
        filename = "/project/sample.nupp",
        name = "Value",
        kind = "type",
        deprecated = {reason = "old", replacement = "Other"},
        exactCallExport = {module = "sample", member = "Value", identity = "sample.Value"},
    }
    sample.exports.valueDefs.value = {
        filename = "/project/sample.nupp",
        name = "value",
        kind = "value",
        comptimeOnly = true,
    }
    sample.exports.nominalEffectFingerprint = "effects"
    sample.exports.deriveInterfaceFingerprint = "derives"
    sample.exports.comptimeFunctionFingerprint = "comptime"
    sample.exports.callGuarantees = {
        value = {
            noYield = true,
            effects = {"io.read"},
            callableEffects = {summary = {raises = true, raisesBeyondBounds = false}, paramNames = {"view", "index"}},
            callableRelations = {
                version = 1,
                complete = true,
                accesses = {{view = 1, index = 2}},
                result = {view = 1, alternative = "non-nil"}
            },
            inlineBody = {
                version = 1,
                params = {{name = "value", type = "number"}},
                expression = {kind = "parameter", position = 1},
                size = 1
            },
            representation = {
                version = 1,
                parameters = {{position = 1, mode = "borrowed", stableCount = true, alias = "unknown"}}
            }
        }
    }
    sample.exports.comptimeFunctions.Make = {
        sealedTypeFunction = true,
        identity = "sample.Make",
        main = "return 1",
        serializedHelpers = {"helper"},
        signature = value,
        definition = {filename = "/project/sample.nupp", name = "Make", kind = "function"},
        bodyFingerprint = "body",
        deriveProvider = true,
        deriveInterface = T.shape({{name = "made", read = T.string}}),
        providerModule = "sample.provider",
        providerModuleLocal = "provider",
        runtimeHelpers = {"runtime.helper"},
    }
    sample.diags = {{code = "NUPP2001", msg = "fixture diagnostic"}}
    sample.source = "return sample"

    local image = assert(encode({sample = sample}))
    local decoded = assert(interfaceimage.decode(image)).sample
    local exports = decoded.exports
    testAssert.eq(exports.nominalEffectFingerprint, "effects", "nominal effect fingerprint")
    testAssert.eq(exports.deriveInterfaceFingerprint, "derives", "derive interface fingerprint")
    testAssert.eq(exports.comptimeFunctionFingerprint, "comptime", "comptime fingerprint")
    testAssert.eq(exports.callGuarantees.value.effects[1], "io.read", "call effects")
    testAssert.eq(exports.callGuarantees.value.callableEffects.summary.raisesBeyondBounds, false)
    testAssert.eq(exports.callGuarantees.value.callableRelations.accesses[1].index, 2)
    testAssert.eq(exports.callGuarantees.value.inlineBody.expression.position, 1)
    testAssert.eq(exports.callGuarantees.value.representation.parameters[1].mode, "borrowed")
    testAssert.eq(exports.typeDefs.Value.deprecated.replacement, "Other", "type definition metadata")
    testAssert.eq(exports.typeDefs.Value.exactCallExport.identity, "sample.Value", "exact call export")
    testAssert.eq(exports.valueDefs.value.comptimeOnly, true, "value definition metadata")
    testAssert.eq(exports.comptimeFunctions.Make.signature.tag, "func", "comptime signature")
    testAssert.eq(exports.comptimeFunctions.Make.deriveInterface.tag, "shape", "derive interface")
    testAssert.eq(exports.comptimeFunctions.Make.runtimeHelpers[1], "runtime.helper", "runtime helpers")
    testAssert.eq(decoded.diags[1].code, "NUPP2001", "diagnostics")
    testAssert.eq(decoded.source, "return sample", "source")
end

function M.rejectsUnknownSchemasAndMalformedGraphs()
    local image = select(2, roundTrip(T.string))
    local schema = image.schema
    image.schema = schema + 1
    local decoded, problem = interfaceimage.decode(image)
    testAssert.eq(decoded, nil, "unknown schema")
    assert(problem:find("malformed", 1, true), problem)
    image.schema = schema

    image.descriptor.types[#image.descriptor.types + 1] = {kind = "tuple", members = {#image.descriptor.types + 7}}
    decoded, problem = interfaceimage.decode(image)
    testAssert.eq(decoded, nil, "dangling edge")
    assert(problem:find("invalid type edge", 1, true), problem)
end

function M.referencesAnotherFilesIndexedDeclarationByKey()
    local producerPath = "/project/producer.nupp"
    local declared = indexed("Shared", producerPath)
    local image = assert(encode({consumer = semantic("consumer", declared)}))
    local external = false
    for _, node in ipairs(image.descriptor.types) do
        if node.nominal then
            assert(node.external, "an indexed declaration of another file is not described again")
            testAssert.eq(node.declarationKey, indexKey(producerPath, "Shared"), "declaration key")
            testAssert.eq(node.fields, nil, "an external declaration carries no members")
            external = true
        end
    end
    assert(external, "the image references the declaration")

    local decoded, problem = interfaceimage.decode(image, {nominals = {}})
    testAssert.eq(decoded, nil, "an unindexed reader")
    assert(problem:find("unavailable declaration", 1, true), problem)

    local own = indexed("Shared", producerPath)
    own.selfType = T.typevar("self", "interface-image:shared-self")
    local loaded = assert(interfaceimage.decode(image, {nominals = {[indexKey(producerPath, "Shared")] = own}}))
    testAssert.eq(loaded.consumer.exports.types.Value, own, "the reader's own declaration")

    -- The same declaration owned by the image is described in full.
    local owned = assert(encode({producer = semantic("producer", declared)}))
    for _, node in ipairs(owned.descriptor.types) do
        if node.nominal then
            assert(not node.external, "an image describes its own declarations")
        end
    end

    -- A worker can import the owner before its own index encounters the file.
    local receivedNominals = {}
    local received = assert(interfaceimage.decode(owned, {nominals = receivedNominals})).producer.exports.types.Value
    local parser = require("nupp.compiler.syntax.parser")
    local header = require("nupp.compiler.project.header")
    local env = require("nupp.compiler.project.env")
    local parsed = parser.parse("module producer\nexport record Shared end\n", producerPath)
    local index = env.buildProjectIndex({header.of(producerPath, "producer", parsed)}, receivedNominals)
    testAssert.eq(index.byPath[producerPath][1].type, received, "index uses the imported declaration")
    local reexported = assert(encode({consumer = semantic("consumer", received)}))
    for _, node in ipairs(reexported.descriptor.types) do
        if node.nominal then
            assert(node.external, "the indexed import needs only its declaration key")
        end
    end
end

-- A carried library declaration is described in full, because the writer owns no
-- file a reader indexes. A reader that declares the key itself uses its own and
-- leaves it as its own check made it, rather than allocating a copy under that key
-- for its later check of the library to meet.
function M.usesTheReadersOwnCarriedDeclaration()
    local key = "bytes\0" .. "120\0record"
    local library = T.nominal("Buffer", "record", key)
    library.fieldOrder = {"size"}
    library.fieldDefs, library.writeFieldDefs = {}, {}
    library.staticFieldDefs, library.staticWriteFieldDefs = {}, {}
    library.byname = {size = T.integer}
    local image = assert(encode({consumer = semantic("consumer", library)}))
    local described = false
    for _, node in ipairs(image.descriptor.types) do
        if node.nominal and node.declarationKey == key then
            assert(not node.external, "a carried declaration is not a project-index reference")
            described = true
        end
    end
    assert(described, "the image describes the carried declaration")

    local own = T.nominal("Buffer", "record", key)
    own.byname = {length = T.integer}
    local asked = {}
    local loaded = assert(
        interfaceimage.decode(image, {
            nominals = {},
            carried = function(wanted)
                asked[#asked + 1] = wanted
                if wanted == key then
                    return own
                end

                return nil
            end,
        })
    )
    testAssert.eq(loaded.consumer.exports.types.Value, own, "the reader's own declaration")
    testAssert.eq(own.byname.size, nil, "the image's members are not written over the reader's")
    testAssert.eq(own.byname.length, T.integer, "the reader's own members stay")
    assert(#asked > 0, "the reader was asked for the carried key")

    local decoded, problem = interfaceimage.decode(image, {
        nominals = {},
        carried = function(wanted)
            if wanted == key then
                return nil, "carried module bytes does not check"
            end
            return nil
        end,
    })
    testAssert.eq(decoded, nil, "a reader that cannot produce its own declaration")
    assert(problem:find("does not check", 1, true), problem)

    -- With no environment to ask, the image's description is all there is.
    local alone = assert(interfaceimage.decode(image, {nominals = {}}))
    local copy = alone.consumer.exports.types.Value
    assert(copy ~= own and copy ~= library, "a reader with no environment allocates the declaration")
    testAssert.eq(copy.byname.size, T.integer, "from the image's members")
end

function M.givesEveryNominalItsOwnIdWhateverItsKey()
    local first = T.nominal("Twin", "record", "/project/sample.nupp\0" .. "1\0record")
    local second = T.nominal("Twin", "record", "/project/sample.nupp\0" .. "1\0record")
    assert(first.id ~= second.id, "two nominals with one key share an id")
    testAssert.eq(first.declarationKey, second.declarationKey, "declaration key")
    testAssert.eq(T.nestedDeclarationKey(first, 12), first.declarationKey .. "\0nested\0" .. "12", "nested key")
    testAssert.eq(T.nestedDeclarationKey(T.nominal("Keyless", "record"), 12), nil, "keyless owner")
end

-- A method's `self: Box<T>` applies `Box` while the rest of it is still being
-- declared. Once the declaration is whole, the application has to be what one
-- made then is, as an application a restored declaration makes always is.
function M.anApplicationMadeWhileItsDeclarationIsOpenIsCompleted()
    local element = T.typevar("Element", "interface-image:open-element")
    local box = indexed("OpenBox", "/project/sample.nupp")
    box.typeParams = {element}
    box.paramKinds = {"type"}
    box.byname = {value = element}
    box.writeByname = {value = element}
    box.fieldOrder = {"value"}
    local early = generics.instantiate(box, {[element] = T.integer})
    box.byname.extra = element
    box.writeByname.extra = element
    box.fieldOrder = {"value", "extra"}
    box.privateFields = {extra = true}
    generics.completeDeclaration(box)
    testAssert.eq(early.byname.extra, T.integer, "a member declared after the application")
    testAssert.eq(early.privateFields and early.privateFields.extra, true, "a private field declared after it")
    testAssert.eq(table.concat(early.fieldOrder, ","), "value,extra", "the completed field order")
end

-- The reflected graph an image is built on leaves private members out; their
-- types travel beside it, so a reader that may read them, and the lowering
-- that lays out the record's slots, see what the declaring module's check saw.
function M.roundTripsPrivateMemberTypes()
    local counter = indexed("Counter", "/project/sample.nupp")
    counter.byname = {label = T.string, _count = T.integer}
    counter.writeByname = {label = T.string, _count = T.integer}
    counter.fieldOrder = {"label", "_count"}
    counter.fieldDefs = {label = {name = "label"}, _count = {name = "_count"}}
    counter.writeFieldDefs = counter.fieldDefs
    counter.privateFields = {_count = true}
    local loaded = roundTrip(counter)
    testAssert.eq(loaded.privateFields._count, true, "private marker")
    testAssert.eq(loaded.byname._count, T.integer, "private member read type")
    testAssert.eq(loaded.writeByname._count, T.integer, "private member write type")
end

-- A minimal record with one method, `read`, and one static, `of`.
local function withMethod(name, overloaded, declaration)
    local signature = T.func({T.string}, {T.string})
    local holder = indexed(name, "/project/sample.nupp")
    holder.byname = {read = signature}
    holder.writeByname = {}
    holder.staticByname = {of = signature}
    holder.staticWriteByname = {}
    holder.fieldOrder = {}
    holder.methodEntries = {
        read = {
            {
                signature = signature,
                member = 1,
                parameterKey = "text",
                definition = {name = "read"},
                declaration = declaration
            }
        },
    }
    holder.methodDispatchEntries = holder.methodEntries
    holder.staticEntries = {}
    holder.overloadedMethods = {read = overloaded}
    holder.overloadedStatics = {of = overloaded}
    holder.defaultEntries = {}

    return holder
end

-- A declaration keeps every method and static name it has seen, as false when
-- it has one body. A reader that took those for overloaded refused to read the
-- method as a field value, which a single body is.
function M.aSingleBodyNameStaysSingleAcrossAnImage()
    local loaded = roundTrip(withMethod("Single", false))
    testAssert.eq(loaded.overloadedMethods.read == true, false, "single-body method")
    testAssert.eq(loaded.overloadedStatics.of == true, false, "single-body static")
    local several = roundTrip(withMethod("Several", true))
    testAssert.eq(several.overloadedMethods.read, true, "overloaded method")
    testAssert.eq(several.overloadedStatics.of, true, "overloaded static")
    -- An application copies the marks, and copies false as false.
    local element = T.typevar("Element", "interface-image:single-element")
    local generic = withMethod("SingleBox", false)
    generic.typeParams = {element}
    generic.paramKinds = {"type"}
    local applied = generics.instantiate(generic, {[element] = T.integer})
    testAssert.eq(applied.overloadedMethods.read == true, false, "an application's single-body method")
    testAssert.eq(applied.overloadedStatics.of == true, false, "an application's single-body static")
end

-- An interface's method entry with a body is one its implementers inherit; the
-- body stays with its module, but the reader has to be told there is one.
function M.aMethodEntryKeepsThatItHasABody()
    local loaded = roundTrip(withMethod("Bodied", false, {kind = "functionDecl"}))
    assert(loaded.methodEntries.read[1].declaration ~= nil, "the entry lost its body")
    local bare = roundTrip(withMethod("Bare", false))
    testAssert.eq(bare.methodEntries.read[1].declaration, nil, "an entry without a body gained one")
end

-- `table.Array.destroy` is followed through the module each name in it is bound
-- to, so a restored definition has to keep the module its binding holds.
function M.aDefinitionKeepsTheModuleItsBindingHolds()
    local sample = semantic("sample", T.string)
    sample.exports.valueDefs = {value = {name = "value", requiredModule = "nupp.array"}}
    local decoded = assert(interfaceimage.decode(assert(encode({sample = sample}))))
    testAssert.eq(decoded.sample.exports.valueDefs.value.requiredModule, "nupp.array", "required module")
end

function M.decodesApplicationsThroughGenerics()
    local element = T.typevar("Element", "interface-image:box-element")
    local box = indexed("Box", "/project/sample.nupp")
    box.typeParams = {element}
    box.paramKinds = {"type"}
    box.byname = {value = element, next = nil}
    box.writeByname = {value = element}
    box.fieldOrder = {"value", "next"}
    local applied = generics.instantiate(box, {[element] = T.integer})
    -- A declaration that mentions an application of itself.
    box.byname.next = T.optional(applied)
    box.writeByname.next = T.optional(applied)
    applied = generics.instantiate(box, {[element] = T.integer})
    local sample = semantic("sample", applied)
    sample.exports.types.Box = box

    local image = assert(encode({sample = sample}))
    for _, node in ipairs(image.descriptor.types) do
        if node.instantiation then
            testAssert.eq(node.fields, nil, "an application is its declaration and arguments")
            testAssert.eq(node.declarationKey, nil, "an application has no declaration key")
        end
    end
    local exports = assert(interfaceimage.decode(image)).sample.exports
    local decodedBox = exports.types.Box
    local decodedApplied = exports.types.Value
    assert(decodedBox ~= box, "the reader allocated its own declaration")
    testAssert.eq(decodedApplied.origin, decodedBox, "application origin")
    testAssert.eq(decodedApplied.typeArgs[1], T.integer, "application argument")
    testAssert.eq(
        generics.instantiate(decodedBox, {
            [decodedBox.typeParams[1]] = T.integer
        }),
        decodedApplied,
        "the reader's own application is the decoded one"
    )
    testAssert.eq(decodedApplied.byname.value, T.integer, "members come from the declaration")
    local recursive = false
    for _, member in ipairs(decodedApplied.byname.next.members) do
        recursive = recursive or member == decodedApplied
    end
    assert(recursive, "recursive application")
end

function M.completesSharedRecursiveApplicationsInOneDecodeWalk()
    local count = 16
    local parameter = T.typevar("Element", "interface-image:refresh-batch")
    local declarations, open, concrete = {}, {}, {}
    for index = 1, count do
        local declaration = indexed("Batch" .. index, "/project/sample.nupp")
        declaration.typeParams, declaration.paramKinds = {parameter}, {"type"}
        declaration.fieldOrder = {"value", "next", "method"}
        declarations[index] = declaration
        open[index] = generics.reserveInstantiation(declaration, {[parameter] = parameter})
    end
    for index, declaration in ipairs(declarations) do
        declaration.byname = {
            value = parameter,
            next = open[index % count + 1],
            method = T.func({parameter}, {
                parameter
            }),
        }
        declaration.writeByname = {value = parameter, next = open[index % count + 1]}
    end
    for index, declaration in ipairs(declarations) do
        concrete[index] = generics.instantiate(declaration, {[parameter] = T.integer})
    end
    local sample = semantic("sample", concrete[1])
    for index, declaration in ipairs(declarations) do
        sample.exports.types["Declaration" .. index] = declaration
        sample.exports.types["Application" .. index] = concrete[index]
    end
    local image = assert(encode({sample = sample}))
    local instantiate, visits = generics.instantiate, 0
    generics.instantiate = function(declaration, bindings)
        visits = visits + 1
        assert(visits <= count * 8, "interface completion repeats overlapping generic walks")
        return instantiate(declaration, bindings)
    end
    local ok, decoded = pcall(interfaceimage.decode, image)
    generics.instantiate = instantiate
    assert(ok and decoded, tostring(decoded))
    local exports = decoded.sample.exports.types
    for index = 1, count do
        local application = exports["Application" .. index]
        testAssert.eq(application.byname.value, T.integer)
        testAssert.eq(application.byname.next, exports["Application" .. (index % count + 1)])
        testAssert.eq(application.byname.method.params[1], T.integer)
    end
    local declaration = exports.Declaration1
    declaration.byname.late = T.string
    local application = generics.instantiate(declaration, {[declaration.typeParams[1]] = T.integer})
    testAssert.eq(application, exports.Application1)
    testAssert.eq(application.byname.late, T.string, "post-batch changes remain visible")
end

function M.failedCompletionBatchesRestoreEnclosingRefreshScope()
    local parameter = T.typevar("Element", "interface-image:failed-batch")
    local first, nested = T.nominal("OuterBatch", "record"), T.nominal("InnerBatch", "record")
    first.typeParams, nested.typeParams = {parameter}, {parameter}
    first.byname.method = T.func({parameter}, {parameter})
    nested.byname.value = parameter
    local trigger, failure = T.nominal("BatchTrigger", "record"), T.nominal("BatchFailure", "record")
    local bindings = {[parameter] = T.integer}
    local instantiate, funcWith, outerRefreshes = generics.instantiate, T.funcWith, 0
    T.funcWith = function(fn, overrides)
        if fn == first.byname.method then
            outerRefreshes = outerRefreshes + 1
        end
        return funcWith(fn, overrides)
    end
    generics.instantiate = function(declaration, map)
        if declaration == failure then
            error("completion failure", 0)
        elseif declaration == trigger then
            local ok, problem = pcall(generics.completeInstantiations, {
                {origin = nested, map = bindings},
                {origin = failure, map = {}},
            })
            assert(not ok and tostring(problem):find("completion failure", 1, true))
            nested.byname.late = T.string
            local retried = generics.instantiate(nested, bindings)
            testAssert.eq(retried.byname.late, T.string, "failed nested visits must not leak")
        end

        return instantiate(declaration, map)
    end
    local ok, problem = pcall(generics.completeInstantiations, {
        {origin = first, map = bindings},
        {origin = trigger, map = {}},
        {origin = first, map = bindings},
        {origin = failure, map = {}},
    })
    generics.instantiate, T.funcWith = instantiate, funcWith
    assert(not ok and tostring(problem):find("completion failure", 1, true))
    testAssert.eq(outerRefreshes, 1, "nested failure restores the enclosing visited set")
    first.byname.afterFailure = T.boolean
    testAssert.eq(generics.instantiate(first, bindings).byname.afterFailure, T.boolean)
end

function M.loadsABinderWhoseBoundMentionsItself()
    local item = T.typevar("Item", "interface-image:self-bound")
    item.bound = T.shape({{name = "next", read = T.optional(item)}})
    local signature = T.func({item}, {item}, false, nil, nil, {item}, {item.bound})
    local got = roundTrip(signature)
    local binder = got.typeParams[1]
    testAssert.eq(binder.bound.tag, "shape", "self-referential bound")
end

function M.keepsDefaultsAfterAHole()
    local first = T.typevar("First", "interface-image:hole-first")
    local second = T.typevar("Second", "interface-image:hole-second")
    local pair = indexed("Pair", "/project/sample.nupp")
    pair.typeParams = {first, second}
    pair.paramKinds = {"type", "type"}
    pair.paramDefaults = {[2] = T.string}
    local got = roundTrip(pair)
    testAssert.eq(got.paramDefaults[1], nil, "parameter without a default")
    testAssert.eq(got.paramDefaults[2], T.string, "default after a hole")
end

function M.checkedConstDefaultsSurviveInterfaceTransport()
    local parser = require("nupp.compiler.syntax.parser")
    local check = require("helpers.fragment")
    local envMod = require("nupp.compiler.project.env")
    local env = envMod.new(HERE .. "/..", {cache = false})
    local path = "/project/producer.nupp"
    local parsed = parser.parse(
        [[
module producer
export type Label<T, const Layout: string = "pa\x63ked"> = Layout
export type Count<T, const N: integer = -3> = N
export type Flag<T, const Enabled: boolean = false> = Enabled
export record Box<T, const Layout: string = "packed">
    value: T
    layout: Layout
end
]],
        path
    )
    testAssert.eq(#parsed.errors, 0, "producer syntax")
    local diagnostics, moduleType, exports = check.check(parsed, path, env, {moduleName = "producer"})
    testAssert.eq(#diagnostics, 0, "producer diagnostics")
    local semantics = {producer = {interface = {type = moduleType}, exports = exports, path = path}}
    local image = assert(encode(semantics))
    local decoded = assert(interfaceimage.decode(image)).producer
    local resolve = env.resolveModuleExports
    env.resolveModuleExports = function(self, name)
        return name == "producer" and decoded.exports or resolve(self, name)
    end
    local consumer = parser.parse(
        [[
local producer = require("producer")
local function use(
    label: producer.Label<number>,
    count: producer.Count<number>,
    flag: producer.Flag<number>,
    box: producer.Box<number>
): ("packed", -3, false, "packed")
    return label, count, flag, box.layout
end
return use
]],
        "/project/consumer.nupp"
    )
    testAssert.eq(#consumer.errors, 0, "consumer syntax")
    local consumerDiagnostics = check.check(consumer, "/project/consumer.nupp", env)
    for _, diagnostic in ipairs(consumerDiagnostics) do
        assert(diagnostic.severity == "warning", diagnostic.code .. ": " .. diagnostic.msg)
    end
    image.schema = interfaceimage.SCHEMA - 1
    assert(interfaceimage.decode(image) == nil, "lossy older interface schema was accepted")
end

function M.inferredRetentionSurvivesWorkerInterfacesAndImportCalls()
    local parser = require("nupp.compiler.syntax.parser")
    local check = require("helpers.fragment")
    local escape = require("nupp.compiler.escapeeffects")
    local protocol = require("nupp.tools.build.parallelcheckprotocol")
    local env = require("nupp.compiler.project.env").new(HERE .. "/..", {cache = false, memoryOnly = true})

    local function checked(name, source)
        local filename = "/project/" .. name .. ".nupp"
        local parsed = parser.parse(source, filename)
        testAssert.eq(#parsed.errors, 0, "syntax errors")
        local diagnostics, moduleType, exports = check.check(parsed, filename, env, {moduleName = name})
        for _, diagnostic in ipairs(diagnostics) do
            assert(diagnostic.severity ~= "error", diagnostic.code .. ": " .. diagnostic.msg)
        end

        return {interface = {type = moduleType}, exports = exports, path = filename}
    end

    local producer = checked(
        "producer",
        [[
module producer
local type Cell = {n: integer}
local stored: Cell = {n = 7}
export const identity = |value: Cell| -> value
export function pair(value: Cell): (Cell, Cell)
    return {n = value.n}, stored
end
export const forward: @nosuspend function(@nosuspend function(): nil): nil = function(
    step: @nosuspend function(): nil
): nil
    @nosuspend do
        step()
    end
end
]]
    )
    local image = assert(encode({producer = producer}))
    local restored = assert(interfaceimage.decode(assert(protocol.decode(protocol.encode(image))))).producer
    local exported = restored.exports.callGuarantees.pair.callableEffects.summary
    assert(exported.escape.retains == 0 and exported.escape.returns[1] == 1)
    assert(not escape.resultMayBeRetained(exported, 1) and escape.resultMayBeRetained(exported, 2))
    local identity = restored.exports.callGuarantees.identity.callableEffects.summary
    assert(identity.escape.retains == 0 and identity.escape.returns[1] == 1)
    assert(not escape.resultMayBeRetained(identity, 1))
    assert(restored.exports.values.forward.noYield == true)
    assert(restored.exports.callGuarantees.forward == nil)
    local worker = require("nupp.compiler.project.incremental").new(HERE .. "/..", {cache = false, memoryOnly = true})
    worker.importModules({producer = restored})
    local consumerPath = HERE .. "/fixtures/retentionconsumer.nupp"
    worker.openDocument(
        consumerPath,
        [[
module retentionconsumer
local producer = require("producer")
local type Cell = {n: integer}
export function relay(value: Cell): (Cell, Cell)
    return producer.pair(value)
end
export function run(): nil
    @nosuspend do
        producer.forward(function(): nil end)
    end
end
]]
    )
    local consumer = worker.checkFile(consumerPath)
    for _, diagnostic in ipairs(consumer.diags) do
        assert(diagnostic.severity ~= "error", diagnostic.code .. ": " .. diagnostic.msg)
    end
    local imported = consumer.exports.callGuarantees.relay.callableEffects.summary
    assert(imported.escape.retains == 0 and imported.escape.returns[1] == 1)
    assert(not escape.resultMayBeRetained(imported, 1) and escape.resultMayBeRetained(imported, 2))
end

function M.refusesUnsupportedWrittenDefaults()
    local parser = require("nupp.compiler.syntax.parser")
    local check = require("helpers.fragment")
    local env = require("nupp.compiler.project.env").new(HERE .. "/..", {cache = false})
    local path = "/project/producer.nupp"
    local parsed = parser.parse("module producer\nexport type Pair<T, U = T> = U", path)
    testAssert.eq(#parsed.errors, 0, "producer syntax")
    local diagnostics, moduleType, exports = check.check(parsed, path, env, {moduleName = "producer"})
    testAssert.eq(#diagnostics, 0, "producer diagnostics")
    local image, problem = encode({producer = {interface = {type = moduleType}, exports = exports, path = path}})
    testAssert.eq(image, nil, "an unsupported default refuses the whole interface")
    assert(problem:find("unsupported generic default", 1, true), problem)
end

function M.keepsTransportStateOutOfThePublicDescriptor()
    local parser = require("nupp.compiler.syntax.parser")
    local check = require("helpers.fragment")
    local envMod = require("nupp.compiler.project.env")
    local env = envMod.new(HERE .. "/..")

    local function compile(source)
        local parsed = parser.parse(source, "model.nupp")
        testAssert.eq(#parsed.errors, 0, "syntax errors")
        local diagnostics = check.check(parsed, "model.nupp", env)
        testAssert.eq(#diagnostics, 0, "diagnostics")
        local stat = parsed.root.blocks[1].stats[1]
        while stat and stat.kind == "pragmaStmt" do
            stat = stat.stat
        end

        return assert(stat.hoistedType)
    end

    local source = [[
@derive(types.debug)
local record Model
    value: integer
end
]]
    local nominal = compile(source)
    local moved = compile("-- a comment above the record\n\n" .. source)
    local descriptor = reflection.describe(nominal, "Model")
    local text = stable(descriptor)
    assert(not text:find("declarationKey", 1, true), "transport state reached the public descriptor")
    assert(not text:find("privateFields", 1, true), "transport state reached the public descriptor")
    testAssert.eq(reflection.describe(moved, "Model").fingerprint, descriptor.fingerprint, "fingerprint after moving")
end

function M.vmMetadataLiteralsPreserveBinaryIdentity()
    local metadata = require("nupp.compiler.vm.metadata")
    for _, value in ipairs({"module\0runtime\0" .. "1", "\1" .. "23", "\255\0\"\\"}) do
        local literal = metadata.literal(value)
        testAssert.eq(assert(loadstring("return " .. literal.token.text))(), value)
    end
end

function M.fragmentRuntimeIdentitiesBelongToTheCheckedModule()
    local parser = require("nupp.compiler.syntax.parser")
    local check = require("helpers.fragment")
    local program = require("program")
    local env = require("nupp.compiler.project.env").new(HERE .. "/..")
    local source = [[
local struct Value
    x: int32
end
local original = Value(7)
local function read(): int32
    return original.x
end
local function matches(value: unknown): boolean
    return value is Value
end
return {value = original, read = read, matches = matches}
]]

    local function fresh(moduleName, text)
        local filename = moduleName .. ".nupp"
        local parsed = parser.parse(text or source, filename)
        testAssert.eq(#parsed.errors, 0, "fixture parses")
        local diagnostics = check.check(parsed, filename, env, {moduleName = moduleName})
        testAssert.eq(#diagnostics, 0, diagnostics[1] and diagnostics[1].code .. ": " .. diagnostics[1].msg)

        return parsed, parsed.root.blocks[1].stats[1].resolvedType
    end

    -- The chunk the checked tree lowers to, so a fact a recheck moved on the
    -- tree moves the bytes; compiling the source again would not see it.
    local function image(parsed)
        return program.checkedImage(parsed, "fragment_identity_a", "fragment_identity_a.nupp")
    end

    local first, nominalA = fresh("fragment_identity_a")
    local keyA = nominalA.runtimeDeclarationKey
    local imageA = image(first)
    testAssert.eq(#check.check(first, "fragment_identity_a.nupp", env, {moduleName = "fragment_identity_a"}), 0)
    testAssert.eq(image(first), imageA, "same-unit AST recheck is deterministic")
    local a = program.run(first, "fragment_identity_a")
    local second, nominalB = fresh("fragment_identity_b")
    assert(nominalA ~= nominalB, "independent units must not share checker-owned nominal facts")
    assert(keyA ~= nominalB.runtimeDeclarationKey, "identical source under two unit names must have distinct keys")
    testAssert.eq(nominalA.runtimeDeclarationKey, keyA, "checking another unit must not mutate the first nominal")
    local b = program.run(second, "fragment_identity_b")
    testAssert.eq(a.read(), 7, "old native values remain live after loading another unit")
    testAssert.eq(b.read(), 7)
    testAssert.eq(a.matches(a.value), true)
    testAssert.eq(a.matches(b.value), false, "matching layouts do not make independent nominal types identical")
    local repeated = fresh("fragment_identity_a")
    testAssert.eq(image(repeated), imageA, "fresh same-unit checking is deterministic")
end

-- An unannotated body's signature says `rets = {any}` over `(...any)`; a declared
-- `function(): (...any)` says `rets = {}` over the same pack. Whichever a process
-- made first used to answer for both, so a module's checked interface depended on
-- what was checked before it. Made in either order, each keeps its own.
function M.aSignatureDoesNotDependOnWhichSpellingWasMadeFirst()
    local tail = T.pack({}, {kind = "unknown", type = T.any})
    local orders = {
        {name = "unannotated first", "unannotated", "declared"},
        {name = "declared first", "declared", "unannotated"},
    }
    local seen = {}
    for index, order in ipairs(orders) do
        -- A parameter no other signature has, so each order interns afresh.
        local base = T.func({T.literal("interning-order-" .. index)}, {})
        local made = {}
        for _, which in ipairs(order) do
            made[which] = T.funcWith(base, {rets = which == "unannotated" and {T.any} or {}, retPack = tail})
        end
        seen[
            index
        ] = {
            unannotated = #made.unannotated.rets,
            declared = #made.declared.rets,
            unannotatedImage = #roundTrip(made.unannotated).rets,
            declaredImage = #roundTrip(made.declared).rets,
        }
    end
    for _, field in ipairs({"unannotated", "declared", "unannotatedImage", "declaredImage"}) do
        testAssert.eq(seen[1][field], seen[2][field], field .. " is the same in either order")
    end
    testAssert.eq(seen[1].unannotated, 1, "an unannotated body keeps its one any")
    testAssert.eq(seen[1].declared, 0, "a declared pack keeps no fixed result")
end

function M.selfContainedCallableInputsSurviveInterfaceImages()
    local relations = require("nupp.compiler.types.relations")
    local constrained = T.func({T.selfContained(T.string)}, {T.nil_}, false, {"takes"})
    local ordinary = T.func({T.string}, {T.nil_}, false, {"takes"})
    local loaded, image = roundTrip(constrained)
    testAssert.eq(loaded.params[1], T.selfContained(T.string))
    assert(not relations.isA(loaded, ordinary), "an imported function cannot forget its input requirement")
    assert(relations.isA(ordinary, loaded), "an ordinary consumer accepts every self-contained input")
    local encodedAgain = assert(encode({sample = semantic("sample", loaded)}))
    testAssert.eq(stable(encodedAgain.descriptor), stable(image.descriptor), "the cache codec preserves the contract")
    testAssert.eq(stable(encodedAgain.modules), stable(image.modules), "the module roots preserve the contract")
end

function M.selfContainedGenericAliasesSurviveInterfaceImages()
    local parameter = T.typevar("Element", "interface-image:self-contained")
    local alias = T.genericAlias("Independent", T.selfContained(parameter), {parameter}, {T.any}, nil, nil, {"type"})
    local loaded = roundTrip(alias)
    testAssert.eq(loaded.body.tag, "selfcontained")
    local applied = generics.materialize(loaded.body, {[loaded.typeParams[1]] = T.string})
    testAssert.eq(applied, T.selfContained(T.string), "substitution retains the imported requirement")
    local reduced, why = generics.reduce(applied, {})
    testAssert.eq(why, nil)
    testAssert.eq(reduced, T.selfContained(T.string), "normalization retains the imported requirement")
    local descriptor = reflection.describe(reduced)
    testAssert.eq(descriptor.kind, "selfcontained", "reflection retains the qualifier")
    testAssert.eq(
        descriptor.types[descriptor.types[descriptor.root].element].kind,
        "string",
        "reflection retains its payload"
    )
end

function M.selfContainedInputsSurviveNarrowingAndKeepTheirMethodIdentity()
    local narrowing = require("nupp.compiler.types.narrowing")
    local optional = T.selfContained(T.optional(T.string))
    testAssert.eq(T.union({T.selfContained(T.string), T.nil_}), optional, "nullable union contract")
    local truthy, falsy = narrowing.truthiness(optional)
    testAssert.eq(truthy, T.selfContained(T.string), "truthy contract")
    testAssert.eq(falsy, T.selfContained(T.nil_), "falsy contract")
    testAssert.eq(narrowing.subtract(optional, T.nil_), T.selfContained(T.string), "subtracted contract")
    local literal = T.literal("kept", T.string)
    local other = T.literal("removed", T.string)
    local finite = T.selfContained(T.union({literal, other}))
    testAssert.eq(narrowing.withoutMember(finite, other), T.selfContained(literal), "removed member contract")
    local methodslots = require("nupp.compiler.check.methodslots")
    local stringInput = T.func({T.selfContained(T.string)}, {T.nil_}, false, {"takes"})
    local numberInput = T.func({T.selfContained(T.number)}, {T.nil_}, false, {"takes"})
    assert(
        methodslots.parameters(stringInput) ~= methodslots.parameters(numberInput),
        "different self-contained payloads must not share an overload slot"
    )
end

function M.roundTripsGenericFunctionEqualities()
    local arg = T.typevar("S", "interface-test:source")
    local item = T.projection(arg, "Item")
    local original = T.funcWith(
        T.func({arg, item}, {
            item
        }),
        {
            typeParams = {arg},
            equalities = {{left = item, right = T.string}},
        }
    )
    local restored = roundTrip(original)
    testAssert.eq(T.tostring(restored.equalities[1].left), "S.Item")
    testAssert.eq(restored.equalities[1].left.of, restored.typeParams[1])
    testAssert.eq(restored.equalities[1].right, T.string)
    testAssert.eq(T.tostring(restored), T.tostring(original))
    testAssert.eq(interfacehash.typeText(restored), interfacehash.typeText(original))
    local changed = T.funcWith(original, {equalities = {{left = item, right = T.integer}}})
    assert(interfacehash.typeText(changed) ~= interfacehash.typeText(original))
end

return M
