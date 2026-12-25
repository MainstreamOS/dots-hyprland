#!/usr/bin/env python3
# What the lock and login screens ask about their touch keyboard.
# Usage: touch-keyboard.py offered [<device list>]
#            1 with a touchscreen or no keyboard plugged in, otherwise 0
#        touch-keyboard.py keys <layouts> [<variants>] [<options>]
#            what every character key types in each XKB layout, as JSON
#
# A key is four cells: plain, Shift, AltGr and Shift+AltGr. A cell is a character,
# {"l": label, "t": text} when the two differ, {"l": label, "d": {next key: text}} for a
# dead key, or "" for nothing.
import ctypes
import json
import os
import re
import string
import sys
import unicodedata

DEVICES = '/proc/bus/input/devices'
# Codes from linux/input-event-codes.h, and the row of keys udev calls a keyboard by.
FULL_KEYBOARD = range(1, 32)
BTN_LEFT, BTN_TOOL_PEN, BTN_TOOL_FINGER, BTN_TOUCH, BTN_STYLUS = 0x110, 0x140, 0x145, 0x14a, 0x14b
REL_X, REL_Y, ABS_X, ABS_Y, ABS_MT_X, ABS_MT_Y, PROP_DIRECT = 0, 1, 0, 1, 0x35, 0x36, 1
USB_HID = re.compile(r'(.*)/[^/]+:\d+\.(\d+)/[0-9A-F:]+\.[0-9A-F]+')


class Device:
    def __init__(self, block):
        self.bits = {}
        self.touch_bar = False
        sysfs = ''
        for line in block.splitlines():
            kind, _, rest = line.partition(': ')
            field, _, value = rest.partition('=')
            if kind == 'I':
                self.touch_bar = 'Vendor=05ac Product=8302' in line
            elif kind == 'S':
                sysfs = value
            elif kind == 'B':
                words = value.split()
                self.bits[field] = sum(int(word, 16) << 64 * i for i, word in enumerate(reversed(words)))
        self.virtual = sysfs.startswith('/devices/virtual/input/')
        # The interfaces of one USB device belong together. Behind a wireless receiver or
        # over Bluetooth every device has a path of its own.
        place = sysfs.rpartition('/input/')[0]
        usb = USB_HID.fullmatch(place)
        self.unit, self.interface = (usb[1], int(usb[2])) if usb else (place, 0)

    def has(self, field, *codes):
        return all(self.bits.get(field, 0) >> code & 1 for code in codes)

    # A MacBook's touchpad moves like a mouse as well.
    @property
    def mouse(self):
        return self.has('KEY', BTN_LEFT) and self.has('REL', REL_X, REL_Y) and not self.has('ABS', ABS_MT_X)

    # The way udev tells a touchscreen from a touchpad, a pen tablet and a virtual machine's
    # pointer. A MacBook's Touch Bar passes for one, but nothing on the screen can be touched.
    @property
    def touchscreen(self):
        direct = self.has('PROP', PROP_DIRECT)
        return (not self.touch_bar
                and (self.has('ABS', ABS_X, ABS_Y) or self.has('ABS', ABS_MT_X, ABS_MT_Y))
                and (direct or self.has('KEY', BTN_TOUCH))
                and (direct or not self.has('KEY', BTN_TOOL_FINGER))
                and not any(self.has('KEY', code) for code in (BTN_LEFT, BTN_TOOL_PEN, BTN_STYLUS)))


def offered(listing):
    devices = [Device(block) for block in listing.split('\n\n') if block.strip()]
    if any(device.touchscreen for device in devices):
        return True
    # Many mice list a full keyboard for their macros, after the mouse or in the same interface.
    # A wireless keyboard with a mouse built in looks the same, and gets the button too.
    mice = [device for device in devices if device.mouse]
    return not any(device.has('KEY', *FULL_KEYBOARD) and not device.virtual
                   and not any(mouse.unit == device.unit and mouse.interface <= device.interface for mouse in mice)
                   for device in devices)


class RuleNames(ctypes.Structure):
    _fields_ = [(name, ctypes.c_char_p) for name in ('rules', 'model', 'layout', 'variant', 'options')]


XKB = ctypes.CDLL('libxkbcommon.so.0')
for name, result, arguments in (
        ('xkb_context_new', 'p', 'i'), ('xkb_keymap_new_from_names', 'p', 'ppi'), ('xkb_state_new', 'p', 'p'),
        ('xkb_state_update_key', 'i', 'pui'), ('xkb_state_key_get_one_sym', 'u', 'pu'),
        ('xkb_keysym_to_utf32', 'u', 'u'), ('xkb_utf32_to_keysym', 'u', 'u'),
        ('xkb_compose_table_new_from_locale', 'p', 'psi'), ('xkb_compose_state_new', 'p', 'pi'),
        ('xkb_compose_state_reset', None, 'p'), ('xkb_compose_state_feed', 'i', 'pu'),
        ('xkb_compose_state_get_status', 'i', 'p'), ('xkb_compose_state_get_utf8', 'i', 'psz'),
        ('xkb_state_unref', None, 'p'), ('xkb_keymap_unref', None, 'p')):
    kinds = {'p': ctypes.c_void_p, 'i': ctypes.c_int, 'u': ctypes.c_uint32, 's': ctypes.c_char_p, 'z': ctypes.c_size_t}
    function = getattr(XKB, name)
    function.restype = kinds.get(result)
    function.argtypes = [kinds[letter] for letter in arguments]

# XKB keycodes by where the keys sit. LSGT is the key ISO keyboards have beside the left
# Shift; AE13 and AB11 only exist on Japanese and Brazilian ones.
DIGITS, TOP, HOME, BOTTOM = range(10, 22), range(24, 36), range(38, 49), range(52, 62)
TLDE, BKSL, LSGT, AE13, AB11 = 49, 51, 94, 132, 97
SHIFT, LEVEL3 = 50, 92
COMPOSING, COMPOSED = 1, 2
ASCII = set(string.ascii_letters + string.digits + string.punctuation)


def shown(text):
    return '◌' + text if unicodedata.category(text[0])[0] == 'M' else text


class Reader:
    def __init__(self):
        self.context = XKB.xkb_context_new(0)
        locale = os.environ.get('LC_ALL') or os.environ.get('LC_CTYPE') or os.environ.get('LANG') or 'C'
        table = (XKB.xkb_compose_table_new_from_locale(self.context, locale.encode(), 0)
                 or XKB.xkb_compose_table_new_from_locale(self.context, b'en_US.UTF-8', 0))
        self.compose = XKB.xkb_compose_state_new(table, 0) if table else None

    def composed(self, *syms):
        """What the compose table makes of the symbols, and whether it waits for more."""
        if not self.compose:
            return '', False
        XKB.xkb_compose_state_reset(self.compose)
        for sym in syms:
            XKB.xkb_compose_state_feed(self.compose, sym)
        status = XKB.xkb_compose_state_get_status(self.compose)
        if status != COMPOSED:
            return '', status == COMPOSING
        buffer = ctypes.create_string_buffer(64)
        XKB.xkb_compose_state_get_utf8(self.compose, buffer, 64)
        return buffer.value.decode(), False

    def cell(self, sym, letters):
        text, waiting = self.composed(sym)
        if waiting:
            after = {}
            for letter in letters:
                made, _ = self.composed(sym, XKB.xkb_utf32_to_keysym(ord(letter)))
                if made:
                    after[letter] = made
            twice, _ = self.composed(sym, sym)
            label = twice or after.get(' ', '')
            return {'l': label, 'd': after} if label else ''
        if not text:
            code = XKB.xkb_keysym_to_utf32(sym)
            text = chr(code) if code > 32 and code != 127 else ''
        if not text:
            return ''
        label = shown(text)
        return text if label == text else {'l': label, 't': text}

    def layout(self, code, variant, options):
        names = RuleNames(b'evdev', b'pc105', code.encode(), variant.encode(), options.encode())
        keymap = XKB.xkb_keymap_new_from_names(self.context, ctypes.byref(names), 0)
        if not keymap:
            return None
        levels = []
        for held in ((), (SHIFT,), (LEVEL3,), (LEVEL3, SHIFT)):
            state = XKB.xkb_state_new(keymap)
            for key in held:
                XKB.xkb_state_update_key(state, key, 1)
            levels.append({key: XKB.xkb_state_key_get_one_sym(state, key)
                           for key in (*DIGITS, *TOP, *HOME, *BOTTOM, TLDE, BKSL, LSGT, AE13, AB11)})
            XKB.xkb_state_unref(state)
        XKB.xkb_keymap_unref(keymap)

        typed = {chr(point) for level in levels for sym in level.values()
                 if (point := XKB.xkb_keysym_to_utf32(sym)) > 32}
        letters = sorted(typed | {' '})
        keys = {key: [self.cell(level[key], letters) for level in levels] for key in levels[0]}
        for cells in keys.values():
            # AltGr leaves many keys as they are; saying so twice only clutters the keycaps.
            if cells[2:] == cells[:2]:
                cells[2:] = ['', '']

        def types(cells):
            return {cell if isinstance(cell, str) else cell.get('t', cell['l']) for cell in cells} - {''}

        # A key most keyboards lack is drawn only when it's the one place for a character.
        def needed(key):
            others = set().union(*(types(cells) for other, cells in keys.items() if other not in (LSGT, AE13, AB11)))
            return bool(types(keys[key][:3]) - others)

        iso = needed(LSGT)
        rows = [[*DIGITS, *([AE13] if needed(AE13) else []), TLDE],
                [*TOP, *([] if iso else [BKSL])],
                [*HOME, *([BKSL] if iso else [])],
                [*([LSGT] if iso else []), *BOTTOM, *([AB11] if needed(AB11) else [])]]
        rows = [[keys[key] for key in row if types(keys[key])] for row in rows]
        reach = set()
        for row in rows:
            for cells in row:
                reach |= types(cells)
                for cell in cells:
                    if isinstance(cell, dict):
                        reach |= set(cell.get('d', {}).values())
        return {'code': code, 'variant': variant, 'rows': rows}, reach


def read(layouts, variants='', options=''):
    reader = Reader()
    codes = layouts.split(',')
    variant_codes = (variants.split(',') + [''] * len(codes))[:len(codes)]
    found, reach = [], set()
    for code, variant in zip(codes, variant_codes):
        answer = reader.layout(code, variant, options)
        # An unknown layout keeps its place, so an index into the list still fits.
        found.append(answer[0] if answer else {'code': code, 'variant': variant, 'rows': []})
        reach |= answer[1] if answer else set()
    # A password can hold any plain character, whatever the layout can type.
    if not ASCII <= reach:
        found.append(reader.layout('us', '', '')[0])
    return found


if __name__ == '__main__':
    if sys.argv[1:2] == ['offered'] and len(sys.argv) <= 3:
        with open((sys.argv[2:] or [DEVICES])[0], encoding='utf-8', errors='replace') as listing:
            print(int(offered(listing.read())))
    elif sys.argv[1:2] == ['keys'] and 3 <= len(sys.argv) <= 5:
        print(json.dumps(read(*sys.argv[2:]), ensure_ascii=False, separators=(',', ':')))
    else:
        sys.exit('usage: touch-keyboard.py offered [<device list>] | keys <layouts> [<variants>] [<options>]')
