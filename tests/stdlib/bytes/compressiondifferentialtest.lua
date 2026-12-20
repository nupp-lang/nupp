-- Differential compression coverage. Independent vectors, made by Node's
-- zlib rather than the provider under test (tests/fixtures/compression-codec/
-- README.md), run against the public facade, the native provider's step
-- contract, and the facade bound to each provider, at partial input and
-- output chunk sizes. Every subject and every chunking must reach the same
-- outcome: the same bytes, or the same class of failure.
local byteapi = require("bytes")
local contract = require("nupp.compression.contracts")
local span = require("bytes.span")
local state = require("helpers.providerstate")
local storage = require("nupp.runtime.storage")
local M = {}

local FIXTURES = "tests/fixtures/compression-codec/"
local FORMATS = {"gzip", "zlib", "deflate-raw"}
local MIB = 1048576

local function portableProvider()
    local portable = require("nupp.runtime.provider.portablecompression")
    local native = require("nupp.runtime.provider.nativecompression")
    return portable.withEncoders(native)
end

-- Providers held to this suite. A candidate, such as a portable or browser
-- provider, is added here and must pass every check before it is selected.
local PROVIDERS = {
    {
        name = "native",
        load = function()
            return require("nupp.runtime.provider.nativecompression")
        end,
    },
    {name = "portable decoder", load = portableProvider, decodesOnly = true,},
}

-- Input and output step sizes: single bytes, primes that land inside every
-- header and trailer field, and spans larger than a whole vector.
local CHUNKINGS = {{1, 1}, {1, 7}, {2, 3}, {3, 2}, {7, 1}, {61, 13}, {4093, 61}, {65536, 65536}}

local function read(name)
    local file = assert(io.open(FIXTURES .. name, "rb"))
    local bytes = file:read("*a")
    file:close()

    return bytes
end

local original = read("input.bin")

-- Each valid vector and the bytes it decodes to.
local function vectors()
    local result = {}
    for _, format in ipairs(FORMATS) do
        for _, kind in ipairs({"stored", "fixed", "dynamic", "flushed"}) do
            result[#result + 1] = {format = format, name = format .. "-" .. kind, expected = original}
        end
        result[#result + 1] = {format = format, name = format .. "-empty", expected = ""}
    end
    result[#result + 1] = {format = "gzip", name = "gzip-members", expected = original}
    result[#result + 1] = {format = "gzip", name = "gzip-header-fields", expected = original}
    for _, vector in ipairs(result) do
        vector.bytes = read(vector.name .. ".bin")
    end

    return result
end

local VECTORS = vectors()

local function flip(bytes, at)
    return bytes:sub(1, at - 1) .. string.char(bytes:byte(at) ~ 1) .. bytes:sub(at + 1)
end

-- Damaged streams and the outcome each must reach everywhere: truncation at
-- points inside the header, body and trailer; flipped trailer and header
-- check fields; bytes after a complete stream; and invalid block data.
local function failures()
    local result = {}

    local function add(format, name, bytes, outcome)
        result[#result + 1] = {format = format, name = name, bytes = bytes, outcome = outcome}
    end

    for _, format in ipairs(FORMATS) do
        local bytes = read(format .. "-dynamic.bin")
        for _, cut in ipairs({1, 2, 3, 9, 11, 600, #bytes - 4, #bytes - 1}) do
            add(format, format .. " cut at " .. cut, bytes:sub(1, cut), "truncated")
        end
        add(format, format .. " empty input", "", "truncated")
        add(format, format .. " invalid first byte", "\255" .. bytes:sub(2), "corrupt")
        add(format, format .. " trailing byte", bytes .. "\0", "trailing")
    end
    local gzip = read("gzip-dynamic.bin")
    add("gzip", "gzip crc32", flip(gzip, #gzip - 7), "corrupt")
    add("gzip", "gzip isize", flip(gzip, #gzip - 3), "corrupt")
    add("gzip", "gzip partial member header", gzip .. "\31", "trailing")
    add("gzip", "gzip header crc16", flip(read("gzip-header-fields.bin"), 25), "corrupt")
    local zlib = read("zlib-dynamic.bin")
    add("zlib", "zlib adler32", flip(zlib, #zlib), "corrupt")
    add("zlib", "zlib header check", flip(zlib, 2), "corrupt")
    add("deflate-raw", "deflate-raw reserved block type", "\7", "corrupt")

    return result
end

local FAILURES = failures()

-- The class of a facade failure, from the facade's own messages; anything
-- else is the provider rejecting the stream.
local function classify(reason)
    reason = tostring(reason)
    if reason:find("ended before its trailer", 1, true) then
        return "truncated"
    elseif reason:find("trailing bytes", 1, true) then
        return "trailing"
    elseif reason:find("exceeds max", 1, true) then
        return "limit"
    end

    return "corrupt"
end

local function writable(count)
    local buffer = storage.allocateBytes(count)
    return span.writecarray(buffer, count), buffer
end

-- A source that hands out at most `chunk` bytes per read, as a socket does.
local function chunkedSource(bytes, chunk)
    local whole = span.fromstring(bytes)
    local at = 1
    return {
        readspan = function(_, output)
            local count = math.min(chunk, output.count, #bytes - at + 1)
            if count > 0 then
                output:copyfrom(1, whole, at, count)
            end
            at = at + count

            return count
        end,
        close = function()
        end,
    }
end

-- A destination that accepts at most `chunk` bytes per write.
local function chunkedSink(chunk)
    local buffer = byteapi.Buffer.create()
    local inner = buffer:writer()
    local closed = false
    return {
        writespan = function(_, input)
            return inner:writespan(input:slice(1, math.min(chunk, input.count)))
        end,
        flush = function()
            return inner:flush()
        end,
        close = function()
            closed = true
        end,
    }, function()
        assert(closed, "the writer did not release its destination")
        local bytes = buffer:tostring()
        inner:close()
        buffer:close()

        return bytes
    end
end

-- Decodes through the facade's reader: a source chunked at `chunk` bytes,
-- `workspace` bytes of provider room, reads of `count` bytes.
local function facadeDecode(api, format, bytes, chunk, workspace, count, options)
    options = options or {}
    options.workspacebytes = workspace
    local reader = api.compress(format):reader(chunkedSource(bytes, chunk), options)
    local parts = {}
    while true do
        local part, reason = reader:read(count)
        if part == nil then
            reader:close()
            return nil, classify(reason)
        elseif part == "" then
            break
        end
        parts[#parts + 1] = part
    end
    reader:close()

    return table.concat(parts)
end

-- Decodes one whole value with the reader's transfer into a byte buffer.
-- Whole-value decompress is overloaded, which a Lua caller cannot select;
-- compressionnativeprovidertest holds it to the same vectors.
local function facadeWhole(api, format, bytes)
    local reader = api.compress(format):reader(chunkedSource(bytes, #bytes + 1), {workspacebytes = 65536})
    local buffer = byteapi.Buffer.create()
    local destination = buffer:writer()
    local total, reason = reader:transferto(destination)
    reader:close()
    destination:close()
    local decoded = buffer:tostring()
    buffer:close()
    if total == nil then
        return nil, classify(reason)
    end
    assert(total == #decoded, "transferto miscounted")

    return decoded
end

-- Decodes through a provider's step contract with input slices of `chunk`
-- bytes and output spans of `room` bytes, checking every step's progress.
local function providerDecode(provider, format, bytes, chunk, room, options)
    local decoder = provider.formats[format]:createdecoder(options)
    local whole = span.fromstring(bytes)
    local output, buffer = writable(room)
    local parts = {}
    local at = 1
    local outcome = nil
    for _ = 1, (#bytes + 1) * 4 + MIB do
        if at > #bytes then
            local written, status, reason = decoder:finishinput(output)
            if written == nil then
                assert(type(reason) == "string", "a failed step names its reason")
                outcome = classify(reason)
                break
            end
            assert(written >= 0 and written <= room, "finishinput wrote outside its span")
            assert(status ~= contract.needoutput or written == room, "needoutput left room over")
            parts[#parts + 1] = storage.string(buffer, written)
            if status == contract.finished then
                break
            elseif status == contract.needinput then
                outcome = "truncated"
                break
            end
        else
            local count = math.min(chunk, #bytes - at + 1)
            local consumed, written, status, reason = decoder:read(whole:slice(at, at + count - 1), output)
            if consumed == nil then
                assert(type(reason) == "string", "a failed step names its reason")
                outcome = classify(reason)
                break
            end
            assert(consumed >= 0 and consumed <= count, "read consumed outside its span")
            assert(written >= 0 and written <= room, "read wrote outside its span")
            assert(status ~= contract.needinput or consumed == count, "needinput left input over")
            assert(status ~= contract.needoutput or written == room, "needoutput left room over")
            parts[#parts + 1] = storage.string(buffer, written)
            at = at + consumed
            if status == contract.finished then
                if at <= #bytes then
                    outcome = "trailing"
                end
                break
            end
            assert(consumed > 0 or written > 0, "read made no progress")
        end
    end
    decoder:close()
    if outcome ~= nil then
        return nil, outcome
    end

    return table.concat(parts)
end

local function same(subject, label, expected, outcome, actual, actualOutcome)
    assert(
        actual == expected and actualOutcome == outcome,
        (
            "%s %s: want %s, got %s"
        ):format(
            subject,
            label,
            outcome or (#expected .. " bytes"),
            actualOutcome or (actual and #actual .. " bytes" or "nothing")
        )
    )
end

-- Every facade the suite holds: the public one, and one bound to each
-- provider through the target catalog.
local bound = nil

local function facades()
    if bound == nil then
        bound = {{name = "facade", api = byteapi}}
        for _, provider in ipairs(PROVIDERS) do
            local load = state.family("compression", {provider.load})
            bound[
                #bound + 1
            ] = {name = "facade over " .. provider.name, api = load("bytes"), decodesOnly = provider.decodesOnly}
        end
    end

    return bound
end

function M.validVectorsDecodeAtEveryChunking()
    for _, vector in ipairs(VECTORS) do
        for _, facade in ipairs(facades()) do
            same(facade.name, vector.name, vector.expected, nil, facadeWhole(facade.api, vector.format, vector.bytes))
            for _, sizes in ipairs(CHUNKINGS) do
                local label = ("%s at %d/%d"):format(vector.name, sizes[1], sizes[2])
                local decoded, outcome = facadeDecode(facade.api, vector.format, vector.bytes, sizes[1], sizes[2], 5)
                same(facade.name, label, vector.expected, nil, decoded, outcome)
            end
        end
        for _, provider in ipairs(PROVIDERS) do
            local implementation = provider.load()
            for _, sizes in ipairs(CHUNKINGS) do
                local label = ("%s at %d/%d"):format(vector.name, sizes[1], sizes[2])
                local decoded, outcome = providerDecode(implementation, vector.format, vector.bytes, sizes[1], sizes[2])
                same(provider.name, label, vector.expected, nil, decoded, outcome)
            end
        end
    end
end

function M.damagedStreamsFailTheSameWayAtEveryChunking()
    for _, case in ipairs(FAILURES) do
        for _, facade in ipairs(facades()) do
            same(facade.name, case.name, nil, case.outcome, facadeWhole(facade.api, case.format, case.bytes))
            for _, sizes in ipairs(CHUNKINGS) do
                local label = ("%s at %d/%d"):format(case.name, sizes[1], sizes[2])
                local decoded, outcome = facadeDecode(facade.api, case.format, case.bytes, sizes[1], sizes[2], 3)
                same(facade.name, label, nil, case.outcome, decoded, outcome)
            end
        end
        for _, provider in ipairs(PROVIDERS) do
            local implementation = provider.load()
            for _, sizes in ipairs(CHUNKINGS) do
                local label = ("%s at %d/%d"):format(case.name, sizes[1], sizes[2])
                local decoded, outcome = providerDecode(implementation, case.format, case.bytes, sizes[1], sizes[2])
                same(provider.name, label, nil, case.outcome, decoded, outcome)
            end
        end
    end
end

function M.gzipMembersAreOptional()
    local bytes = read("gzip-members.bin")
    local options = {gzip = {concatenatedmembers = false}}
    for _, facade in ipairs(facades()) do
        same(facade.name, "members", original, nil, facadeWhole(facade.api, "gzip", bytes))
        local decoded, outcome = facadeDecode(facade.api, "gzip", bytes, 65536, 65536, 65536, options)
        same(facade.name, "single member", nil, "trailing", decoded, outcome)
        for _, sizes in ipairs(CHUNKINGS) do
            local decoded, outcome = facadeDecode(facade.api, "gzip", bytes, sizes[1], sizes[2], 7, {
                gzip = {concatenatedmembers = false},
            })
            same(facade.name, "single member at " .. sizes[1], nil, "trailing", decoded, outcome)
        end
    end
    for _, provider in ipairs(PROVIDERS) do
        local implementation = provider.load()
        for _, sizes in ipairs(CHUNKINGS) do
            local decoded, outcome = providerDecode(implementation, "gzip", bytes, sizes[1], sizes[2], {
                concatenatedmembers = false,
            })
            same(provider.name, "single member at " .. sizes[1], nil, "trailing", decoded, outcome)
        end
    end
end

-- The mixed input and zeros exceed the facade's initial ratio allowance
-- while reaching each limit partway through a step.
function M.outputLimitsHoldAtEveryChunking()
    local expected = original .. string.rep("\0", 65536 - #original)
    for _, format in ipairs(FORMATS) do
        local bytes = read(format .. "-limits.bin")
        -- The ratio allowance is 1 KiB of input, and each vector is larger,
        -- so the whole stream's ratio sits between the two bounds checked.
        assert(#bytes > 1024, "the fixture does not exceed the ratio allowance")
        local ratio = #expected / #bytes
        for _, facade in ipairs(facades()) do
            for _, sizes in ipairs({{7, 61}, {61, 4093}, {4093, 65536}, {65536, 65536}}) do
                local label = ("%s expansion limits at %d/%d"):format(format, sizes[1], sizes[2])

                local function decode(options)
                    return facadeDecode(facade.api, format, bytes, sizes[1], sizes[2], 65536, options)
                end

                same(facade.name, label, expected, nil, decode({maxoutputbytes = #expected}))
                same(facade.name, label, nil, "limit", decode({maxoutputbytes = #expected - 1}))
                same(facade.name, label, expected, nil, decode({maxexpansionratio = ratio * 2}))
                same(facade.name, label, nil, "limit", decode({maxexpansionratio = ratio / 2}))
                same(facade.name, label, expected, nil, decode({unbounded = true}))
            end
        end
    end
end

-- Node's fixtures end with checks over the original bytes that any encoder
-- must reproduce: CRC-32 and size for gzip, Adler-32 for zlib.
local function trailer(format, bytes)
    if format == "gzip" then
        return bytes:sub(-8)
    elseif format == "zlib" then
        return bytes:sub(-4)
    end

    return ""
end

local function facadeEncode(api, format, input, chunk, workspace, level, flushAt)
    local key = format == "deflate-raw" and "deflateraw" or format
    local sink, collect = chunkedSink(chunk)
    local writer = api.compress(format):writer(sink, {workspacebytes = workspace, [key] = {level = level}})
    local at = 1
    while at <= #input do
        local last = math.min(#input, at + chunk - 1)
        assert(writer:write(input:sub(at, last)))
        if flushAt ~= nil and at <= flushAt and last >= flushAt then
            assert(writer:flush())
        end
        at = last + 1
    end
    assert(writer:finish())

    return collect()
end

local function providerEncode(provider, format, input, chunk, room, level, flushAt)
    local encoder = provider.formats[format]:createencoder({level = level})
    local whole = span.fromstring(input)
    local output, buffer = writable(room)
    local parts = {}

    local function drain(step)
        for _ = 1, MIB do
            local written, status, reason = step(output)
            assert(written ~= nil, reason)
            assert(written >= 0 and written <= room, "step wrote outside its span")
            assert(status ~= contract.needoutput or written == room, "needoutput left room over")
            parts[#parts + 1] = storage.string(buffer, written)
            if status ~= contract.needoutput then
                return status
            end
        end
        error("encoder step did not finish")
    end

    local at = 1
    while at <= #input do
        local count = math.min(chunk, #input - at + 1)
        local piece = whole:slice(at, at + count - 1)
        local taken = 0
        while taken < count do
            local consumed, written, status, reason = encoder:write(piece:slice(taken + 1, count), output)
            assert(consumed ~= nil, reason)
            assert(consumed >= 0 and consumed <= count - taken, "write consumed outside its span")
            assert(status ~= contract.needinput or consumed == count - taken, "needinput left input over")
            parts[#parts + 1] = storage.string(buffer, written)
            taken = taken + consumed
        end
        if flushAt ~= nil and at <= flushAt and at + count > flushAt then
            assert(
                drain(function(span)
                    return encoder:flush(span)
                end) == contract.needinput,
                "flush did not complete"
            )
        end
        at = at + count
    end
    assert(
        drain(function(span)
            return encoder:finish(span)
        end) == contract.finished,
        "finish did not complete"
    )
    encoder:close()

    return table.concat(parts)
end

function M.encodedStreamsMatchIndependentChecksAtEveryChunking()
    for _, format in ipairs(FORMATS) do
        for _, input in ipairs({original, ""}) do
            local reference = read(format .. (input == "" and "-empty" or "-dynamic") .. ".bin")
            for _, sizes in ipairs(CHUNKINGS) do
                for _, level in ipairs({0, 9}) do
                    local label = ("%s level %d at %d/%d"):format(format, level, sizes[1], sizes[2])
                    local flushAt = #input > 0 and 1000 or nil
                    local encoded = {}
                    for _, facade in ipairs(facades()) do
                        if not facade.decodesOnly then
                            local bytes = facadeEncode(facade.api, format, input, sizes[1], sizes[2], level, flushAt)
                            encoded[#encoded + 1] = {facade.name, bytes}
                        end
                    end
                    for _, provider in ipairs(PROVIDERS) do
                        if not provider.decodesOnly then
                            local bytes = providerEncode(
                                provider.load(),
                                format,
                                input,
                                sizes[1],
                                sizes[2],
                                level,
                                flushAt
                            )
                            encoded[#encoded + 1] = {provider.name, bytes}
                        end
                    end
                    for _, result in ipairs(encoded) do
                        local bytes = result[2]
                        assert(format ~= "gzip" or bytes:sub(1, 3) == "\31\139\8", result[1] .. " " .. label)
                        assert(trailer(format, bytes) == trailer(format, reference), result[1] .. " " .. label)
                        same(result[1], label, input, nil, facadeWhole(byteapi, format, bytes))
                        for _, facade in ipairs(facades()) do
                            if facade.decodesOnly then
                                same(facade.name, label, input, nil, facadeWhole(facade.api, format, bytes))
                            end
                        end
                    end
                end
            end
        end
    end
end

function M.portableMatchesSurviveTheHistoryWindowWrap()
    local parts, bits = {}, 0x9e3779b9
    for i = 1, 20480 do
        bits = (bits ~ (bits << 13)) & 0xffffffff
        bits = (bits ~ (bits >> 17)) & 0xffffffff
        bits = (bits ~ (bits << 5)) & 0xffffffff
        parts[i] = string.char(bits & 255)
    end
    local block = table.concat(parts)
    local plain = block:rep(3)
    local format = "deflate-raw"
    local encoded = facadeEncode(byteapi, format, plain, #plain, 65536, 6, nil)
    assert(#encoded < #block + 2048, "the encoder did not find the distant matches")
    local decoded, outcome = providerDecode(portableProvider(), format, encoded, 997, 1223)
    same("portable decoder", "repeating blocks across the history wrap", plain, nil, decoded, outcome)
end

-- Closing an unfinished stream releases it without a trailer. The facade's
-- writer reports the abort; every state refuses use after close.
function M.abortReleasesUnfinishedStreams()
    for _, facade in ipairs(facades()) do
        for _, format in ipairs(FORMATS) do
            local sink, collect = chunkedSink(3)
            local writer = facade.api.compress(format):writer(sink, {workspacebytes = 7})
            assert(writer:write(original))
            local ok, problem = pcall(writer.close, writer)
            assert(not ok and tostring(problem):find("closed without finish", 1, true), tostring(problem))
            collect()

            local bytes = read(format .. "-dynamic.bin")
            local reader = facade.api.compress(format):reader(chunkedSource(bytes, 5), {workspacebytes = 11})
            assert(#assert(reader:read(17)) > 0)
            reader:close()
        end
    end
    for _, provider in ipairs(PROVIDERS) do
        local implementation = provider.load()
        for _, format in ipairs(FORMATS) do
            local output = writable(13)
            local encoder = implementation.formats[format]:createencoder({level = 6})
            assert(encoder:write(span.fromstring(original), output))
            encoder:close()
            assert(not pcall(encoder.finish, encoder, output), provider.name .. " finished a closed encoder")

            local bytes = span.fromstring(read(format .. "-dynamic.bin"))
            local decoder = implementation.formats[format]:createdecoder()
            assert(decoder:read(bytes:slice(1, 50), output))
            decoder:close()
            assert(not pcall(decoder.read, decoder, bytes, output), provider.name .. " read a closed decoder")
        end
    end
end

return M
