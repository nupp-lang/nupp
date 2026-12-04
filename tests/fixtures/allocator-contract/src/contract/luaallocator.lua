local array = table.Array

local function read(self)
    return self.data:read()
end

local function write(self)
    return self.data:write()
end

local function close(self)
    self.counters.closed = self.counters.closed + 1
    array.destroy(self.data)
    self.data = nil
end

local function allocate(self, bytes, alignment)
    assert(alignment == 1)
    local data = array.scalar(array.uint8, bytes)
    self.counters.allocated = self.counters.allocated + 1

    return {
        size = bytes,
        alignment = alignment,
        data = data,
        counters = self.counters,
        read = read,
        write = write,
        close = close,
    }
end

return {
    new = function(counters)
        return {allocate = allocate, counters = counters}
    end,
}
