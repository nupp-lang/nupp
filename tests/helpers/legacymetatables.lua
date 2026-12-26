-- Metatables and raw access, for a test of what `.lua` input or the standard
-- library's own records still do. A `.nupp` module cannot name them.
return {
    set = setmetatable,
    get = getmetatable,
    rawget = rawget,
    rawset = rawset,
    rawequal = rawequal,
    rawlen = rawlen
}
