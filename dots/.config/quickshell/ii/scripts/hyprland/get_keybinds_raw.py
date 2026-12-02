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

STR = r'"((?:[^"\\]|\\.)*)"'
NUM = r'(-?\d+(?:\.\d+)?)'
HL_BIND_START_RE = re.compile(r'^([ \t]*)hl\.bind\(')
HL_BIND_RE = re.compile(r'^([ \t]*)hl\.bind\(\s*"([^"]+)"\s*,\s*(.+?)\)\s*(?:--\s*(.*))?$')
HL_UNBIND_RE = re.compile(r'^([ \t]*)hl\.unbind\(\s*' + STR + r'\s*\)\s*(?:--\s*(.*))?$')
HL_DEFINE_SUBMAP_RE = re.compile(r'^[ \t]*hl\.define_submap\(\s*"([^"]+)"\s*,')
TRAILING_RE = re.compile(r'^\s*(?:--\s*(.*))?$')
HIDDEN_TAG = "[hidden]"


def lua_unescape(s: str):
    """Undoes the writer's string escaping. None when the string holds other
    escapes, which would not survive being written back."""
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


LOCK_ACTIONS = {"toggle": "toggle", "enable": "lock", "disable": "unlock"}
DPMS_ACTIONS = {"enable": "on", "disable": "off"}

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
    (form('hl.dsp.dpms({action = $s})'), "dpms", lambda a: DPMS_ACTIONS.get(a, a)),
    (form('hl.dsp.pass({window = $s})'), "pass", None),
    (form('hl.dsp.group.toggle()'), "togglegroup", ""),
    (form('hl.dsp.group.next()'), "changegroupactive", "f"),
    (form('hl.dsp.group.prev()'), "changegroupactive", "b"),
    (form('hl.dsp.group.move_window({forward = true})'), "movegroupwindow", "f"),
    (form('hl.dsp.group.move_window({forward = false})'), "movegroupwindow", "b"),
    (form('hl.dsp.group.lock({all = true, action = $s})'), "lockgroups", lambda a: LOCK_ACTIONS.get(a, a)),
    (form('hl.dsp.group.lock({action = $s})'), "lockactivegroup", lambda a: LOCK_ACTIONS.get(a, a)),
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
    depth_paren = 0
    depth_brace = 0
    in_str = False
    str_char = ""
    buf: list[str] = []
    i = 0
    while i < len(s):
        c = s[i]
        if in_str:
            buf.append(c)
            if c == "\\" and i + 1 < len(s):
                buf.append(s[i + 1])
                i += 2
                continue
            if c == str_char:
                in_str = False
        else:
            if c in ('"', "'"):
                in_str = True
                str_char = c
                buf.append(c)
            elif c == "(":
                depth_paren += 1
                buf.append(c)
            elif c == ")":
                depth_paren -= 1
                buf.append(c)
            elif c == "{":
                depth_brace += 1
                buf.append(c)
            elif c == "}":
                depth_brace -= 1
                buf.append(c)
            elif c == "," and depth_paren == 0 and depth_brace == 0:
                parts.append("".join(buf).strip())
                buf = []
            else:
                buf.append(c)
        i += 1
    if buf:
        parts.append("".join(buf).strip())
    return parts


def parse_opts(opts_str: str) -> dict:
    """Parse a Lua options table body like `{description = "x", locked = true}`."""
    s = opts_str.strip()
    if s.startswith("{"):
        s = s[1:]
    if s.endswith("}"):
        s = s[:-1]
    out: dict = {}
    for entry in split_top_level(s):
        e = entry.strip().rstrip(",").strip()
        if not e:
            continue
        m = re.match(r'^(\w+)\s*=\s*(.+)$', e, re.S)
        if not m:
            continue
        k, v = m.group(1), m.group(2).strip()
        if re.fullmatch(STR, v):
            text = lua_unescape(v[1:-1])
            out[k] = v[1:-1] if text is None else text
        elif v == "true":
            out[k] = True
        elif v == "false":
            out[k] = False
        else:
            out[k] = v
    return out


def bind_type_for_opts(opts: dict) -> str:
    """Synthesise the hyprlang bind-type prefix from the options table."""
    if opts.get("mouse"):
        return "bindm"
    flags = []
    if opts.get("locked"):
        flags.append("l")
    if opts.get("repeating"):
        flags.append("e")
    if opts.get("description"):
        flags.append("d")
    if opts.get("non_consuming"):
        flags.append("n")
    if opts.get("transparent"):
        flags.append("t")
    if opts.get("ignore_mods"):
        flags.append("i")
    if opts.get("release"):
        flags.append("r")
    if opts.get("long_press"):
        flags.append("o")
    return "bind" + "".join(flags)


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
    depth, quote, i = 1, "", start
    while i < len(s):
        c = s[i]
        if quote:
            if c == "\\":
                i += 1
            elif c == quote:
                quote = ""
        elif c in "\"'":
            quote = c
        elif c in "({[":
            depth += 1
        elif c in ")}]":
            depth -= 1
            if depth == 0:
                return s[start:i], s[i + 1:]
        i += 1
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
            opts = parse_opts(opts_str) if opts_str else {}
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
