"""The Lua bind grammar get_keybinds_raw.py reads and edit_keybinds.py writes."""

HIDDEN_TAG = "[hidden]"
# Hyprland's own flag letters and the hl.bind option each one sets.
FLAG_OPTS = {"l": "locked", "e": "repeating", "m": "mouse", "n": "non_consuming",
             "t": "transparent", "i": "ignore_mods", "r": "release", "o": "long_press"}
# The editor's value for each action, and the Lua value it is written as.
LOCK_ACTIONS = {"toggle": "toggle", "lock": "enable", "unlock": "disable"}
DPMS_ACTIONS = {"on": "enable", "off": "disable"}


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def lua_unescape(s: str):
    """Undoes lua_str's escaping. None when the string holds other escapes,
    which would not survive being written back."""
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == "\\":
            if i + 1 >= len(s) or s[i + 1] not in '\\"':
                return None
            c = s[i + 1]
            i += 1
        out.append(c)
        i += 1
    return "".join(out)


def scan(s, start=0, depth=0, opens="({[", closes=")}]"):
    """Yields (index, depth, open quote) for each character of s from start,
    the depth counted after it; an escaped character inside a string is skipped."""
    quote, i = "", start
    while i < len(s):
        c, step = s[i], 1
        if quote:
            if c == "\\":
                step = 2
            elif c == quote:
                quote = ""
        elif c in "\"'":
            quote = c
        elif c in opens:
            depth += 1
        elif c in closes:
            depth -= 1
        yield i, depth, quote
        i += step
