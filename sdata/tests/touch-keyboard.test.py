#!/usr/bin/env python3
# When the lock and login screens offer a touch keyboard, and what its keys type.
# Run: python3 sdata/tests/touch-keyboard.test.py
import importlib.util
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, '../../dots/.config/quickshell/ii/scripts/keyboard/touch-keyboard.py')
spec = importlib.util.spec_from_file_location('touch_keyboard', SCRIPT)
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)

failed = 0


def check(name, got, want):
    global failed
    failed += got != want
    print(('OK   ' if got == want else 'FAIL ') + name + ('' if got == want else f': {got!r}, wanted {want!r}'))


def device(sysfs, keys=(), rel=(), axes=(), direct=False, ids=('1234', '5678')):
    def field(codes):
        number = sum(1 << code for code in codes)
        words = []
        while number or not words:
            words.append(f'{number & (1 << 64) - 1:x}')
            number >>= 64
        return ' '.join(reversed(words))
    lines = [f'I: Bus=0003 Vendor={ids[0]} Product={ids[1]} Version=0111', 'N: Name="Some: device=one"', 'P: Phys=x/input0',
             f'S: Sysfs={sysfs}', 'U: Uniq=', 'H: Handlers=sysrq kbd event4 ', f'B: PROP={2 if direct else 0}', 'B: EV=13']
    for name, codes in (('KEY', keys), ('REL', rel), ('ABS', axes)):
        if codes:
            lines.append(f'B: {name}={field(codes)}')
    return '\n'.join(lines) + '\n\n'


USB = '/devices/pci0000:00/0000:00:14.0/usb1/1-{0}/1-{0}:1.{1}/0003:1234:5678.000{2}/input/input{2}'
PAIRED = '/devices/pci0000:00/0000:00:14.0/usb1/1-4/1-4:1.2/0003:046D:C52B.0003/0003:046D:40{0}.000{1}/input/input{1}'
BLUETOOTH = '/devices/virtual/misc/uhid/0005:046D:B0{0}.000{1}/input/input{1}'
FULL = [*range(1, 84), 87, 88]
CLICKS, MOVES = range(0x110, 0x115), (0, 1, 8)
TOUCH_AXES = (0, 1, 0x2f, 0x35, 0x36, 0x39)

power = device('/devices/LNXSYSTM:00/LNXPWRBN:00/input/input0', [116])
headset = device(USB.format(9, 3, 9), [113, 114, 115, 164])
builtin = device('/devices/platform/i8042/serio0/input/input3', FULL)
usb_keyboard = device(USB.format(5, 0, 4), FULL) + device(USB.format(5, 1, 5), [113, 114, 115])
macro_mouse = device(USB.format(6, 0, 6), CLICKS, MOVES) + device(USB.format(6, 1, 7), FULL)
keyboard_with_stick = device(USB.format(7, 0, 7), FULL) + device(USB.format(7, 1, 8), CLICKS, MOVES)
typing_tools = device('/devices/virtual/input/input22', FULL) + device('/devices/virtual/input/input23', [*FULL, *CLICKS], MOVES)
paired_mouse = device(PAIRED.format(82, 4), [*FULL, *CLICKS], MOVES)
paired_keyboard = device(PAIRED.format(23, 5), FULL)
touchpad = device('/devices/platform/i2c/input/input8', [0x110, 0x145, 0x14a], axes=TOUCH_AXES)
touchscreen = device('/devices/virtual/input/input30', [0x14a], axes=TOUCH_AXES, direct=True)
pen_display = device(USB.format(8, 0, 8), [0x140, 0x14a, 0x14b], axes=(0, 1, 0x18), direct=True)
macbook = '/devices/pci0000:00/0000:00:1e.3/pxa2xx-spi.3/spi_master/spi2/spi-APP000D:00/input/input{}'
macbook_keyboard = device(macbook.format(6), FULL)
macbook_touchpad = device(macbook.format(7), [0x110, 0x145, 0x14a], (0, 1), TOUCH_AXES)
touch_bar = device(USB.format(3, 0, 3), [0x14a], axes=TOUCH_AXES, direct=True, ids=('05ac', '8302'))
vm_pointer = device(USB.format(2, 0, 2), CLICKS, (8,), (0, 1))

for name, devices, want in (
        ('a USB keyboard', power + headset + usb_keyboard + macro_mouse, False),
        ('nothing but buttons', power + headset, True),
        ('no devices at all', '', True),
        ('a mouse that carries macro keys', power + macro_mouse, True),
        ('a keyboard with a pointing stick', keyboard_with_stick, False),
        ('programs that type', power + typing_tools, True),
        ('a paired keyboard and mouse on one receiver', paired_mouse + paired_keyboard, False),
        ('a paired mouse alone', paired_mouse, True),
        ('a Bluetooth keyboard', device(BLUETOOTH.format(11, 6), FULL), False),
        ('a Bluetooth mouse with keys of its own', device(BLUETOOTH.format(23, 6), FULL) + device(BLUETOOTH.format(23, 6), CLICKS, MOVES), True),
        ('a laptop', builtin + touchpad, False),
        ('a laptop with a touchscreen', builtin + touchpad + touchscreen, True),
        ('a MacBook whose touchpad shares its keyboard\'s path', macbook_keyboard + macbook_touchpad, False),
        ('a MacBook with a Touch Bar', builtin + touchpad + touch_bar, False),
        ('a pen display', usb_keyboard + pen_display, False),
        ('a virtual machine', builtin + vm_pointer, False)):
    check(('offered: ' if want else 'not offered: ') + name, tool.offered(devices), want)


def typed(layout):
    found = set()
    for row in layout['rows']:
        for key in row:
            for cell in key:
                found.add(cell if isinstance(cell, str) else cell.get('t', cell['l']))
                if isinstance(cell, dict):
                    found.update(cell.get('d', {}).values())
    return found


us, = tool.read('us')
check('us types every plain character', tool.ASCII - typed(us), set())
check('us starts with the digits', [key[:2] for key in us['rows'][0][:3]], [['1', '!'], ['2', '@'], ['3', '#']])
german, = tool.read('de')
check('de has @ behind AltGr', next(key[2] for row in german['rows'] for key in row if key[0] == 'q'), '@')
check('de puts accents on letters', {'é', 'ê'} <= typed(german), True)
check('a layout without Latin letters brings us along', [layout['code'] for layout in tool.read('ru')], ['ru', 'us'])
check('an unknown layout keeps its place', [len(layout['rows']) for layout in tool.read('nope,us')], [0, 4])
sys.exit(1 if failed else 0)
