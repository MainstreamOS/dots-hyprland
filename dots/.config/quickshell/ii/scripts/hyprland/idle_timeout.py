#!/usr/bin/env python3
"""The delays of hypridle.conf's lock, screen blank and suspend listeners.

A listener is told by its on-timeout line. Off is a delay of about a week,
since hypridle takes 0 as at once.

  idle_timeout.py get                      prints "lock 300", "blank off", ...
  idle_timeout.py set lock|blank|suspend SECONDS|off

hypridle is restarted only once the file has been written.
"""

import os
from pathlib import Path
import re
import subprocess
import sys


OFF = 599940
KINDS = {
    "lock": re.compile(r"on-timeout.*lock-session"),
    # hyprlang's `dpms off` and the Lua form's `dpms({ action = "disable" })`.
    "blank": re.compile(r"on-timeout.*dpms.*(off|disable)"),
    "suspend": re.compile(r"on-timeout.*suspend"),
}
LISTENER = re.compile(r"^\s*listener\s*\{")
# Only a brace on its own line ends a block; on-timeout lines can hold braces.
BLOCK_END = re.compile(r"^\s*\}\s*(#.*)?$")
TIMEOUT = re.compile(r"^(\s*timeout\s*=\s*)(\d+)")


def conf_path():
    config = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
    return Path(config) / "hypr/hypridle.conf"


def listeners(lines):
    """Yields (kinds, index of the timeout line or None) for each listener block."""
    start = None
    for i, line in enumerate(lines):
        if start is None:
            if LISTENER.match(line):
                start = i
            continue
        if BLOCK_END.match(line):
            block = range(start + 1, i)
            active = [lines[j] for j in block if not lines[j].lstrip().startswith("#")]
            kinds = {kind for kind, pattern in KINDS.items() if any(pattern.search(l) for l in active)}
            timeout = next((j for j in block if TIMEOUT.match(lines[j])), None)
            yield kinds, timeout
            start = None


def get(lines):
    seen = set()
    for kinds, timeout in listeners(lines):
        if timeout is None:
            continue
        secs = int(TIMEOUT.match(lines[timeout])[2])
        for kind in sorted(kinds - seen):
            print(kind, "off" if secs == 0 or secs >= OFF else secs)
            seen.add(kind)
    return 0


def set_timeout(path, lines, kind, value):
    if kind not in KINDS or not (value == "off" or value.isdigit()):
        print(__doc__.strip(), file=sys.stderr)
        return 2
    secs = OFF if value == "off" else int(value)
    changed = False
    for kinds, timeout in listeners(lines):
        if kind in kinds and timeout is not None:
            new = TIMEOUT.sub(lambda m: f"{m[1]}{secs}", lines[timeout], count=1)
            changed |= new != lines[timeout]
            lines[timeout] = new
    if not changed:
        return 0
    tmp = path.with_name(path.name + ".tmp")
    try:
        tmp.write_text("".join(lines), encoding="utf-8")
        os.replace(tmp, path)
    except OSError as error:
        tmp.unlink(missing_ok=True)
        print(f"idle_timeout.py: {error}", file=sys.stderr)
        return 1
    try:
        subprocess.run(["pkill", "-x", "hypridle"], check=False)
        # The old one has to let go of the screensaver bus name first.
        subprocess.run(["timeout", "2", "pidwait", "-x", "hypridle"], check=False)
        subprocess.Popen(["hypridle"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)
    except OSError as error:
        print(f"idle_timeout.py: {error}", file=sys.stderr)
        return 1
    return 0


def main(argv):
    path = conf_path()
    try:
        lines = path.read_text(encoding="utf-8").splitlines(keepends=True)
    except OSError as error:
        print(f"idle_timeout.py: {error}", file=sys.stderr)
        return 1
    if argv[:1] == ["get"] and len(argv) == 1:
        return get(lines)
    if argv[:1] == ["set"] and len(argv) == 3:
        return set_timeout(path, lines, argv[1], argv[2])
    print(__doc__.strip(), file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
