-- The server fixture's load: wrk2 sends `POST /update` with one of 1,024
-- prepared bodies, cycling through 10,000 keys, and prints the corrected
-- latency histogram and the achieved rate for `run` to read.

local prepared = {}
local next_request = 1

function init(args)
    local seed = tonumber(args[1] or "1")
    for index = 1, 1024 do
        local key = (seed * 7919 + index * 104729) % 10000
        local body = string.format('{"key":"k%d","delta":%d}', key, index % 7 + 1)
        prepared[index] = wrk.format("POST", "/update", {["Content-Type"] = "application/json"}, body)
    end
end

function request()
    local chosen = prepared[next_request]
    next_request = next_request % #prepared + 1
    return chosen
end

-- Percentiles 0 to 99.99999 on a grid that halves the remaining tail every
-- sixteen steps, with the reported points and the maximum added, each taken as
-- the value that covers every sample up to its rank.
local function grid()
    local points = {50, 90, 99, 99.9, 99.99, 99.999}
    for step = 0, 16 * 24 do
        points[#points + 1] = 100 * (1 - 2 ^ (-step / 16))
    end
    table.sort(points)
    return points
end

function done(summary, latency, requests)
    local total = #latency
    local rows = {}
    local covered = 0
    local last
    for _, point in ipairs(grid()) do
        local rank = math.min(total, math.max(1, math.ceil(point / 100 * total)))
        if rank > covered then
            local value = latency:percentile(point)
            if last ~= nil and last[1] == value then
                last[2] = last[2] + rank - covered
            else
                last = {value, rank - covered}
                rows[#rows + 1] = last
            end
            covered = rank
        end
    end
    if covered < total then
        rows[#rows + 1] = {latency.max, total - covered}
    end
    local parts = {}
    for index, row in ipairs(rows) do
        parts[index] = string.format("[%d,%d]", row[1], row[2])
    end
    io.write("GATES-HISTOGRAM [", table.concat(parts, ","), "]\n")
    local errors = summary.errors
    io.write(string.format(
        "GATES-SUMMARY %d %d %d %d\n",
        summary.requests,
        summary.duration,
        errors.connect + errors.read + errors.write + errors.timeout,
        errors.status
    ))
end
