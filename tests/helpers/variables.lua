local test = require("assert")

-- Runs `body` with `variables` set (false unsets one), then puts back what the
-- process had.
local function with(variables, body)
    local calls = rawget(_G, "__NUPP_TEST_HOST_CALLS")
    if type(calls) ~= "table" or calls.setenv == nil then
        test.suite.skip("needs the runner's environment host calls")
    end
    local saved = {}
    for name, value in pairs(variables) do
        saved[name] = os.getenv(name) or false
        if value then
            calls.setenv(name, value, 1)
        else
            calls.unsetenv(name)
        end
    end
    local ok, problem = pcall(body, calls)
    for name, value in pairs(saved) do
        if value then
            calls.setenv(name, value, 1)
        else
            calls.unsetenv(name)
        end
    end
    assert(ok, problem)
end

return {with = with}
