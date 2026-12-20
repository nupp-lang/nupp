local state = require("helpers.providerstate")
local io2 = require("io")
local M = {}

local NEED_INPUT = 1
local NEED_OUTPUT = 2
local FINISHED = 3

local function provider(name, decoder, priority)
    return {
        priority = priority,
        formats = {
            [name] = {
                name = name,
                createencoder = function()
                    error("encoder is not used")
                end,
                createdecoder = decoder,
            },
        },
    }
end

local function decoder(finishInput)
    return function()
        return {
            read = function(_, input)
                return input.count, 0, NEED_INPUT
            end,
            finishinput = finishInput,
            close = function()
            end,
        }
    end
end

function M.compressionNamesUseCanonicalKeysOnly()
    local contract = require("nupp.compression.contracts")
    assert(contract.needinput == NEED_INPUT and contract.needoutput == NEED_OUTPUT and contract.finished == FINISHED)
    assert(contract.NEED_INPUT == nil and contract.NEED_OUTPUT == nil and contract.FINISHED == nil)
    local load = state.family("compression", {})
    local format = load("bytes").compress("gzip")
    assert(type(format.reader) == "function" and format.newReader == nil)
    assert(type(format.writer) == "function" and format.newWriter == nil)
    local native = require("nupp.runtime.provider.nativecompression")
    local implementation = native.formats.gzip
    assert(type(implementation.createencoder) == "function" and implementation.createEncoder == nil)
    assert(type(implementation.createdecoder) == "function" and implementation.createDecoder == nil)
    local decoder = implementation:createdecoder()
    assert(type(decoder.finishinput) == "function" and decoder.finishInput == nil)
    decoder:close()
end

function M.decoderEofCanFillMoreThanOneOutputSpan()
    local calls = 0
    local load = state.family("compression", {
        provider(
            "fixture",
            decoder(function()
                calls = calls + 1
                if calls == 1 then
                    return 1, NEED_OUTPUT
                end

                return 0, FINISHED
            end)
        ),
    })
    local reader = load("bytes").compress("fixture"):reader(io2.Reader.of("input"), {
        workspacebytes = 1,
        unbounded = true
    })
    assert(#assert(reader:read(1)) == 1)
    assert(reader:read(1) == "")
    reader:close()
    assert(calls == 2)
end

function M.rejectsInvalidProviderAndSourceProgress()
    for _, finishInput in ipairs({
        function()
            return 2, FINISHED
        end,
        function()
            return 1, 99
        end,
    }) do
        local load = state.family("compression", {provider("fixture", decoder(finishInput))})
        local reader = load("bytes").compress("fixture"):reader(io2.Reader.of("input"), {
            workspacebytes = 1,
            unbounded = true
        })
        local bytes, reason = reader:read(1)
        assert(bytes == nil and reason:find("invalid progress", 1, true), tostring(reason))
        reader:close()
    end

    local load = state.family("compression", {
        provider(
            "fixture",
            decoder(function()
                return 0, FINISHED
            end)
        )
    })
    local source = {
        readspan = function(_, output)
            return output.count + 1
        end,
        close = function()
        end,
    }
    local reader = load("bytes").compress("fixture"):reader(source, {workspacebytes = 1, unbounded = true})
    local bytes, reason = reader:read(1)
    assert(bytes == nil and reason:find("source reader", 1, true), tostring(reason))
    reader:close()
end

function M.rejectsMalformedUntypedOptions()
    local load = state.family("compression", {
        provider(
            "fixture",
            decoder(function()
                return 0, FINISHED
            end)
        )
    })
    local format = load("bytes").compress("fixture")

    local function rejects(options, expected)
        local source = io2.Reader.of("")
        local ok, problem = pcall(format.reader, format, source, options)
        if ok then
            problem:close()
        else
            source:close()
        end
        assert(not ok and tostring(problem):find(expected, 1, true), tostring(problem))
    end

    rejects(false, "reader options must be a table")
    rejects({unbounded = "yes"}, "unbounded must be a boolean")
    rejects({maxexpansionratio = "1"}, "maxexpansionratio must be positive and finite")

    local destination = require("bytes").Buffer.create()
    local sink = destination:writer()
    local ok, problem = pcall(format.writer, format, sink, false)
    if ok then
        problem:close()
    else
        sink:close()
    end
    destination:close()
    assert(not ok and tostring(problem):find("writer options must be a table", 1, true), tostring(problem))
end

function M.cleanupContinuesAfterProviderReleaseFailure()
    local released = {encoder = 0, decoder = 0, destination = 0, source = 0}
    local decoderFailure = true
    local fixture = {
        formats = {
            fixture = {
                name = "fixture",
                createencoder = function()
                    return {
                        finish = function()
                            return 0, FINISHED
                        end,
                        close = function()
                            released.encoder = released.encoder + 1
                            error("encoder release failed")
                        end,
                    }
                end,
                createdecoder = function()
                    return {
                        read = function(_, input)
                            return input.count, 0, NEED_INPUT
                        end,
                        finishinput = function()
                            return 0, FINISHED
                        end,
                        close = function()
                            released.decoder = released.decoder + 1
                            if decoderFailure then
                                error("decoder release failed")
                            end
                        end,
                    }
                end,
            },
        },
    }
    local format = state.family("compression", {fixture})("bytes").compress("fixture")
    local destination = {
        flush = function()
            return true
        end,
        close = function()
            released.destination = released.destination + 1
        end,
    }
    local writer = format:writer(destination, {workspacebytes = 1})
    local ok, problem = pcall(writer.finish, writer)
    assert(not ok and tostring(problem):find("encoder release failed", 1, true), tostring(problem))
    assert(released.encoder == 1 and released.destination == 1)

    local function input(failure)
        return {
            readspan = function()
                return 0
            end,
            close = function()
                released.source = released.source + 1
                if failure then
                    error("source release failed")
                end
            end,
        }
    end

    local function closeReader(failure)
        local reader = format:reader(input(failure), {workspacebytes = 1, unbounded = true})
        return pcall(reader.close, reader)
    end

    ok, problem = closeReader(false)
    assert(not ok and tostring(problem):find("decoder release failed", 1, true), tostring(problem))
    assert(released.decoder == 1 and released.source == 1)

    ok, problem = closeReader(true)
    assert(
        not ok and tostring(problem):find("decoder release failed (suppressed 1 cleanup failure)", 1, true),
        tostring(problem)
    )
    assert(released.decoder == 2 and released.source == 2)

    decoderFailure = false
    ok, problem = closeReader(true)
    assert(not ok and tostring(problem):find("source release failed", 1, true), tostring(problem))
    assert(not tostring(problem):find("suppressed", 1, true), tostring(problem))
    assert(released.decoder == 3 and released.source == 3)

    ok, problem = closeReader(false)
    assert(ok, tostring(problem))
    assert(released.decoder == 4 and released.source == 4)
end

function M.zstdIsAvailableOnlyOnTargetsWithNativeCompression()
    local native = state.family("compression")
    local codec = native("bytes").compress("zstd")
    assert(codec.name == "zstd" and type(codec.reader) == "function" and type(codec.writer) == "function")

    local load = state.instance({["nupp.compression"] = true}, {["nupp.runtime.target"] = {host = "browser"}}, {
        ["nupp.runtime.provider.nativecompression"] = function()
            error("loaded a native provider")
        end
    })
    local facade = load("nupp.compression")
    assert(#facade.formats() == 0)
    local ok, reason = pcall(facade.compress, "zstd")
    assert(not ok and tostring(reason):find("no implementation is available", 1, true), tostring(reason))
end

function M.targetBindingRetainsCatalogWithoutDiscovery()
    local load, counts = state.family("compression")
    local api = load("bytes")
    assert(counts.resolutions == 0, "loading bytes does not initialize compression")
    assert(api.compression == nil and api.compressionformats == nil, "retired factories have no aliases")
    local names = api.formats("compression")
    assert(table.concat(names, ",") == "deflate-raw,gzip,zlib,zstd")
    names[1] = "changed"
    assert(api.formats("compression")[1] == "deflate-raw", "format listings are independent copies")
    assert(counts.resolutions == 0, "listing formats does not load native compression")
    assert(api.compress("gzip"))
    assert(api.compress("zlib"))
    assert(api.compress("deflate-raw"))
    assert(load("bytes") == api)
    assert(counts.resolutions == 1, "builtin implementation initializes once")
end

return M
