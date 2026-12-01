#!/usr/bin/env python3
"""Fixtures for the updater's nvidia-powerd step: turned off once where there is
no NVPCF device; does not run the privileged updater."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
system_source = (ROOT / 'sdata/update/updatems-system').read_text()
step_start = system_source.index('NVIDIA_POWERD_STAMP="${NVIDIA_POWERD_STAMP:-')
STEP = system_source[step_start:system_source.index('\n}\n', step_start) + 3]

TURNED_OFF = "OK Turned off nvidia-powerd, since your PC doesn't support NVIDIA Dynamic Boost"
FAILED = "WARN Couldn't turn off nvidia-powerd. The next update will try again."


class Machine:
    def __init__(self, tmp, state='enabled', nvpcf=False, disable_fails=False, old_library=False):
        self.root = Path(tmp)
        self.state = self.root / 'state'
        self.state.write_text(state)
        self.acpi = self.root / 'acpi'
        self.acpi.mkdir()
        if nvpcf:
            (self.acpi / 'NVDA0820:00').mkdir()
        self.disable_fails = disable_fails
        self.old_library = old_library
        self.stamp = self.root / 'lib/mainstream/nvidia-powerd-off'
        self.calls = self.root / 'calls'

    def run(self):
        """Runs the update step once; returns what it said and the RC it left."""
        script = (
            't() { printf "%s" "$1"; }; ok() { echo "OK $*"; }; warn() { echo "WARN $*"; }\n'
            f'source {ROOT / "sdata/lib/gpu-config.sh"}\n'
            + ('unset -f gpu_has_nvpcf\n' if self.old_library else '') +
            'systemctl() {\n'
            '    echo "systemctl $*" >>"$S/calls"\n'
            '    case "$1" in\n'
            '        is-enabled) cat "$S/state"; [[ "$(cat "$S/state")" == enabled ]] ;;\n'
            '        disable) [[ -z "${DISABLE_FAILS:-}" ]] && echo disabled >"$S/state" ;;\n'
            '        *) return 1 ;;\n'
            '    esac\n'
            '}\n'
            'RC=0\n' + STEP + '\n_nvidia_powerd_guard; echo "RC=$RC"\n')
        env = {'S': str(self.root), 'PATH': '/usr/bin:/bin', 'GPU_SUDO': '',
               'GPU_ACPI_DEVICES_PATH': str(self.acpi), 'NVIDIA_POWERD_STAMP': str(self.stamp)}
        if self.disable_fails:
            env['DISABLE_FAILS'] = '1'
        out = subprocess.run(['bash', '-uc', script], capture_output=True, text=True, env=env, timeout=60)
        said = [line for line in out.stdout.splitlines() if line.split(' ', 1)[0] in ('OK', 'WARN')]
        rc = [line for line in out.stdout.splitlines() if line.startswith('RC=')]
        return said, rc[-1] if rc else out.stderr

    def disables(self):
        calls = self.calls.read_text() if self.calls.exists() else ''
        return [line for line in calls.splitlines() if line.startswith('systemctl disable')]


class NvidiaPowerdStepTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()

    def tearDown(self):
        self._tmp.cleanup()

    def machine(self, **kw):
        return Machine(self._tmp.name, **kw)

    def test_a_desktop_has_it_turned_off_once(self):
        m = self.machine()
        self.assertEqual(m.run(), ([TURNED_OFF], 'RC=0'))
        self.assertEqual(m.disables(), ['systemctl disable --now nvidia-powerd.service'])
        self.assertTrue(m.stamp.exists())
        # Turned back on by the owner: once means once.
        m.state.write_text('enabled')
        self.assertEqual(m.run(), ([], 'RC=0'))
        self.assertEqual(len(m.disables()), 1)

    def test_a_notebook_with_dynamic_boost_keeps_it(self):
        m = self.machine(nvpcf=True)
        self.assertEqual(m.run(), ([], 'RC=0'))
        self.assertEqual(m.disables(), [])
        self.assertTrue(m.stamp.exists())

    def test_a_service_that_is_not_enabled_is_left_alone(self):
        for state in ('disabled', 'masked', 'not-found'):
            with self.subTest(state=state), tempfile.TemporaryDirectory() as tmp:
                m = Machine(tmp, state=state)
                self.assertEqual(m.run(), ([], 'RC=0'))
                self.assertEqual(m.disables(), [])
                self.assertTrue(m.stamp.exists())
                # Turned on by the owner after that update: it stays on.
                m.state.write_text('enabled')
                self.assertEqual(m.run(), ([], 'RC=0'))
                self.assertEqual(m.disables(), [])

    def test_an_older_library_changes_nothing(self):
        m = self.machine(old_library=True)
        self.assertEqual(m.run(), ([], 'RC=0'))
        self.assertEqual(m.disables(), [])
        self.assertFalse(m.stamp.exists())

    def test_a_failed_disable_is_said_and_tried_again(self):
        m = self.machine(disable_fails=True)
        self.assertEqual(m.run(), ([FAILED], 'RC=0'))
        self.assertFalse(m.stamp.exists())
        m.disable_fails = False
        self.assertEqual(m.run(), ([TURNED_OFF], 'RC=0'))
        self.assertTrue(m.stamp.exists())


if __name__ == '__main__':
    unittest.main()
