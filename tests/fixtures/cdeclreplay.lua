-- What the C declaration service replays, each case over declarations of its own.
-- A program of its own, since forgetting the declarations would take them from
-- every suite of a test worker. Prints each difference, then "done".
local service = require("nupp.compiler.corecdecl")
local json = require("nupp.serde.internal.json.values")

local function declare(text)
    local answer = json.decode(service.request(json.encode({operation = "declare", text = text})))
    return answer.ok, answer.error
end

local function declared(text)
    local ok, problem = declare(text)
    assert(ok, text .. ": " .. tostring(problem))
end

-- Declares `before` in order, then `last`, which holds declarations already in
-- force spelled another way: a replay accepts it, and clang refuses it.
local function case(label, before, last, replays)
    service.reset()
    for _, text in ipairs(before) do
        declared(text)
    end
    local ok, problem = declare(last)
    if ok ~= replays then
        print(label .. ": " .. (ok and "replayed" or tostring(problem)))
    elseif not ok and not problem:find("redefinition", 1, true) then
        print(label .. ": refused for another reason: " .. problem)
    end
end

local FIRST = "typedef struct { int n; } Before;"
local AGAIN = "typedef struct { int /* again */ n; } Before;"

for _, context in ipairs({
    "#if 1\nint chosen(int);\n#endif",
    "#define OTHER 2\n#undef OTHER",
    "#define LONG 1 + \\\n 2\nint after(void);",
    "#define NOTE /* over\ntwo lines */ 3\nint noted(void);",
    "extern const char version[];",
    "int tentative;",
    "extern const char version[];\n#if 1\nint chosen(int);\n#endif"
}) do
    case(context, {FIRST, context}, AGAIN, true)
end

for _, context in ipairs({
    "int global = 1;",
    "int body(void) { return 1; }",
    '_Pragma("pack(push, 1)")',
    "#pragma pack(push, 1)",
    "#define n m",
    "#define int long",
    "#define PASTE(a, b) a ## b",
    "extern int n;",
    "#if 1\nint global = 1;\n#endif"
}) do
    case(context, {FIRST, context}, AGAIN, false)
end

case(
    "a macro's value changed",
    {"#define WIDTH 2\ntypedef struct { int values[WIDTH]; } Sized;", "#undef WIDTH\n#define WIDTH 3"},
    "typedef struct { int values [ WIDTH ]; } Sized;",
    false
)
case(
    "a variable's type was completed",
    {"extern int cells[];", "typedef __typeof__(cells) Cells;", "extern int cells[4];"},
    "typedef __typeof__( cells ) Cells;",
    false
)

-- A variable is read again, so one of another type is refused.
service.reset()
declared("extern int word;")
declared("extern int /* again */ word;")
if declare("extern double word;") then
    print("a variable was redeclared with another type")
end
print("done")
