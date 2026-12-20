-- The recorded corpus must run in full. The generated comparison also runs
-- everything that fits, with the same 90 percent floor as its ordinary suite.
return {
    floor = 270,
    reference = true,
    paths = {
        "src/nupp/compiler/",
        "src/nupp/runtime/",
        "native/",
        "tests/compiler/pe/",
        "tests/helpers/",
        ".github/scripts/prepare-lua-reference.sh",
    },
    run = function(check)
        local programs = require("compiler.pe.pedifferentialtest")
        programs.recordedRegressionCasesAgree()
        programs.generatedProgramsAgreeOnEveryRoute(check)
    end,
}
