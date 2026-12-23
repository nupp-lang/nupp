-- The suite's workloads as plain Lua for LuaJIT: the same algorithms as
-- workloads.c and workloads.nupp. LuaJIT numbers are doubles, which hold every
-- value here exactly. Time is os.clock, the process's CPU time, as in the other
-- two. BENCH_REPS timed runs follow one untimed run; a line per
-- workload reports the least ns per op and the checksum.
local function sumsq(n)
    local s = 0
    for i = 1, n do
        s = (s + i * i) % 1000003
    end

    return s
end

local function lcg(n)
    local x, s = 1, 0
    for _ = 1, n do
        x = (x * 75 + 74) % 65537
        s = s + x
    end

    return s
end

local function branchy(n)
    local a, b, c = 0, 0, 0
    for i = 1, n do
        if i % 3 == 0 then
            a = a + i
        elseif i % 5 == 0 then
            b = b + 1
        else
            c = c + 2
        end
    end

    return a + b * 7 + c
end

local function floats(n)
    local s = 0.5
    for i = 1, n do
        s = s + i * 0.25
    end

    return s
end

local function fibonacci(n)
    if n < 2 then
        return n
    end

    return fibonacci(n - 1) + fibonacci(n - 2)
end

local function sieve(n)
    local composite = {}
    for i = 1, n do
        composite[i] = false
    end
    local count = 0
    for i = 2, n do
        if not composite[i] then
            count = count + 1
            for j = i * i, n, i do
                composite[j] = true
            end
        end
    end

    return count
end

local function mix(x, i)
    return (x + i) % 65521
end

local function calls(n)
    local s = 1
    for i = 1, n do
        s = mix(s, i)
    end

    return s
end

local function accumulator(step)
    local total = 0

    return function(x)
        local scaled = x * step
        total = (total + scaled) % 1000003

        return total
    end
end

local function closures(n)
    local add = accumulator(3)
    local s = 0
    for i = 1, n do
        s = add(i)
    end

    return s
end

local WORKLOADS = {
    {"sumsq", sumsq, 3000000, 3000000},
    {"lcg", lcg, 3000000, 3000000},
    {"branchy", branchy, 3000000, 3000000},
    {"floats", floats, 3000000, 3000000},
    {"fib", fibonacci, 30, 2692537},
    {"sieve", sieve, 2000000, 2000000},
    {"calls", calls, 3000000, 3000000},
    {"closures", closures, 3000000, 3000000},
}

local reps = tonumber(os.getenv("BENCH_REPS")) or 5
for _, w in ipairs(WORKLOADS) do
    local check = w[2](w[3])
    local best = math.huge
    for _ = 1, reps do
        local began = os.clock()
        check = w[2](w[3])
        best = math.min(best, os.clock() - began)
    end
    print(("result %s %d %d %.4f %.0f"):format(w[1], w[3], w[4], best * 1e9 / w[4], check))
end
