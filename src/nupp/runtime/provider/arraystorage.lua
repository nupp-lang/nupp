-- Managed arrays retain storage owners instead of native malloc pointers.
local _DYNAMIC_REQUIRES = "@requires-dynamically nupp.runtime.storage, nupp.runtime.provider.heapstorage"
local storageModule = table.concat({"nupp", "runtime", "storage"}, ".")
local physical = require(storageModule)
local heapModule = table.concat({"nupp", "runtime", "provider", "heapstorage"}, ".")
local heap = require(heapModule)
local M = {}
local MAX_EXACT_INTEGER = 9007199254740991

local function countOf(count)
    assert(
        type(count) == "number" and count >= 0 and count % 1 == 0 and count <= MAX_EXACT_INTEGER,
        "nupp: array count must be a non-negative integer"
    )

    return count
end

function M.allocatebytes(count, alignment)
    return heap.allocalignedbytes(countOf(count), alignment)
end

function M.freebytes(_owner)
    -- Managed backing is released after the last reference is cleared.
end

function M.finalizer(close)
    return setmetatable({}, {__gc = close})
end

-- A struct instance with no fields by name (the native core's bytes) is
-- written through its descriptor's `writefield`.
function M.row(element, layout, columns, index)
    local value = element()
    local write = type(element) == "table" and rawget(element, "writefield") or nil
    for ordinal, field in ipairs(layout.fields) do
        if write then
            write(element, value, field.name, columns[ordinal][index])
        else
            value[field.name] = columns[ordinal][index]
        end
    end

    return value
end

function M.copyelements(destination, source, count)
    countOf(count)
    if count == 0 then
        return
    end
    local descriptor = physical.descriptor(source)
    local element = descriptor.element or descriptor
    local width = physical.sizeOf(element)
    assert(width > 0 and count <= MAX_EXACT_INTEGER / width, "nupp: array copy byte size is too large")
    physical.copy(destination, source, count * width)
end

local function packedSize(element, count)
    countOf(count)
    local width = physical.sizeOf(element)
    assert(width > 0 and count <= MAX_EXACT_INTEGER / width, "nupp: array byte size is too large")
    return width * count
end

function M.packedExtent(element, count)
    return packedSize(element, count), element.alignment
end

function M.packedPointer(element, bytes)
    return physical.castElements(element, bytes)
end

function M.packed(element, count)
    packedSize(element, count)
    local pointer = physical.allocateArray(element, count)

    return {pointer = pointer, owner = pointer, count = count}
end

local function columnTypes(element)
    local types = {}
    for _, field in ipairs(element.fields or {}) do
        types[field.name] = field.type
    end

    return types
end

local function columnType(types, field)
    local descriptor = assert(types[field.name], "nupp: array column has no managed storage type")
    assert(physical.sizeOf(descriptor) == field.elementsize, "nupp: array column storage width differs")
    return descriptor
end

function M.columnPointers(element, instance, base)
    local types = columnTypes(element)
    local columns = {}
    for ordinal, segment in ipairs(instance.segments) do
        columns[ordinal] = M.packedPointer(columnType(types, segment.field), base + segment.offset)
    end

    return columns
end

function M.columns(element, count, layout)
    countOf(count)
    -- Validate the same reflected layout without depending on native addresses.
    layout:forcount(count)
    local types = columnTypes(element)
    local columns = {}
    for ordinal, field in ipairs(layout.fields) do
        columns[ordinal] = physical.allocateArray(columnType(types, field), count)
    end

    return {owner = columns, count = count, element = element, layout = layout, columns = columns}
end

function M.dispose(allocation)
    -- Dropping the final graph edge releases each managed owner through GC.
    allocation.owner = nil
    allocation.pointer = nil
    allocation.columns = nil
end

-- The native worker hook transfers malloc addresses. VM workers transport the
-- owner graph, so VM arrays never opt into that native pointer protocol.
function M.movable(value)
    return nil
end

function M.parts(value)
    return nil
end

function M.fromparts(pointer, count, tag, metatable)
    error("nupp: the VM cannot import a native array pointer", 2)
end

function M.freeparts(pointer)
    error("nupp: the VM cannot free a native array pointer", 2)
end

return M
