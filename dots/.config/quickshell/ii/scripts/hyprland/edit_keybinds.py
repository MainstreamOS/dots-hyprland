#!/usr/bin/env python3
"""Writes the Settings keybind editor's changes into custom/keybinds.lua.

    edit_keybinds.py <keybinds.lua> <op> <json>

    append                     {bind}
    replace                    {lineNumber, raw, bind}
    restore_default            {lineNumber, raw, mods, key, bind}
    override                   {bind, origMods, origKey}
    delete_with_unbind_cleanup {lineNumber, raw, mods, key}

Binds come in the shape get_keybinds_raw.py reads them back in. A line is
found by its text, so an edit made from a list that went stale since can't
land on a neighbor. When an op can't be written exactly, nothing is written
and the script exits 1.
"""

import json
import os
import re
import sys

from get_keybinds_raw import DESCRIPTION_KEYS, HL_UNBIND_RE, map_dispatcher_back, match_bind, parse_lua_key, parse_opts
from keybind_lua import DPMS_ACTIONS, FLAG_OPTS, HIDDEN_TAG, LOCK_ACTIONS, lua_str, lua_unescape, scan

OVERRIDE_TAG = "-- settings override"
UNBIND_RE = re.compile(r'^\s*hl\.unbind\(')
DIRECTIONS = {"l", "r", "u", "d", "left", "right", "up", "down"}


class Refused(Exception):
    pass


def is_whole_expression(s):
    # A bind spread over several lines reaches us as a cut-off fragment.
    depth, quote = 0, ""
    for _, depth, quote in scan(s):
        if depth < 0:
            return False
    return depth == 0 and not quote and "\n" not in s and s.strip() != ""


def direction(a):
    d = a.strip()
    if d not in DIRECTIONS:
        raise Refused("needs a direction, got: " + a)
    return lua_str(d)


def words(a, count):
    parts = a.split()
    if len(parts) != count:
        raise Refused("needs %d values, got: %s" % (count, a))
    return parts


def toggle(a, table):
    if a.strip() not in table:
        raise Refused("unknown value: " + a)
    return lua_str(table[a.strip()])


LOCK_TOGGLE = {"": "toggle", **LOCK_ACTIONS}
ON_OFF = {"": "toggle", "toggle": "toggle", "on": "on", "off": "off"}


def dsp_fullscreenstate(a):
    p = a.split()
    if len(p) not in (2, 3) or not all(re.fullmatch(r"-?\d+", x) for x in p[:2]) \
            or (len(p) == 3 and p[2] not in ("toggle", "set", "unset")):
        raise Refused("needs two modes, got: " + a)
    fields = "internal = " + p[0] + ", client = " + p[1]
    if len(p) == 3:
        fields += ", action = " + lua_str(p[2])
    return "hl.dsp.window.fullscreen_state({" + fields + "})"


def dsp_resizeactive(a):
    m = re.fullmatch(r"(exact\s+)?(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)", a.strip())
    if not m:
        raise Refused("needs a width and a height, got: " + a)
    return "hl.dsp.window.resize({x = " + m[2] + ", y = " + m[3] + ("" if m[1] else ", relative = true") + "})"


def dsp_dpms(a):
    v = a.strip()
    return "hl.dsp.dpms({action = " + lua_str(DPMS_ACTIONS.get(v, v or "toggle")) + "})"


DSP_MAP = {
    "exec": lambda a: "hl.dsp.exec_cmd(" + lua_str(a) + ")",
    "exec-once": lambda a: "hl.dsp.exec_cmd(" + lua_str(a) + ")",
    "execr": lambda a: "hl.dsp.exec_raw(" + lua_str(a) + ")",
    "exit": lambda _: "hl.dsp.exit()",
    "killactive": lambda _: "hl.dsp.window.close()",
    "closewindow": lambda _: "hl.dsp.window.close()",
    "forcekillactive": lambda _: "hl.dsp.window.kill()",
    "pin": lambda _: "hl.dsp.window.pin()",
    "pseudo": lambda _: "hl.dsp.window.pseudo()",
    "centerwindow": lambda _: "hl.dsp.window.center()",
    "togglefloating": lambda _: 'hl.dsp.window.float({action = "toggle"})',
    "fullscreen": lambda a: 'hl.dsp.window.fullscreen({mode = "' + ("maximized" if a.strip() == "1" else "fullscreen") + '"})',
    "fullscreenstate": dsp_fullscreenstate,
    "movewindow": lambda a: "hl.dsp.window.move({direction = " + direction(a) + "})",
    "movewindoworgroup": lambda a: "hl.dsp.window.move({direction = " + direction(a) + ", group_aware = true})",
    "resizewindow": lambda _: "hl.dsp.window.resize()",
    "resizeactive": dsp_resizeactive,
    "swapwindow": lambda a: "hl.dsp.window.swap({direction = " + direction(a) + "})",
    "swapnext": lambda _: "hl.dsp.window.swap({next = true})",
    "cyclenext": lambda _: "hl.dsp.window.cycle_next()",
    "movefocus": lambda a: "hl.dsp.focus({direction = " + direction(a) + "})",
    "workspace": lambda a: "hl.dsp.focus({workspace = " + lua_str(a.strip()) + "})",
    "focusworkspaceoncurrentmonitor": lambda a: "hl.dsp.focus({workspace = " + lua_str(a.strip()) + ", on_current_monitor = true})",
    "movetoworkspace": lambda a: "hl.dsp.window.move({workspace = " + lua_str(a.strip()) + "})",
    "movetoworkspacesilent": lambda a: "hl.dsp.window.move({workspace = " + lua_str(a.strip()) + ", follow = false})",
    "togglespecialworkspace": lambda a: "hl.dsp.workspace.toggle_special(" + lua_str(a.strip() or "special") + ")",
    "focuswindow": lambda a: "hl.dsp.focus({window = " + lua_str(a.strip()) + "})",
    "layoutmsg": lambda a: "hl.dsp.layout(" + lua_str(a.strip()) + ")",
    "submap": lambda a: "hl.dsp.submap(" + lua_str(a.strip()) + ")",
    "global": lambda a: "hl.dsp.global(" + lua_str(a.strip()) + ")",
    "event": lambda a: "hl.dsp.event(" + lua_str(a.strip()) + ")",
    "dpms": dsp_dpms,
    "pass": lambda a: "hl.dsp.pass({window = " + lua_str(a.strip()) + "})",
    "focuscurrentorlast": lambda _: "hl.dsp.focus({last = true})",
    "focusurgentorlast": lambda _: "hl.dsp.focus({urgent_or_last = true})",
    "focusmonitor": lambda a: "hl.dsp.focus({monitor = " + lua_str(a.strip()) + "})",
    "movecurrentworkspacetomonitor": lambda a: "hl.dsp.workspace.move({monitor = " + lua_str(words(a, 1)[0]) + "})",
    "moveworkspacetomonitor": lambda a: "hl.dsp.workspace.move({workspace = " + lua_str(words(a, 2)[0]) + ", monitor = " + lua_str(words(a, 2)[1]) + "})",
    "swapactiveworkspaces": lambda a: "hl.dsp.workspace.swap_monitors({monitor1 = " + lua_str(words(a, 2)[0]) + ", monitor2 = " + lua_str(words(a, 2)[1]) + "})",
    "bringactivetotop": lambda _: "hl.dsp.window.bring_to_top()",
    "alterzorder": lambda a: "hl.dsp.window.alter_zorder({mode = " + lua_str(a.strip()) + "})",
    "togglegroup": lambda _: "hl.dsp.group.toggle()",
    "changegroupactive": lambda a: "hl.dsp.group." + ("next" if a.strip() in ("", "f", "forward") else "prev") + "()",
    "moveoutofgroup": lambda _: "hl.dsp.window.move({out_of_group = true})",
    "moveintogroup": lambda a: "hl.dsp.window.move({into_group = " + direction(a) + "})",
    "movegroupwindow": lambda a: "hl.dsp.group.move_window({forward = " + ("false" if a.strip() in ("b", "back") else "true") + "})",
    "lockgroups": lambda a: "hl.dsp.group.lock({all = true, action = " + toggle(a, LOCK_TOGGLE) + "})",
    "lockactivegroup": lambda a: "hl.dsp.group.lock({action = " + toggle(a, LOCK_TOGGLE) + "})",
    "denywindowfromgroup": lambda a: "hl.dsp.window.deny_from_group({action = " + toggle(a, ON_OFF) + "})",
}


def fmt_dispatcher(disp, args, allow_raw):
    fn = DSP_MAP.get(disp)
    if fn is not None:
        return fn(args)
    # Lua the parser couldn't name only stays valid in the file it came from;
    # a default's can lean on locals that custom/keybinds.lua doesn't have.
    if allow_raw and not args.strip() and is_whole_expression(disp):
        return disp.strip()
    raise Refused("no Lua form for this action: " + disp)


def is_description(entry):
    return re.match(r"(?:%s)\s*=" % "|".join(DESCRIPTION_KEYS), entry) is not None


def kept_from(raw, bind):
    """What the line being rewritten holds that the editor can't show: its other options, and
    the note after it when it has a description too."""
    parsed = match_bind(raw)
    opts = parse_opts(parsed[3]) if parsed else None
    if opts is None:
        raise Refused("the options on that line aren't a plain table")
    known, extra = opts
    note = parsed[4].removeprefix(HIDDEN_TAG).strip()
    if note and "description" in known and not any(map(is_description, extra)):
        extra = extra + ["description = " + lua_str(known["description"])]
    # Both name the action, so they go with it.
    if map_dispatcher_back(parsed[2]) != (bind.get("dispatcher") or "", bind.get("args") or ""):
        extra = [e for e in extra if not is_description(e)]
    return extra, note if any(map(is_description, extra)) else ""


def fmt_opts(bind_type, comment, extra=()):
    letters = bind_type[4:] if bind_type.startswith("bind") else ""
    opts = [FLAG_OPTS[c] + " = true" for c in dict.fromkeys(letters) if c in FLAG_OPTS]
    if comment and not any(map(is_description, extra)):
        opts.append("description = " + lua_str(comment))
    opts.extend(extra)
    return (", {" + ", ".join(opts) + "}") if opts else ""


def key_string(mods, key):
    if not key:
        raise Refused("no key")
    return lua_str(" + ".join([m for m in (mods or []) if m] + [key]))


def fmt_bind(b, allow_raw, original=None):
    extra, note = kept_from(original, b) if original is not None else ([], "")
    disp = b.get("dispatcher") or ""
    bind_type = b.get("bindType") or "bind"
    if bind_type == "bindm" and disp == "movewindow":
        dsp = "hl.dsp.window.drag()"
    else:
        dsp = fmt_dispatcher(disp, b.get("args") or "", allow_raw)
    line = "hl.bind(" + key_string(b.get("mods"), b.get("key")) + ", " + dsp + fmt_opts(bind_type, b.get("comment") or "", extra) + ")"
    trailing = " ".join(filter(None, [HIDDEN_TAG if b.get("isHidden") else "", note]))
    return line + ("  -- " + trailing if trailing else "")


def fmt_unbind(mods, key):
    return "hl.unbind(" + key_string(mods, key) + ")"


def code_of(line):
    return line.split(" --", 1)[0].strip()


def locate(lines, data):
    raw = data.get("raw")
    idx = int(data.get("lineNumber") or 0) - 1
    if raw is None:
        raise Refused("no line text to check against")
    if 0 <= idx < len(lines) and lines[idx] == raw:
        return idx
    if raw in lines:
        return lines.index(raw)
    raise Refused("that line isn't in the file anymore")


def insert_at_end(lines, new_lines):
    at = len(lines) - 1 if lines and lines[-1] == "" else len(lines)
    lines[at:at] = new_lines


def combo(mods, key):
    return sorted(m.lower() for m in mods or [] if m), (key or "").lower()


def unbound_from(lines, start, bind):
    """Whether a line from start on takes the bind's shortcut away again."""
    for line in lines[start:]:
        found = HL_UNBIND_RE.match(line)
        keys = lua_unescape(found.group(2)) if found else None
        if keys is not None and combo(*parse_lua_key(keys)) == combo(bind.get("mods"), bind.get("key")):
            return True
    return False


def override_unbind_above(lines, idx):
    return idx > 0 and UNBIND_RE.match(lines[idx - 1]) and lines[idx - 1].rstrip().endswith(OVERRIDE_TAG)


def rewrite(lines, idx, bind):
    line = fmt_bind(bind, allow_raw=True, original=lines[idx])
    # An indented line is part of a block, which it can't leave.
    if lines[idx][:1].isspace() or not unbound_from(lines, idx + 1, bind):
        lines[idx] = line
        return
    first = idx - 1 if override_unbind_above(lines, idx) else idx
    moved = lines[first:idx]
    del lines[first:idx + 1]
    insert_at_end(lines, moved + [line])


def delete(lines, idx, mods, key):
    del lines[idx]
    # An override that moved a default to another key unbinds the old
    # key right above the new bind; that unbind goes with it.
    if override_unbind_above(lines, idx):
        del lines[idx - 1]
    unbind = fmt_unbind(mods, key)
    lines[:] = [l for l in lines if code_of(l) != unbind]


def apply(op, lines, data):
    if op == "append":
        insert_at_end(lines, [fmt_bind(data["bind"], allow_raw=False)])
    elif op == "replace":
        rewrite(lines, locate(lines, data), data["bind"])
    elif op == "restore_default":
        idx, bind = locate(lines, data), data["bind"]
        # With options of its own the line does more than the default would.
        if not all(map(is_description, kept_from(lines[idx], bind)[0])):
            rewrite(lines, idx, bind)
            return
        delete(lines, idx, data["mods"], data["key"])
        if unbound_from(lines, 0, bind):
            insert_at_end(lines, [fmt_bind(bind, allow_raw=True)])
    elif op == "override":
        unbind = fmt_unbind(data["origMods"], data["origKey"]) + "  " + OVERRIDE_TAG
        insert_at_end(lines, [unbind, fmt_bind(data["bind"], allow_raw=False)])
    elif op == "delete_with_unbind_cleanup":
        delete(lines, locate(lines, data), data["mods"], data["key"])
    else:
        raise Refused("unknown op: " + op)


def save(path, lines):
    text = "\n".join(lines)
    if not text.endswith("\n"):
        text += "\n"
    real = os.path.realpath(path)
    tmp = real + ".settings-tmp"
    with open(tmp, "w") as f:
        f.write(text)
    if os.path.exists(real):
        os.chmod(tmp, os.stat(real).st_mode & 0o7777)
    os.replace(tmp, real)


def main():
    if len(sys.argv) != 4:
        print(__doc__.strip(), file=sys.stderr)
        sys.exit(2)
    path = os.path.expanduser(os.path.expandvars(sys.argv[1]))
    op, data = sys.argv[2], json.loads(sys.argv[3])
    lines = open(path).read().split("\n") if os.path.isfile(path) else [""]
    try:
        apply(op, lines, data)
    except (Refused, KeyError) as e:
        print("edit_keybinds: " + str(e), file=sys.stderr)
        sys.exit(1)
    save(path, lines)


if __name__ == "__main__":
    main()
