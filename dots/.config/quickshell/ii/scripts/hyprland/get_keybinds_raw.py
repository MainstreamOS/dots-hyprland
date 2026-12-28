#!/usr/bin/env python3
"""
Lossless Hyprland keybind parser for the settings app's keybinds editor.

Parses the Lua-config format introduced in Hyprland 0.55:
    hl.bind("MODS + KEY", DISPATCHER_EXPR, {OPTIONS})
    hl.unbind("MODS + KEY")
    hl.define_submap("name", function() ... end)

Output shape (matches the legacy hyprlang parser as closely as possible):
    {
        "path": "<absolute path>",
        "exists": true,
        "submapsDefined": [{"name": "...", "lineNumber": N}, ...],
        "binds": [
            {
                "lineNumber": N,            # 1-indexed
                "indent": "<leading ws>",
                "bindType": "bind",          # synthesized from opts table
                "mods": ["SUPER", "SHIFT"],
                "key": "Return",
                "dispatcher": "exec",        # mapped back from hl.dsp.* form
                "args": "kitty",
                "comment": "Open terminal",
                "isHidden": false,
                "optsEditable": true,        # false when the options aren't a plain table
                "submap": "global",
                "raw": "<original line>"
            },
            ...
        ],
        "unbinds": [
            {"lineNumber": N, "indent": "...", "mods": [...], "key": "...", "raw": "..."}
        ]
    }

Best-effort dispatcher extraction. For dispatchers not in the inverse map,
`dispatcher` is set to the raw expression and `args` is left empty so the
UI can still display and edit-as-raw.
"""

import argparse
import json
import os
import re
import sys

from keybind_lua import DPMS_ACTIONS, FLAG_OPTS, HIDDEN_TAG, LOCK_ACTIONS, lua_unescape, scan

STR = r'"((?:[^"\\]|\\.)*)"'
NUM = r'(-?\d+(?:\.\d+)?)'
HL_BIND_START_RE = re.compile(r'^([ \t]*)hl\.bind\(')
HL_BIND_RE = re.compile(r'^([ \t]*)hl\.bind\(\s*"([^"]+)"\s*,\s*(.+?)\)\s*(?:--\s*(.*))?$')
HL_UNBIND_RE = re.compile(r'^([ \t]*)hl\.unbind\(\s*' + STR + r'\s*\)\s*(?:--\s*(.*))?$')
HL_DEFINE_SUBMAP_RE = re.compile(r'^[ \t]*hl\.define_submap\(\s*"([^"]+)"\s*,')
TRAILING_RE = re.compile(r'^\s*(?:--\s*(.*))?$')


def parse_lua_key(key_str: str) -> tuple[list[str], str]:
    """Split a Lua-form key string like "SUPER + SHIFT + Q" into (mods, key)."""
    parts = [p.strip() for p in key_str.split("+") if p.strip()]
    if not parts:
        return [], ""
    return parts[:-1], parts[-1]


def form(lua: str) -> re.Pattern:
    """A dispatcher's Lua form as a pattern: $s is a string argument, $n a
    number, and spacing around punctuation is free."""
    out = []
    for tok in re.findall(r'\$[sn]|[{}(),=]|[^\s{}(),=$]+', lua):
        if tok == "$s":
            out.append(STR)
        elif tok == "$n":
            out.append(NUM)
        elif tok in "{}(),=":
            out.append(r'\s*' + re.escape(tok) + r'\s*')
        else:
            out.append(re.escape(tok))
    return re.compile("^" + "".join(out) + "$")


LOCK_NAMES = {lua: name for name, lua in LOCK_ACTIONS.items()}
DPMS_NAMES = {lua: name for name, lua in DPMS_ACTIONS.items()}

# The inverse of edit_keybinds.py's DSP_MAP: (form, dispatcher, args), where
# args is a fixed string, a function of the captures, or None to join them.
# More specific forms come before the ones they extend.
INVERSE_DSP = [
    (form('hl.dsp.exec_cmd($s)'), "exec", None),
    (form('hl.dsp.exec_raw($s)'), "execr", None),
    (form('hl.dsp.exit()'), "exit", ""),
    (form('hl.dsp.window.close()'), "killactive", ""),
    (form('hl.dsp.window.kill()'), "forcekillactive", ""),
    (form('hl.dsp.window.pin()'), "pin", ""),
    (form('hl.dsp.window.pseudo()'), "pseudo", ""),
    (form('hl.dsp.window.center()'), "centerwindow", ""),
    (form('hl.dsp.window.float({action = "toggle"})'), "togglefloating", ""),
    (form('hl.dsp.window.fullscreen({mode = "maximized"})'), "fullscreen", "1"),
    (form('hl.dsp.window.fullscreen({mode = "fullscreen"})'), "fullscreen", "0"),
    (form('hl.dsp.window.fullscreen_state({internal = $n, client = $n})'), "fullscreenstate", None),
    (form('hl.dsp.window.fullscreen_state({internal = $n, client = $n, action = $s})'), "fullscreenstate", None),
    (form('hl.dsp.window.drag()'), "movewindow", ""),
    (form('hl.dsp.window.move({direction = $s})'), "movewindow", None),
    (form('hl.dsp.window.move({direction = $s, group_aware = true})'), "movewindoworgroup", None),
    (form('hl.dsp.window.move({workspace = $s, follow = false})'), "movetoworkspacesilent", None),
    (form('hl.dsp.window.move({workspace = $s})'), "movetoworkspace", None),
    (form('hl.dsp.window.move({into_group = $s})'), "moveintogroup", None),
    (form('hl.dsp.window.move({out_of_group = true})'), "moveoutofgroup", ""),
    (form('hl.dsp.window.resize()'), "resizewindow", ""),
    (form('hl.dsp.window.resize({x = $n, y = $n, relative = true})'), "resizeactive", None),
    (form('hl.dsp.window.resize({x = $n, y = $n})'), "resizeactive", lambda x, y: "exact " + x + " " + y),
    (form('hl.dsp.window.swap({direction = $s})'), "swapwindow", None),
    (form('hl.dsp.window.swap({next = true})'), "swapnext", ""),
    (form('hl.dsp.window.cycle_next()'), "cyclenext", ""),
    (form('hl.dsp.window.bring_to_top()'), "bringactivetotop", ""),
    (form('hl.dsp.window.alter_zorder($s)'), "alterzorder", None),
    (form('hl.dsp.window.alter_zorder({mode = $s})'), "alterzorder", None),
    (form('hl.dsp.window.deny_from_group({action = $s})'), "denywindowfromgroup", None),
    (form('hl.dsp.focus({direction = $s})'), "movefocus", None),
    (form('hl.dsp.focus({workspace = $s})'), "workspace", None),
    (form('hl.dsp.focus({workspace = $s, on_current_monitor = true})'), "focusworkspaceoncurrentmonitor", None),
    (form('hl.dsp.focus({window = $s})'), "focuswindow", None),
    (form('hl.dsp.focus({monitor = $s})'), "focusmonitor", None),
    (form('hl.dsp.focus({last = true})'), "focuscurrentorlast", ""),
    (form('hl.dsp.focus({urgent_or_last = true})'), "focusurgentorlast", ""),
    (form('hl.dsp.workspace.toggle_special($s)'), "togglespecialworkspace", None),
    (form('hl.dsp.workspace.move({monitor = $s})'), "movecurrentworkspacetomonitor", None),
    (form('hl.dsp.workspace.move({workspace = $s, monitor = $s})'), "moveworkspacetomonitor", None),
    (form('hl.dsp.workspace.swap_monitors({monitor1 = $s, monitor2 = $s})'), "swapactiveworkspaces", None),
    (form('hl.dsp.layout($s)'), "layoutmsg", None),
    (form('hl.dsp.submap($s)'), "submap", None),
    (form('hl.dsp.global($s)'), "global", None),
    (form('hl.dsp.event($s)'), "event", None),
    (form('hl.dsp.dpms({action = $s})'), "dpms", lambda a: DPMS_NAMES.get(a, a)),
    (form('hl.dsp.pass({window = $s})'), "pass", None),
    (form('hl.dsp.group.toggle()'), "togglegroup", ""),
    (form('hl.dsp.group.next()'), "changegroupactive", "f"),
    (form('hl.dsp.group.prev()'), "changegroupactive", "b"),
    (form('hl.dsp.group.move_window({forward = true})'), "movegroupwindow", "f"),
    (form('hl.dsp.group.move_window({forward = false})'), "movegroupwindow", "b"),
    (form('hl.dsp.group.lock({all = true, action = $s})'), "lockgroups", lambda a: LOCK_NAMES.get(a, a)),
    (form('hl.dsp.group.lock({action = $s})'), "lockactivegroup", lambda a: LOCK_NAMES.get(a, a)),
]


def map_dispatcher_back(expr: str) -> tuple[str, str]:
    """Reverse the dispatcher mapping. Returns (dispatcher, args)."""
    e = expr.strip().rstrip(",")
    for pat, disp, args in INVERSE_DSP:
        m = pat.match(e)
        if not m:
            continue
        values = [lua_unescape(g) for g in m.groups()]
        if None in values:
            continue
        if isinstance(args, str):
            return disp, args
        return disp, args(*values) if args else " ".join(values)
    # Unknown — pass the whole expression through so the editor can show it.
    return e, ""


def split_top_level(s: str) -> list[str]:
    """Split a comma-separated string respecting nested parens/braces/strings."""
    parts: list[str] = []
    last = 0
    # Parens and braces are counted apart, so a stray closer of one never cancels the other.
    for (i, parens, quote), (_, braces, _) in zip(scan(s, opens="(", closes=")"), scan(s, opens="{", closes="}")):
        if s[i] == "," and not parens and not braces and not quote:
            parts.append(s[last:i].strip())
            last = i + 1
    if last < len(s):
        parts.append(s[last:].strip())
    return parts


def is_plain_table(s: str) -> bool:
    """Whether s is one {...} from end to end, and not a name, a call or two tables joined."""
    if not s.startswith("{"):
        return False
    closed = next((i for i, depth, quote in scan(s) if not depth and not quote), -1)
    return closed == len(s) - 1


def parse_opts(opts_str: str):
    """Reads an options table like `{description = "x", locked = true}` into (opts, extra):
    the flags and description the editor shows, and the source of every other entry, for
    edit_keybinds.py to write back. None when it isn't a plain table."""
    s = opts_str.strip()
    if not s:
        return {}, []
    if not is_plain_table(s):
        return None
    opts: dict = {}
    extra: list[str] = []
    for entry in split_top_level(s[1:-1]):
        if not entry:
            continue
        m = re.match(r'^(\w+)\s*=\s*(.+)$', entry, re.S)
        k, v = (m.group(1), m.group(2)) if m else ("", "")
        if k in FLAG_OPTS.values() and v == "true":
            opts[k] = True
            continue
        if k in DESCRIPTION_KEYS and re.fullmatch(STR, v):
            text = lua_unescape(v[1:-1])
            opts["description"] = v[1:-1] if text is None else text
            if text is not None:
                continue
        extra.append(entry)
    # A mouse bind's type has no letters for the flags beside it.
    if opts.get("mouse"):
        for k in [k for k in opts if k in FLAG_OPTS.values() and k != "mouse"]:
            del opts[k]
            extra.append(k + " = true")
    return opts, extra


# Hyprland takes either.
DESCRIPTION_KEYS = ("description", "desc")
# The order the flag letters are written in; "d" is set by a description.
FLAG_ORDER = "ledntiro"
FLAG_NAMES = {**FLAG_OPTS, "d": "description"}


def bind_type_for_opts(opts: dict) -> str:
    """Synthesise the hyprlang bind-type prefix from the options table."""
    if opts.get("mouse"):
        return "bindm"
    return "bind" + "".join(c for c in FLAG_ORDER if opts.get(FLAG_NAMES[c]))


def parse_bind_line(rest_after_open_paren: str) -> tuple[str, str, str]:
    """Split the hl.bind(...) inner CSV into (key_str, dispatcher_expr, opts_or_empty)."""
    parts = split_top_level(rest_after_open_paren)
    if not parts:
        return "", "", ""
    key_str = parts[0].strip()
    if key_str.startswith('"') and key_str.endswith('"'):
        key_str = key_str[1:-1]
    dispatcher = parts[1].strip() if len(parts) > 1 else ""
    opts_str = parts[2].strip() if len(parts) > 2 else ""
    return key_str, dispatcher, opts_str


def close_call(s: str, start: int):
    """Splits s at the paren closing the call opened just before start,
    reading past strings. Returns (inside, after), or None if it stays open."""
    for i, depth, _ in scan(s, start, depth=1):
        if depth == 0:
            return s[start:i], s[i + 1:]
    return None


def match_bind(raw: str):
    """(indent, key, dispatcher, opts, comment) of an hl.bind line, or None."""
    start = HL_BIND_START_RE.match(raw)
    if not start:
        return None
    call = close_call(raw, start.end())
    trailing = TRAILING_RE.match(call[1]) if call else None
    if trailing:
        parts = split_top_level(call[0])
        key = lua_unescape(parts[0][1:-1]) if parts and re.fullmatch(STR, parts[0]) else None
        if key is not None and len(parts) > 1:
            return start.group(1), key, parts[1], parts[2] if len(parts) > 2 else "", (trailing.group(1) or "").strip()
    # A bind spread over several lines is still listed, as a fragment the
    # editor shows but won't rewrite.
    m = HL_BIND_RE.match(raw)
    if not m:
        return None
    _, dispatcher_expr, opts_str = parse_bind_line('"' + m.group(2) + '", ' + m.group(3))
    return m.group(1), m.group(2), dispatcher_expr, opts_str, (m.group(4) or "").strip()


def parse_file(path: str) -> dict:
    expanded = os.path.expanduser(os.path.expandvars(path))
    out = {
        "path": expanded,
        "exists": os.path.isfile(expanded),
        "submapsDefined": [],
        "binds": [],
        "unbinds": [],
    }
    if not out["exists"]:
        return out

    try:
        with open(expanded, "r") as f:
            lines = f.read().splitlines()
    except OSError:
        out["exists"] = False
        return out

    submap_stack = ["global"]
    pending_submap_end = []  # depth counter; tracks nesting

    for i, raw in enumerate(lines):
        line_no = i + 1
        stripped = raw.strip()

        sm = HL_DEFINE_SUBMAP_RE.match(raw)
        if sm:
            name = sm.group(1)
            submap_stack.append(name)
            out["submapsDefined"].append({"name": name, "lineNumber": line_no})
            continue

        # Crude block end detection: a line that's just `end)` closes
        # the current submap. Good enough for our auto-generated content.
        if stripped == "end)" and len(submap_stack) > 1:
            submap_stack.pop()
            continue

        current_submap = submap_stack[-1]

        bind = match_bind(raw)
        if bind:
            indent, key_str, dispatcher_expr, opts_str, comment = bind
            is_hidden = comment.startswith(HIDDEN_TAG)
            if is_hidden:
                comment = comment[len(HIDDEN_TAG):].strip()
            parsed_opts = parse_opts(opts_str)
            opts = parsed_opts[0] if parsed_opts else {}
            mods, key = parse_lua_key(key_str)
            dispatcher, args = map_dispatcher_back(dispatcher_expr)
            if opts.get("description") and not comment:
                comment = str(opts["description"])
            out["binds"].append({
                "lineNumber": line_no,
                "indent": indent,
                "bindType": bind_type_for_opts(opts),
                "mods": mods,
                "key": key,
                "dispatcher": dispatcher,
                "args": args,
                "comment": comment,
                "isHidden": is_hidden,
                "optsEditable": parsed_opts is not None,
                "submap": current_submap,
                "raw": raw,
            })
            continue

        u = HL_UNBIND_RE.match(raw)
        if u:
            indent = u.group(1)
            key_str = lua_unescape(u.group(2))
            if key_str is None:
                continue
            mods, key = parse_lua_key(key_str)
            out["unbinds"].append({
                "lineNumber": line_no,
                "indent": indent,
                "mods": mods,
                "key": key,
                "raw": raw,
            })

    return out


def main():
    parser = argparse.ArgumentParser(description="Lossless Hyprland keybind parser (Lua syntax)")
    parser.add_argument("--path", required=True, help="Path to a Hyprland Lua keybind file (no requires followed)")
    args = parser.parse_args()

    result = parse_file(args.path)
    json.dump(result, sys.stdout)
    sys.stdout.write("\n")


if __name__ == "__main__":
    main()
