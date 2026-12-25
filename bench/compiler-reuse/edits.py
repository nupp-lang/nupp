"""The source edits the self-build cases make, shared with bench/gates.

Each takes the text of TARGET and returns it edited. `body` changes a private
function body, `layout` the field order of an exported type in the same
module, and `type_error` breaks the same body so the checker reports it.
"""

TARGET = "src/nupp/cli/internal/terminal.nupp"

_BODY = 'value ~= "" and value ~= "0"'
_FIELDS = "    strong: function(string): string\n    faint: function(string): string"


def _replace(text, old, new):
    assert old in text, "the edit no longer applies to " + TARGET
    return text.replace(old, new)


def body(text):
    return _replace(text, _BODY, _BODY + ' and value ~= "false"')


def layout(text):
    reordered = "    faint: function(string): string\n    strong: function(string): string"
    return _replace(text, _FIELDS, reordered)


def type_error(text):
    return _replace(text, _BODY, "#value")
