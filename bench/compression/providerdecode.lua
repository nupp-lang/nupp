-- Drives the same compression step contract for both providers. The benchmark
-- checks the resulting bytes before timing the whole-value or chunked path.
local span = require("bytes.span")
local contract = require("nupp.compression.contracts")
local storage = require("nupp.runtime.storage")
local native = require("nupp.runtime.provider.nativecompression")
local portable = require("nupp.runtime.provider.portablecompression")
local M = {}

function M.decode(provider, name, input, chunk)
    local decoder = provider == "portable" and portable.decoder(name) or native.formats[name]:createdecoder()
    local source = span.fromstring(input)
    local room = chunk == 0 and 65536 or chunk
    local buffer = storage.allocateBytes(room)
    local output = span.writecarray(buffer, room)
    local parts = {}
    local at = 1
    local edge = chunk == 0 and #input or math.min(chunk, #input)
    local status
    repeat
        local written
        if at > #input then
            local why
            written, status, why = decoder:finishinput(output)
            assert(written ~= nil, why)
            assert(status ~= contract.needinput, "compressed input ended before the trailer")
        else
            local consumed, why
            consumed, written, status, why = decoder:read(source:slice(at, edge), output)
            assert(consumed ~= nil, why)
            assert(consumed > 0 or written > 0, "decoder made no progress")
            at = at + consumed
            if at > edge then
                edge = math.min(at + chunk - 1, #input)
            end
        end
        if written > 0 then
            parts[#parts + 1] = storage.string(buffer, written)
        end
    until status == contract.finished
    decoder:close()
    assert(at == #input + 1, "compressed stream has trailing bytes")

    return table.concat(parts)
end

return M
