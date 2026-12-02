# Reads or sets keys in custom/env.lua's input table and the touchpad table
# inside it, where Settings > Mouse keeps the input settings it owns:
#
#   touchpad_option.py get <env.lua> <table>.<key>...       prints <table>.<key>, a tab and the value, for each key set
#   touchpad_option.py set <env.lua> <table>.<key> <value>  sets one
#
# <table> is input or touchpad. Both look in the same place, so the page never
# shows one value while Hyprland reads another: the first "<table> = {" that
# ends its line, and a key at that table's own level wherever it sits on its
# line, the closing brace's line included. Of a key given twice, the last is
# the one Lua keeps, so that is the one read and rewritten.
#
# A key the table does not have yet gets a line of its own, because a file
# from before a setting existed has no line for it; a file without the table
# gets one of its own at the end. Values are limited to Lua booleans, numbers
# and quoted lowercase words so nothing written can break out of the table.
import re
import sys

from managed_block import rewrite

# What a file without the table gets appended, with the key's line in it.
TEMPLATES = {
    'input': '\nhl.config({\n    input = {\n        %s = %s,\n    },\n})\n',
    'touchpad': ('\nhl.config({\n    input = {\n        touchpad = {\n'
                 '            %s = %s,\n        },\n    },\n})\n'),
}
NAME = re.compile(r'^(input|touchpad)\.([a-z_]+)$')
VALUE = re.compile(r'^(true|false|-?\d+(\.\d+)?|"[a-z]+")$')


def code_part(line):
    return line.split('--', 1)[0]


# The opener's line, the closing line, the last line before it that holds an
# entry, and the key's last assignment as (line, value match). Each is None
# when not found.
def scan(lines, table, key):
    opener = re.compile(r'^\s*' + table + r'\s*=\s*\{\s*(--.*)?$')
    start = next((i for i, line in enumerate(lines) if opener.match(line)), None)
    if start is None:
        return None, None, None, None
    assignment = re.compile(r'(?<![\w.])' + re.escape(key) + r'\s*=\s*([^\s,;{}]+)')
    depth = 1
    last_entry = None
    found = None
    for i in range(start + 1, len(lines)):
        code = code_part(lines[i])
        for match in assignment.finditer(code):
            before = code[:match.start()]
            if depth + before.count('{') - before.count('}') == 1:
                found = (i, match)
        depth += code.count('{') - code.count('}')
        if depth <= 0:
            return start, i, last_entry, found
        if depth == 1 and code.strip():
            last_entry = i
    return start, None, last_entry, found


def get_key(lines, table, key):
    found = scan(lines, table, key)[3]
    return found[1].group(1) if found else None


def set_key(text, table, key, value):
    lines = text.split('\n')
    start, close, last_entry, found = scan(lines, table, key)
    if start is None:
        if text and not text.endswith('\n'):
            text += '\n'
        return text + TEMPLATES[table] % (key, value)
    if found is not None:
        i, match = found
        lines[i] = lines[i][:match.start(1)] + value + lines[i][match.end(1):]
        return '\n'.join(lines)
    if close is None:
        return text
    indent = re.match(r'\s*', lines[last_entry]).group(0) if last_entry is not None \
        else re.match(r'\s*', lines[start]).group(0) + '    '
    # Lua needs a separator between fields, and the last one before the closing
    # brace may have been written without it.
    if last_entry is not None:
        line = lines[last_entry]
        entry = code_part(line).rstrip()
        if not entry.endswith((',', ';', '{')):
            lines[last_entry] = entry + ',' + line[len(entry):]
    lines.insert(close, '%s%s = %s,' % (indent, key, value))
    return '\n'.join(lines)


def main(argv):
    args = argv[1:]
    if len(args) >= 3 and args[0] == 'get':
        names = [NAME.match(arg) for arg in args[2:]]
    elif len(args) == 4 and args[0] == 'set' and VALUE.match(args[3]):
        names = [NAME.match(args[2])]
    else:
        names = [None]
    if not all(names):
        sys.stderr.write('usage: touchpad_option.py get <env.lua> <table>.<key>...\n'
                         '       touchpad_option.py set <env.lua> <table>.<key> <true|false|number|"word">\n')
        return 2
    path = args[1]
    if args[0] == 'set':
        table, key = names[0].groups()
        # Read under the lock: another writer may be changing the file.
        rewrite(path, lambda current: set_key(current, table, key, args[3]))
        return 0
    try:
        with open(path) as handle:
            lines = handle.read().split('\n')
    except FileNotFoundError:
        lines = []
    for name in names:
        value = get_key(lines, *name.groups())
        if value is not None:
            print('%s\t%s' % (name[0], value))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
