-- A compiler check shares one command deadline across preparation and cases.
local M = {}

function M.new(clock, started, limit, record)
    local deadline = started + limit
    local check = {completed = 0, notReached = {}}

    function check:plan(name)
        if record then
            record("planned", name)
        end
    end

    function check:run(name, body)
        if clock() >= deadline then
            self.notReached[#self.notReached + 1] = name
            return
        end
        if record then
            record("started", name)
        end
        if body() ~= false then
            self.completed = self.completed + 1
        end
    end

    function check:finish(floor, write)
        local elapsed = clock() - started
        write(("%d comparisons completed in %.2f s (floor %d)\n"):format(self.completed, elapsed / 1000, floor))
        for _, name in ipairs(self.notReached) do
            write("not reached: " .. name .. "\n")
        end
        assert(elapsed <= limit, "compiler check exceeded its wall-time limit")
        assert(self.completed >= floor, "compiler check fell below its case floor")
    end

    return check
end

return M
