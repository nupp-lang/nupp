local testAssert = require("assert")
-- Typing a pinned C header at compile time: a C parser reads it, and the
-- types are read back out of its declarations rather than translated by us.
local cheaderMod = require("nupp.compiler.cinterop.cheader")
local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local program = require("program")
local envMod = require("nupp.compiler.project.env")
local T = require("nupp.compiler.types")

local HERE = require("helpers.paths").absoluteTests
local env = envMod.new(HERE .. "/..")
local windows = package.config:sub(1, 1) == "\\"
local CC = require("nupp.compiler.cinterop.ccompiler").default()

local M = {}

function M.anonymousTypedefKeepsItsFieldsAndIdentity()
    assert(cheaderMod.declare("typedef struct { int x; } CheckAnonymousIdentity;"))
    local first = assert(cheaderMod.typeFromString("CheckAnonymousIdentity"))
    local second = assert(cheaderMod.typeFromString("CheckAnonymousIdentity"))
    testAssert.eq(first, second)
    testAssert.eq(first.name, "CheckAnonymousIdentity")
    testAssert.eq(first.byname.x, T.int32)
end

local function loaded()
    local res, err = cheaderMod.load(HERE .. "/fixtures/sink.h")
    assert(res, "header must load: " .. tostring(err))
    return res
end

function M.signaturesComeFromLuaJITsOwnParse()
    local res = loaded()
    -- imported pointers are nullable: C does not say which may be NULL
    testAssert.eq(T.tostring(res.exports.nuppSinkOpen), "function(cstring?): boolean")
    testAssert.eq(T.tostring(res.exports.nuppSinkCategory), "function(int32, int32, cstring?)")
    testAssert.eq(T.tostring(res.exports.nuppSinkClose), "function()")
    -- `unsigned long` follows the host ABI: LLP64 on Windows, LP64 here.
    local width = windows and "uint32" or "uint64"
    testAssert.eq(T.tostring(res.exports.nuppSinkCount), "function(): " .. width)
end

function M.pointersAndStructsDecode()
    local res = loaded()
    -- float parameter, struct pointer, double return
    testAssert.eq(T.tostring(res.exports.nuppSinkScale), "function(float32, SinkPoint*?): float")
    testAssert.eq(T.tostring(res.exports.nuppSinkBytes), "function(uint8*?, const uint8*?): uint8*?")
    testAssert.eq(
        T.tostring(assert(cheaderMod.typeFromString("const unsigned char *"))),
        "const uint8*?",
        "literal type strings preserve unsigned bytes and const"
    )
end

function M.completeDirectDeclaratorsDecode()
    local res, err = cheaderMod.load(HERE .. "/fixtures/completecinterop.h")
    assert(res, "complete header must load: " .. tostring(err))
    local parameter = res.exports.nupp_complete_use_context.params[1]
    local pointer = parameter.members[1] == T.nil_ and parameter.members[2] or parameter.members[1]
    local context = pointer.elem
    testAssert.eq(context.name, "nupp_complete_context", "typedef names the anonymous struct identity")
    testAssert.eq(T.tostring(context.byname.matrix), "float32[3][2]")
    testAssert.eq(T.tostring(context.byname.callback), "function(int32)?")
    testAssert.eq(T.tostring(res.exports.nupp_complete_get_callback), "function(): function(int32)?")
    testAssert.eq(T.tostring(res.exports.nupp_complete_set_callbacks), "function((function(int32)?)*?)")
    testAssert.eq(T.tostring(res.exports.nupp_complete_get_row), "function(): int32[4]*?")
end

-- A header read again in other pieces keeps its types whatever else the process
-- declared, unless that can change what the pieces mean.
function M.declarationsReplayUntilTheirMeaningCanChange()
    local status, output = require("nupp.compiler.process").capture({
        require("helpers.paths").root .. "/bin/nupp",
        "run",
        HERE .. "/fixtures/cdeclreplay.lua"
    })
    testAssert.eq(output, "done\n")
    testAssert.eq(status, 0)
end

local function scratchHeader(name, text)
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p '" .. dir .. "'"))
    local path = dir .. "/" .. name
    local handle = assert(io.open(path, "wb"))
    handle:write(text)
    handle:close()

    return path, dir
end

function M.onlyAConstCharPointerIsText()
    -- LuaJIT fills a `const char *` from a Lua string and refuses one for a
    -- writable `char *`, so only the first is `cstring`.
    local path, dir = scratchHeader(
        "charp.h",
        table.concat(
            {
                "void nupp_charp_fill(char *buf, unsigned long n);",
                "char *nupp_charp_dup(const char *s);",
                "void nupp_charp_signed(signed char *bytes);",
            },
            "\n"
        )
    )
    local res = assert(cheaderMod.load(path))
    os.execute("rm -rf '" .. dir .. "'")
    local width = windows and "uint32" or "uint64"
    testAssert.eq(T.tostring(res.exports.nupp_charp_fill), "function(int8*?, " .. width .. ")")
    testAssert.eq(T.tostring(res.exports.nupp_charp_dup), "function(cstring?): int8*?")
    testAssert.eq(T.tostring(res.exports.nupp_charp_signed), "function(int8*?)")
end

function M.aBoolBitfieldIsTypedAsTheBooleanItReadsAs()
    local path, dir = scratchHeader(
        "flags.h",
        "struct NuppFlagsBits { _Bool on : 1; int level : 4; };\n" .. "struct NuppFlagsBits *nupp_flags_new(void);\n"
    )
    local res = assert(cheaderMod.load(path))
    os.execute("rm -rf '" .. dir .. "'")
    local result = res.exports.nupp_flags_new.rets[1]
    local pointer = result.members[1] == T.nil_ and result.members[2] or result.members[1]
    testAssert.eq(T.tostring(pointer.elem.byname.on), "boolean")
    testAssert.eq(T.tostring(pointer.elem.byname.level), "int32")
end

function M.aConditionalNeedsThePreprocessor()
    local header = table.concat(
        {
            "#ifndef NUPP_COND_H",
            "#define NUPP_COND_H",
            "#ifdef _WIN32",
            "typedef unsigned short nupp_cond_wide;",
            "#else",
            "typedef unsigned int nupp_cond_wide;",
            "#endif",
            "nupp_cond_wide nupp_cond_width(nupp_cond_wide x);",
            "#endif",
        },
        "\n"
    ) .. "\n"
    local path, dir = scratchHeader("cond.h", header)
    local res, err = cheaderMod.load(path)
    testAssert.eq(res, nil, "both branches would reach LuaJIT")
    assert(err:find("cond.h:3: #ifdef _WIN32 needs cheader's \"preprocess\" argument", 1, true), err)
    if os.execute(CC .. " --version >/dev/null 2>&1") == 0 then
        local preprocessed = assert(cheaderMod.load(path, {preprocess = true}))
        local want = windows and "function(uint16): uint16" or "function(uint32): uint32"
        testAssert.eq(T.tostring(preprocessed.exports.nupp_cond_width), want, "the preprocessor picks the branch")
    end
    os.execute("rm -rf '" .. dir .. "'")

    local disabled, disabledDir = scratchHeader(
        "off.h",
        "#if 0\nint nupp_off_hidden(void);\n#endif\nint nupp_off_shown(void);\n"
    )
    local _, offErr = cheaderMod.load(disabled)
    os.execute("rm -rf '" .. disabledDir .. "'")
    assert(offErr and offErr:find("off.h:1: #if 0 needs", 1, true), tostring(offErr))
end

function M.aCplusplusGuardIsSettledWithoutAPreprocessor()
    local path, dir = scratchHeader(
        "cpp.h",
        table.concat(
            {
                "/* A project header's usual shape. */",
                "#ifndef NUPP_CPP_H",
                "#define NUPP_CPP_H",
                "#ifdef __cplusplus",
                "extern \"C\" {",
                "#endif",
                "int nupp_cpp_add(int a, int b);",
                "#if defined(__cplusplus)",
                "}",
                "#else",
                "int nupp_cpp_c_only(void);",
                "#endif",
                "#endif",
            },
            "\n"
        ) .. "\n"
    )
    local res, err = cheaderMod.load(path)
    os.execute("rm -rf '" .. dir .. "'")
    assert(res, err)
    testAssert.eq(T.tostring(res.exports.nupp_cpp_add), "function(int32, int32): int32")
    testAssert.eq(T.tostring(res.exports.nupp_cpp_c_only), "function(): int32")
end

-- The preprocessor expands for the C the declaration service parses, whatever
-- its own default: GCC 15 defaults to C23, and its stddef.h then declares
-- nullptr_t with `typeof(nullptr)`, which that parse refuses.
function M.aPreprocessedHeaderIsExpandedForTheParsedDialect()
    if os.execute(CC .. " --version >/dev/null 2>&1") ~= 0 then
        return
    end
    local path, dir = scratchHeader(
        "dialect.h",
        table.concat(
            {
                "#if __STDC_VERSION__ != 201112L",
                "#error expanded for another C than the declaration service parses",
                "#endif",
                "int nupp_dialect_length(const char *text);",
            },
            "\n"
        ) .. "\n"
    )
    local res, err = cheaderMod.load(path, {preprocess = true})
    os.execute("rm -rf '" .. dir .. "'")
    assert(res, err)
    assert(res.exports.nupp_dialect_length, "the declaration after the guard is read")
end

function M.aParseErrorNamesTheHeadersOwnLine()
    local header = table.concat(
        {
            "/* A header with a long",
            "   multi-line comment",
            "   spanning three lines */",
            "#ifndef NUPP_BAD_H",
            "#define NUPP_BAD_H",
            "#include <stdint.h>",
            "",
            "int nupp_bad_good(int a);",
            "int nupp_bad_broken(int a b);",
            "#endif",
        },
        "\n"
    ) .. "\n"
    local path, dir = scratchHeader("bad.h", header)
    local _, err = cheaderMod.load(path)
    assert(err and err:find("bad.h:9: ", 1, true), "the broken declaration is on line 9: " .. tostring(err))
    if os.execute(CC .. " --version >/dev/null 2>&1") == 0 then
        local _, preprocessedErr = cheaderMod.load(path, {preprocess = true})
        assert(
            preprocessedErr and preprocessedErr:find("bad.h:9: ", 1, true),
            "linemarkers name the header's line: " .. tostring(preprocessedErr)
        )
    end
    os.execute("rm -rf '" .. dir .. "'")
end

function M.aNulByteIsRefused()
    -- Not nul.h: NUL is a reserved device name on Windows whatever its
    -- extension, so that header was written to the null device and read back
    -- empty, and an empty header declares nothing without complaint.
    local path, dir = scratchHeader("zerobyte.h", "int nupp_nul_a(void);\n\0int nupp_nul_b(void);\n")
    local read = require("nupp.compiler.fs").readFile(path)
    local res, err = cheaderMod.load(path)
    os.execute("rm -rf '" .. dir .. "'")
    testAssert.eq(
        res,
        nil,
        (
            "nothing past the NUL would be declared (read %s bytes from %s, NUL at %s)"
        ):format(tostring(read and #read), path, tostring(read and read:find("%z")))
    )
    assert(err:find("zerobyte.h:2: the header holds a NUL byte", 1, true), err)
end

-- MinGW installs gcc and no cc, so a Windows machine with only MinGW
-- preprocesses with gcc. Everywhere else, and wherever cc exists, it is cc.
function M.theDefaultCompilerIsGccOnlyOnAWindowsWithoutCc()
    local ccompiler = require("nupp.compiler.cinterop.ccompiler")

    local function having(...)
        local names = {}
        for _, name in ipairs({...}) do
            names[name] = true
        end

        return function(name)
            return names[name] == true
        end
    end

    testAssert.eq(ccompiler.choose(false, having("gcc")), "cc")
    testAssert.eq(ccompiler.choose(true, having("cc", "gcc")), "cc")
    testAssert.eq(ccompiler.choose(true, having("gcc")), "gcc")
    testAssert.eq(ccompiler.choose(true, having()), "cc", "with neither, the failure names cc")

    local files = {["C:\\mingw64\\bin\\gcc.exe"] = true, ["D:\\tools\\cc.BAT"] = true}

    local function exists(path)
        return files[path] == true
    end

    assert(ccompiler.onWindowsPath("gcc", "C:\\Windows;C:\\mingw64\\bin\\", ".COM;.exe", exists))
    assert(not ccompiler.onWindowsPath("cc", "C:\\Windows;C:\\mingw64\\bin", ".COM;.exe", exists))
    assert(ccompiler.onWindowsPath("cc", "C:\\mingw64\\bin;D:\\tools", ".exe;.BAT", exists))
    assert(not ccompiler.onWindowsPath("gcc", "", ".exe", exists))
end

function M.noPreprocessorNeededForASelfContainedHeader()
    -- the fixture has #ifndef/#include and still loads with no compiler
    local res, err = cheaderMod.load(HERE .. "/fixtures/sink.h")
    assert(res, "no cc required: " .. tostring(err))
end

function M.missingHeaderIsReported()
    local res, err = cheaderMod.load(HERE .. "/fixtures/nope.h")
    assert(not res, "missing header fails")
    assert(err:find("cannot read", 1, true), "says why: " .. tostring(err))
end

local function diagsOf(src)
    local result = parser.parse(src, HERE .. "/probe.nupp")
    testAssert.eq(#result.errors, 0, "syntax: " .. (result.errors[1] and result.errors[1].msg or ""))
    local out = {}
    for j, d in ipairs(check.check(result, HERE .. "/probe.nupp", env)) do
        out[j] = d.code
    end

    return table.concat(out, " ")
end

function M.cheaderTypesCallSites()
    testAssert.eq(
        diagsOf(
            table.concat(
                {
                    "local sink = cheader(\"fixtures/sink.h\")",
                    "local ok: boolean = sink.nuppSinkOpen(\"/tmp/x\")",
                    "sink.nuppSinkCategory(1, 2, \"render\")",
                },
                "\n"
            )
        ),
        ""
    )
    -- a wrong argument is caught against the header's own signature
    testAssert.eq(
        diagsOf(table.concat({"local sink = cheader(\"fixtures/sink.h\")", "sink.nuppSinkOpen(42)",}, "\n")),
        "NUPP2006"
    )
    -- so is a symbol the header does not declare
    testAssert.eq(
        diagsOf(table.concat({"local sink = cheader(\"fixtures/sink.h\")", "sink.nuppNoSuchThing()",}, "\n")),
        "NUPP2004"
    )
end

function M.badArgumentsToCheaderAreReported()
    testAssert.eq(diagsOf("local x = cheader()"), "NUPP2301")
    testAssert.eq(diagsOf("local x = cheader(\"fixtures/missing.h\")"), "NUPP2302")
end

function M.cheaderArgumentsAreLiteralsOrReported()
    testAssert.eq(diagsOf("local lib = \"z\"\nlocal x = cheader(\"fixtures/sink.h\", lib)"), "NUPP2301")
    testAssert.eq(diagsOf("local x = cheader(\"fixtures/sink.h\", nil, \"preprocessed\")"), "NUPP2301")
    testAssert.eq(diagsOf("local x = cheader(\"fixtures/sink.h\", \"z\", \"preprocess\", \"more\")"), "NUPP2301")
    testAssert.eq(diagsOf("local x = cheader(\"fixtures/sink.h\", nil)\nreturn x"), "")
end

local function diagnosticsAt(file, src)
    local result = parser.parse(src, file)
    testAssert.eq(#result.errors, 0, "syntax")
    return check.check(result, file, env)
end

function M.theFirstHeaderThatExistsIsTheOneReported()
    -- A header beside the file that fails to parse is the answer, from any working
    -- directory; a later candidate that does not exist must not replace it.
    local path, dir = scratchHeader("broken.h", "int nupp_broken(int a b);\n")
    local diags = diagnosticsAt(dir .. "/probe.nupp", "local x = cheader(\"broken.h\")")
    testAssert.eq(diags[1] and diags[1].code, "NUPP2302")
    assert(diags[1].msg:find("could not parse", 1, true), diags[1].msg)
    local absolute = diagnosticsAt(HERE .. "/probe.nupp", ("local x = cheader(%q)"):format(path))
    testAssert.eq(#absolute, 1, "an absolute path names the one file")
    assert(absolute[1].msg:find("broken.h:1: ", 1, true), absolute[1].msg)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.aStructHasOneIdentityWhicheverWayItIsReached()
    -- A struct built from a type string is the header's own struct, so it passes
    -- to the header's functions by value and by pointer.
    local path, dir = scratchHeader(
        "ident.h",
        table.concat(
            {
                "struct NuppIdentHfa { float a; float b; };",
                "float nupp_ident_sum(struct NuppIdentHfa v);",
                "float nupp_ident_first(struct NuppIdentHfa *v);",
            },
            "\n"
        ) .. "\n"
    )
    local diags = diagnosticsAt(
        dir .. "/probe.nupp",
        table.concat(
            {
                "local h = cheader(\"ident.h\")",
                "local v = ffi.new(\"struct NuppIdentHfa\")",
                "local total: float = h.nupp_ident_sum(v)",
                "local p = ffi.new(\"struct NuppIdentHfa *\")",
                "@unsafe h.nupp_ident_first(p)",
            },
            "\n"
        )
    )
    os.execute("rm -rf '" .. dir .. "'")
    testAssert.eq(#diags, 0, diags[1] and diags[1].msg)
end

function M.enumMembersAreExported()
    local path, dir = scratchHeader(
        "modes.h",
        table.concat(
            {"enum NuppModes { NUPP_MODE_OFF = 0, NUPP_MODE_ON = 2 };", "int nupp_mode_set(enum NuppModes mode);",},
            "\n"
        ) .. "\n"
    )
    local res = assert(cheaderMod.load(path))
    testAssert.eq(T.tostring(res.exports.NUPP_MODE_ON), "int32")
    local file = dir .. "/probe.nupp"
    local diags = diagnosticsAt(
        file,
        "local h = cheader(\"modes.h\")\nlocal rc: int32 = h.nupp_mode_set(h.NUPP_MODE_ON)"
    )
    testAssert.eq(#diags, 0, diags[1] and diags[1].msg)
    local result = parser.parse("local h = cheader(\"modes.h\")\nreturn h.NUPP_MODE_ON", dir .. "/probe.nupp")
    check.check(result, dir .. "/probe.nupp", env)
    testAssert.eq(program.run(result, "modes", dir .. "/probe.nupp"), 2, "the namespace answers the constant")
    os.execute("rm -rf '" .. dir .. "'")
end

function M.headerProvenanceNamesTheDirectInput()
    local path = HERE .. "/fixtures/sink.h"
    local result = assert(cheaderMod.load(path))
    testAssert.eq(result.sourcePath, require("nupp.compiler.fs").canonical(path))
    testAssert.eq(#result.dependencies, 1)
    testAssert.eq(result.dependencies[1], result.sourcePath)
    assert(
        type(result.semanticFingerprint) == "string" and #result.semanticFingerprint > 0,
        "semantic header fingerprint"
    )
end

function M.preprocessorProvenanceIncludesNestedHeaders()
    if os.execute(CC .. " --version >/dev/null 2>&1") ~= 0 then
        return require("assert").suite.skip(CC .. " is unavailable")
    end
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p '" .. dir .. "'"))
    local nested = assert(io.open(dir .. "/nested.h", "wb"))
    nested:write("typedef int nested_value;\n")
    nested:close()
    local root = assert(io.open(dir .. "/root.h", "wb"))
    root:write('#include "nested.h"\nnested_value read_nested(void);\n')
    root:close()
    local result, problem = cheaderMod.load(dir .. "/root.h", {preprocess = true})
    assert(result, problem)
    local found = {}
    for _, path in ipairs(result.dependencies) do
        found[path] = true
    end
    local fs = require("nupp.compiler.fs")
    assert(found[fs.canonical(dir .. "/root.h")], "primary header is observed")
    assert(found[fs.canonical(dir .. "/nested.h")], "nested header is observed")
end

function M.preprocessorFingerprintIncludesCompilerArguments()
    if os.execute(CC .. " --version >/dev/null 2>&1") ~= 0 then
        return require("assert").suite.skip(CC .. " is unavailable")
    end
    local path = HERE .. "/fixtures/sink.h"
    local plain = assert(cheaderMod.provenance(path, {preprocess = true}))
    local configured = assert(
        cheaderMod.provenance(path, {
            preprocess = true,
            ccArgs = {"-DNUPP_UNUSED_TOOLCHAIN_MARKER=1"},
        })
    )
    assert(
        plain.semanticFingerprint ~= configured.semanticFingerprint,
        "compiler arguments participate even when declarations are unchanged"
    )
end

return M
