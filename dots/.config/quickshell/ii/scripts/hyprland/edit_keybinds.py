#!/usr/bin/env python3
"""Writes the Settings keybind editor's changes into custom/keybinds.lua.

    edit_keybinds.py <keybinds.lua> <op> <json>

    append                     {bind}
    replace                    {lineNumber, raw, bind}
    override                   {bind, origMods, origKey}
    delete_with_unbind_cleanup {lineNumber, raw, mods, key}
    ensure_submap              {name}

Binds come in the shape get_keybinds_raw.py reads them back in. A line is
found by its text, so an edit made from a list that went stale since can't
land on a neighbor. When an op can't be written exactly, nothing is written
and the script exits 1. Prints "changed" after a write.
"""

import json
import os
import re
import sys

OVERRIDE_TAG = "-- settings override"
HIDDEN_TAG = "-- [hidden]"
UNBIND_RE = re.compile(r'^\s*hl\.unbind\(')
# Hyprland's own flag letters, in any order, as the parser builds them.
FLAG_OPTS = {"l": "locked", "e": "repeating", "m": "mouse", "n": "non_consuming",
             "t": "transparent", "i": "ignore_mods", "r": "release", "o": "long_press"}
DIRECTIONS = {"l", "r", "u", "d", "left", "right", "up", "down"}


class Refused(Exception):
    pass


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def is_whole_expression(s):
    # A bind spread over several lines reaches us as a cut-off fragment.
    depth, quote, i = 0, "", 0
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
            if depth < 0:
                return False
        i += 1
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


LOCK_ACTIONS = {"": "toggle", "toggle": "toggle", "lock": "enable", "unlock": "disable"}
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
    return "hl.dsp.dpms({action = " + lua_str({"on": "enable", "off": "disable"}.get(v, v or "toggle")) + "})"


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
    "lockgroups": lambda a: "hl.dsp.group.lock({all = true, action = " + toggle(a, LOCK_ACTIONS) + "})",
    "lockactivegroup": lambda a: "hl.dsp.group.lock({action = " + toggle(a, LOCK_ACTIONS) + "})",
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


def fmt_opts(bind_type, comment):
    letters = bind_type[4:] if bind_type.startswith("bind") else ""
    opts = [FLAG_OPTS[c] + " = true" for c in dict.fromkeys(letters) if c in FLAG_OPTS]
    if comment:
        opts.append("description = " + lua_str(comment))
    return (", {" + ", ".join(opts) + "}") if opts else ""


def key_string(mods, key):
    if not key:
        raise Refused("no key")
    return lua_str(" + ".join([m for m in (mods or []) if m] + [key]))


def fmt_bind(b, allow_raw):
    disp = b.get("dispatcher") or ""
    bind_type = b.get("bindType") or "bind"
    if bind_type == "bindm" and disp == "movewindow":
        dsp = "hl.dsp.window.drag()"
    else:
        dsp = fmt_dispatcher(disp, b.get("args") or "", allow_raw)
    line = "hl.bind(" + key_string(b.get("mods"), b.get("key")) + ", " + dsp + fmt_opts(bind_type, b.get("comment") or "") + ")"
    if b.get("isHidden"):
        line += "  " + HIDDEN_TAG
    return line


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


def submap_block(name):
    return [
        "-- " + name + ": Settings records new shortcuts in this submap, so the ones you already have don't fire.",
        "hl.define_submap(" + lua_str(name) + ", function()",
        '    hl.bind("Escape", hl.dsp.submap("reset"), {non_consuming = true})',
        "end)",
    ]


def ensure_submap(lines, name):
    block = submap_block(name)
    for i in range(len(lines) - len(block) + 1):
        if lines[i:i + len(block)] == block:
            return None
    # An older version of the block comes out first, comment and all.
    out, i = [], 0
    opener = "hl.define_submap(" + lua_str(name)
    while i < len(lines):
        line = lines[i]
        if line.startswith("-- " + name):
            i += 1
            continue
        if line.strip().startswith(opener):
            end = next((j for j in range(i + 1, len(lines)) if lines[j].strip() == "end)"), None)
            if end is None:
                raise Refused("the existing " + name + " block has no end")
            i = end + 1
            continue
        out.append(line)
        i += 1
    while out and out[-1].strip() == "":
        out.pop()
    return out + ([""] if out else []) + block + [""]


def apply(op, lines, data):
    if op == "append":
        insert_at_end(lines, [fmt_bind(data["bind"], allow_raw=False)])
    elif op == "replace":
        idx = locate(lines, data)
        lines[idx] = fmt_bind(data["bind"], allow_raw=True)
    elif op == "override":
        unbind = fmt_unbind(data["origMods"], data["origKey"]) + "  " + OVERRIDE_TAG
        insert_at_end(lines, [unbind, fmt_bind(data["bind"], allow_raw=False)])
    elif op == "delete_with_unbind_cleanup":
        idx = locate(lines, data)
        del lines[idx]
        # An override that moved a default to another key unbinds the old
        # key right above the new bind; that unbind goes with it.
        if idx > 0 and UNBIND_RE.match(lines[idx - 1]) and lines[idx - 1].rstrip().endswith(OVERRIDE_TAG):
            del lines[idx - 1]
        unbind = fmt_unbind(data["mods"], data["key"])
        lines[:] = [l for l in lines if code_of(l) != unbind]
    elif op == "ensure_submap":
        updated = ensure_submap(lines, data["name"])
        if updated is None:
            return False
        lines[:] = updated
    else:
        raise Refused("unknown op: " + op)
    return True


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
        changed = apply(op, lines, data)
    except (Refused, KeyError) as e:
        print("edit_keybinds: " + str(e), file=sys.stderr)
        sys.exit(1)
    if changed:
        save(path, lines)
        print("changed")


if __name__ == "__main__":
    main()
