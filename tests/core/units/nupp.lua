-- Generated from package.nupp by scripts/manifests.nupp. Edit that file instead.
-- The runtime unit project: the units and the heap fixtures beside the
-- repository's sources, the core and the owned backend (nupp.compiler.backend)
-- among them. Run with ../../../bin/nupp run run.nupp.
return {
    -- No edition: the pinned compiler does not know the key.
    include = {".", "../../../tests/fixtures/nativeheap", "../../../tests/helpers", "../../../src", "../../../vm/lib"}
}
