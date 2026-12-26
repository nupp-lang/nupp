-- Differential cases over the checked compiler and the pinned WebGPU adapter.
local places = require("helpers.places")
local environment = require("nupp.compiler.project.env")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local coreform = require("nupp.compiler.pe.coreform")
local lower = require("nupp.compiler.gpu.lower")
local wgsl = require("nupp.compiler.gpu.wgsl")
local maps = require("nupp.compiler.gpu.map")
local corechunk = require("nupp.compiler.vm.corechunk")
local device = require("nupp.runtime.provider.gpudevice")
local memory = require("nupp.runtime.provider.wgpumemory")
local span = require("bytes.span")
local limits = require("nupp.gpu.limits")

-- One environment for every program checked: it holds the library modules they
-- share, whose check is most of the cost of checking one of them.
local shared = nil

local function checked(source, path, module)
    local parsed = parser.parse(source, path)
    assert(#parsed.errors == 0, parsed.errors[1] and parsed.errors[1].message)
    shared = shared or environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    for _, diag in ipairs(checker.check(parsed, path, shared, {moduleName = module, strict = false})) do
        assert(diag.severity ~= "error", ("%s:%d:%d: %s"):format(path, places.line(diag, source), places.col(diag, source), diag.message))
    end

    return coreform.desugar(parsed.root, path), parsed.root
end

local function maxDepth(depth)
    local lines = {
        "module gputestdepth",
        'local span = require("bytes.span")',
        '@gpu',
        "local function runKernel(exclusive output: span.WriteSpan<uint32>, borrows input: span.Span<uint32>, last: int32): nil",
        "    assert(#output == #input)",
        "    for index = 1, #output do",
        "        local value = input[index]",
    }
    for level = 1, depth do
        lines[#lines + 1] = ("        for cursor%d = 1, last do"):format(level)
    end
    lines[#lines + 1] = "            value = value + 1"
    for _ = 1, depth do
        lines[#lines + 1] = "        end"
    end
    lines[#lines + 1] = "        output[index] = value"
    lines[#lines + 1] = "    end"
    lines[#lines + 1] = "end"
    lines[#lines + 1] = "export const run = runKernel"

    return table.concat(lines, "\n")
end

local function cpuModule(source, path, name)
    local binary, problem = corechunk.compileProgram(source, path, "@" .. path, name)
    assert(binary, problem)
    return assert(load(binary, "@" .. path, "b"))
end

local function generated(ctx, core, name, check)
    local shader, layout = wgsl.emit(lower.compile(core, name), "main")
    assert(shader:find("@group(0) @binding(2) var<uniform>", 1, true), shader)
    assert(shader:find("continuing {", 1, true), shader)
    assert(shader:find("var v%d+: bool;"), "loop completion must persist between iterations")
    local threads = limits.PORTABLE_WORKGROUP_THREADS
    local kernel = check(
        device.creategenerated(ctx, shader, "main", #layout.readonly, #layout.writable, layout.uniformBytes, {
            threads,
            1,
            1
        })
    )

    return kernel, layout.uniformBytes
end

local M = {}

function M.refusals()
    local kernels = require("nupp.compiler.gpu.kernels")
    local template = [[module gputestrefusal
local span = require("bytes.span")
@gpu
local function runKernel(exclusive output: span.WriteSpan<uint32>%s): nil
    for index = 1, #output do
        %s
        output[index] = 3
    end
end
export const run = runKernel
]]
    local cases = {
        {", wide: int64", "", 4, "int64"},
        {", wide: float64", "", 4, "float64"},
        {", tagged: int32 | string", "", 4, "union"},
        {", value: float32", "if value + 1 > value then output[index] = 7 end", 6, "arithmetic requires binary64"},
        {", value: float32", "if value == 16777217 then output[index] = 7 end", 6, "requires a binary64 literal"},
        {", value: int32", "local _ = math.abs(value)", 6, "call"},
        {", value: int32", 'if value == 0 then error("authored raise") end', 6, "raise"},
        {"", "local _ = {1, 2, 3}", 6, "allocation"},
        {", last: uint32", "for inner = 1, last do local _ = inner end", 6, "signed int32 bounds"},
        {"", "for inner = 1.5, 6 do local _ = inner end", 6, "signed int32 bounds"},
        {"", "for inner = 1, #output do local _ = inner end", 6, "signed int32 bounds"},
        {"", "for inner = 1, 2147483648 do local _ = inner end", 6, "signed int32 bounds"},
        {"", "for inner = 1, 4, 1 do local _ = inner end", 6, "implicit step"},
    }
    local path = "gputestrefusal.nupp"
    for _, case in ipairs(cases) do
        local text = template:format(case[1], case[2])
        local _, root = checked(text, path, "gputestrefusal")
        local artifacts, diagnostics = kernels.checked(root, path)
        local diag = diagnostics[1]
        assert(#artifacts == 0 and #diagnostics == 1, "expected a positioned GPU refusal for " .. case[4])
        assert(diag.span.file == path and diag.code == "NUPP2904" and diag.severity == "error")
        local line, col = places.at(diag, text)
        assert(line == case[3] and col > 0, ("%d:%d: %s"):format(line, col, diag.message))
        assert(diag.message:find(case[4], 1, true), diag.message)
    end
end

function M.counted(open, check, upload, readdownload, dispatch)
    local path = "bench/wgpu-spike/typed/counted.nupp"
    local file = assert(io.open(path, "rb"))
    local source = file:read("a")
    file:close()
    local core = checked(source, path, "counted")
    local cpu = cpuModule(source, path, "counted")
    local depthPath = "gputestdepth.nupp"
    local deep = maxDepth(maps.MAX_LOOP_DEPTH)
    local depthCore = checked(deep, depthPath, "gputestdepth")
    local depthCpu = cpuModule(deep, depthPath, "gputestdepth")
    local tooDeep = checked(maxDepth(maps.MAX_LOOP_DEPTH + 1), depthPath, "gputestdepth")
    local admitted, refusal = pcall(lower.compile, tooDeep, "runKernel")
    assert(
        not admitted and type(refusal) == "table" and refusal.line == 8 + maps.MAX_LOOP_DEPTH and refusal.column == 9
    )
    assert(refusal.message:find("loops may nest at most", 1, true), refusal.message)

    local ctx = open()
    local count = limits.PORTABLE_WORKGROUP_THREADS + 1
    local length = count * 4
    local input = memory.new("uint32_t[?]", count)
    local output = memory.new("uint32_t[?]", count)
    local expected = memory.new("uint32_t[?]", count)
    for i = 0, count - 1 do
        input[i] = i * 17 + 3
    end
    local sourceBuffer = check(device.createbuffer(ctx, length))
    local resultBuffer = check(device.createbuffer(ctx, length))
    check(upload(ctx, sourceBuffer, 0, input, length))

    local function compare(module, implementation, name, ranges)
        local kernel, uniformBytes = generated(ctx, module, name, check)
        local binding = check(device.createbindings(ctx, kernel))
        check(device.setbuffer(ctx, binding, false, 0, sourceBuffer, 0, length))
        check(device.setbuffer(ctx, binding, true, 0, resultBuffer, 0, length))
        for _, scalars in ipairs(ranges) do
            local words = {count, count, count, 0, 0}
            for _, scalar in ipairs(scalars) do
                words[#words + 1] = scalar & 0xffffffff
            end
            assert(#words * 4 == uniformBytes)
            local uniforms = memory.new(("uint32_t[%d]"):format(#words), words)
            implementation(span.writecarray(expected, count), span.fromcarray(input, count), table.unpack(scalars))
            check(dispatch(ctx, binding, {count, 1, 1}, uniforms, uniformBytes))
            check(device.queuedownload(ctx, resultBuffer, 0, length))
            check(device.synchronize(ctx))
            check(readdownload(ctx, resultBuffer, 0, length, output))
            for i = 0, count - 1 do
                assert(output[i] == expected[i], ("%s lane %d: %s versus %s"):format(name, i, output[i], expected[i]))
            end
        end
        check(device.releasebindings(ctx, binding))
        check(device.releasekernel(ctx, kernel))
    end

    local ranges = {{1, 4}, {0, 0}, {3, 2}, {-2, 1}, {2147483645, 2147483647}, {-2147483648, -2147483646}}
    compare(core, cpu.literal, "literalKernel", {{}})
    compare(core, cpu.boundaries, "boundariesKernel", ranges)
    compare(core, cpu.snapshots, "snapshotsKernel", ranges)
    compare(core, cpu.control, "controlKernel", ranges)
    compare(depthCore, depthCpu.run, "runKernel", {{2}})
    check(device.releasebuffer(ctx, resultBuffer))
    check(device.releasebuffer(ctx, sourceBuffer))
    check(device.close(ctx))
end

function M.elements(open, check, upload, readdownload, dispatch)
    local storage = require("nupp.runtime.storage")
    local template = [[module gputestelements
local simd = require("simd")
local span = require("bytes.span")
local type Element = %s
@gpu
local function runKernel(exclusive output: span.WriteSpan<Element>, borrows input: span.Span<Element>): nil
    assert(#output == #input)
    for index = 1, #output do
        output[index] = %s
    end
end
export const run = runKernel
]]
    local cases = {
        {"int32", "input[index]", 1, 1, {0x80000000, 0x7fffffff, 0xffffffff}},
        {"boolean", "not input[index]", 1, 1, {1, 0, 1}, {0, 1, 0}},
        {"float32", "input[index]", 1, 1},
        {"simd.Vector<float32, simd.Fixed<2>>", "input[index]", 2, 2},
        {"simd.Vector<float32, simd.Fixed<3>>", "input[index]", 3, 4},
        {"simd.Vector<float32, simd.Fixed<4>>", "input[index]", 4, 4},
    }
    local size = 3
    local threads = limits.PORTABLE_WORKGROUP_THREADS
    local uniforms = memory.new("uint32_t[5]", {size, size, size, 0, 0})
    local context = open()
    for _, case in ipairs(cases) do
        local name, expression, lanes, stride, initial, want = table.unpack(case)
        local path = "gputestelements.nupp"
        local core = checked(template:format(name, expression), path, "gputestelements")
        local shader, layout = wgsl.emit(lower.compile(core, "runKernel"), "main")
        assert(layout.uniformBytes == 20)
        local words = size * stride
        local packed = name == "boolean"
        local bytes = words * (packed and 1 or 4)
        local storageType = packed and "uint8_t[?]" or "uint32_t[?]"
        local inputs = memory.new(storageType, words)
        local output = memory.new(storageType, words)
        for position = 0, words - 1 do
            inputs[position] = initial and initial[position + 1]
                or storage.decodeUint32(storage.encodeFloat32(position * 0.25 - 0.5))
        end
        local read = check(device.createbuffer(context, bytes))
        local write = check(device.createbuffer(context, bytes))
        local kernel = check(device.creategenerated(context, shader, "main", 1, 1, 20, {threads, 1, 1}))
        local binding = check(device.createbindings(context, kernel))
        check(upload(context, read, 0, inputs, bytes))
        check(device.setbuffer(context, binding, false, 0, read, 0, bytes))
        check(device.setbuffer(context, binding, true, 0, write, 0, bytes))
        check(dispatch(context, binding, {size, 1, 1}, uniforms, 20))
        check(device.queuedownload(context, write, 0, bytes))
        check(device.synchronize(context))
        check(readdownload(context, write, 0, bytes, output))
        for position = 0, size - 1 do
            for lane = 0, lanes - 1 do
                local index = position * stride + lane
                assert(output[index] == (want and want[index + 1] or inputs[index]), name .. " lane " .. index)
            end
        end
        check(device.releasebindings(context, binding))
        check(device.releasekernel(context, kernel))
        check(device.releasebuffer(context, read))
        check(device.releasebuffer(context, write))
    end
    check(device.close(context))
end

function M.geometryProjection(open, check, upload, readdownload, dispatch)
    -- One affine transform row over signed coordinates in separate, packed spans.
    -- The GPU profile supports i32 arithmetic. These values fit in i32 and are
    -- also exact in the scalar binary32 reference.
    local source = [[module gpugeometry
local span = require("bytes.span")
@gpu
local function projectKernel(exclusive output: span.WriteSpan<int32>, borrows x: span.Span<int32>,
    borrows y: span.Span<int32>, borrows z: span.Span<int32>): nil
    assert(#output == #x)
    assert(#output == #y)
    assert(#output == #z)
    for i = 1, #output do
        output[i] = 2 * x[i] - 3 * y[i] + 5 * z[i] + 7
    end
end
export const project = projectKernel
]]
    local path = "gpugeometry.nupp"
    local _, root = checked(source, path, "gpugeometry")
    local kernels = require("nupp.compiler.gpu.kernels")
    local artifacts, diagnostics = kernels.checked(root, path)
    assert(#artifacts == 1 and #diagnostics == 0, diagnostics[1] and diagnostics[1].message)
    local artifact = artifacts[1]
    local layout = artifact.layout
    assert(layout.countBinding == 1 and #layout.readonly == 3 and #layout.writable == 1)
    for slot, input in ipairs(layout.readonly) do
        assert(input.index == slot + 1 and input.element.kind == "int32")
        assert(input.element.size == 4 and input.element.alignment == 4)
    end
    local outputElement = layout.writable[1].element
    assert(outputElement.kind == "int32" and outputElement.size == 4 and outputElement.alignment == 4)
    assert(layout.uniformBytes == 36)

    local count = limits.PORTABLE_WORKGROUP_THREADS + 1
    local words = count + 2
    local bytes = words * outputElement.size
    local points = {
        function(i)
            return i - 100
        end,
        function(i)
            return i % 13 - 6
        end,
        function(i)
            return 99 - i % 201
        end,
    }
    local ctx = open()
    local kernel = check(
        device.creategenerated(ctx, artifact.wgsl, artifact.entrypoint, 3, 1, layout.uniformBytes, {
            artifact.threads,
            1,
            1,
        })
    )
    local bindings = check(device.createbindings(ctx, kernel))
    local inputs = {}
    for slot, coordinate in ipairs(points) do
        local data = memory.new("uint32_t[?]", words)
        for i = 1, count do
            data[i] = coordinate(i) & 0xffffffff
        end
        local buffer = check(device.createbuffer(ctx, bytes))
        inputs[slot] = buffer
        check(upload(ctx, buffer, 0, data, bytes))
        check(device.setbuffer(ctx, bindings, false, slot - 1, buffer, 0, bytes))
    end
    local result = check(device.createbuffer(ctx, bytes))
    local values = memory.new("uint32_t[?]", words)
    local sentinel = 0x7fffffff
    values[0], values[words - 1] = sentinel, sentinel
    check(upload(ctx, result, 0, values, bytes))
    check(device.setbuffer(ctx, bindings, true, 0, result, 0, bytes))
    local uniforms = memory.new("uint32_t[9]", {count, count, count, count, count, 1, 1, 1, 1})
    check(dispatch(ctx, bindings, {count, 1, 1}, uniforms, layout.uniformBytes))
    check(device.queuedownload(ctx, result, 0, bytes))
    check(device.synchronize(ctx))
    check(readdownload(ctx, result, 0, bytes, values))

    local reference = cpuModule(
        [[module gpugeometryreference
const Vec3 = require("math.geometry.f32").Vec3
export function project(x: number, y: number, z: number): number
    return Vec3.dot(Vec3(x, y, z), Vec3(2, -3, 5)) + 7
end
]],
        "gpugeometryreference.nupp",
        "gpugeometryreference"
    )
    assert(values[0] == sentinel and values[words - 1] == sentinel, "projection changed an outside element")
    for i = 1, count do
        local expected = reference.project(points[1](i), points[2](i), points[3](i))
        assert(values[i] == (expected & 0xffffffff), ("projection differs at point %d"):format(i))
    end
    check(device.releasebindings(ctx, bindings))
    check(device.releasekernel(ctx, kernel))
    check(device.releasebuffer(ctx, result))
    for _, buffer in ipairs(inputs) do
        check(device.releasebuffer(ctx, buffer))
    end
    check(device.close(ctx))
end

local function publicSpec(element, extra, value, uniforms)
    local internal = require("nupp.gpu.internal")
    local template = [[module gputestspec
local span = require("bytes.span")
@gpu
local function runKernel(exclusive output: span.WriteSpan<%s>, borrows input: span.Span<%s>%s): nil
    assert(#output == #input)
    for index = 1, #output do
        output[index] = %s
    end
end
export const run = runKernel
]]
    local path = "gputestspec.nupp"
    local core = checked(template:format(element, element, extra, value), path, "gputestspec")
    local shader, layout = wgsl.emit(lower.compile(core, "runKernel"), "main")

    return internal.generated(
        shader,
        "main",
        {2},
        {1},
        1,
        layout.uniformBytes,
        limits.PORTABLE_WORKGROUP_THREADS,
        uniforms
    )
end

local function packedBooleans(context, count)
    local storage = require("nupp.runtime.storage")
    local witness = cpuModule(
        [[module gpubooleanwitness
export const element = ffi.typeof<boolean>()
]],
        "gpubooleanwitness.nupp",
        "gpubooleanwitness"
    ).element
    assert(storage.sizeOf(witness) == 1)
    local size = count + 2
    local input = context:buffer(witness, size)
    local output = context:buffer(witness, size)
    local from = input:subview({1}, {count})
    local to = output:subview({1}, {count})
    local data = storage.allocateArray(witness, size)
    local result = storage.allocateArray(witness, size)
    for i = 0, size - 1 do
        data[i] = i % 2 == 0
        result[i] = true
    end
    assert(data[0] == true and data[1] == false, "boolean storage must return booleans")
    local inBounds, problem = pcall(function()
        return data[size]
    end)
    assert(not inBounds and tostring(problem):find("index out of range", 1, true), tostring(problem))
    context:upload(input, span.fromcarray(data, size))
    context:upload(output, span.fromcarray(result, size))
    local spec = publicSpec("boolean", "", "not input[index]", {})
    local kernel = spec:compile(context)
    local binding = kernel:bind(to, from)
    binding:dispatch()
    context:download(output, span.writecarray(result, size))
    assert(result[0] == true and result[size - 1] == true, "packed writes touched a neighboring byte")
    for i = 1, count do
        assert(result[i] == not data[i], "packed boolean kernel lane " .. i)
    end
    binding:close()
    kernel:close()
    to:close()
    from:close()
    output:close()
    input:close()
end

function M.publicContext(open, check)
    local gpu = require("io.gpu")
    local spec = publicSpec("uint32", ", delta: uint32", "input[index] + delta", {{kind = "uint32", word = 1}})
    -- Reuse the suite's adapter-availability policy before opening the public context.
    check(device.close(open()))
    local context = gpu.open()
    local array = table.Array
    local count = 257
    local input = context:buffer(array.uint32, count)
    local output = context:buffer(array.uint32, count)
    local data = memory.new("uint32_t[?]", count)
    local result = memory.new("uint32_t[?]", count)
    for i = 0, count - 1 do
        data[i] = 3 + i * 17
    end
    context:upload(input, span.fromcarray(data, count))
    local kernel = spec:compile(context)
    local binding = kernel:bind(output, input)
    binding:dispatch(9)
    context:download(output, span.writecarray(result, count))
    for i = 0, count - 1 do
        assert(result[i] == data[i] + 9, "public generated kernel lane " .. i)
    end
    binding:close()
    kernel:close()
    output:close()
    input:close()
    packedBooleans(context, count)
    context:close()
end

return M
