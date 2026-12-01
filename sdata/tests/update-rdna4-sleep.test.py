#!/usr/bin/env python3
"""Fixtures for the updater's RX 9000 sleep step: the sleep drop-in and the power
button; does not run the privileged updater."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
system_source = (ROOT / 'sdata/update/updatems-system').read_text()
step_start = system_source.index('_rdna4_sleep_guards() {')
STEP = system_source[step_start:system_source.index('\n}\n', step_start) + 3]

RDNA4 = '03:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 48 [Radeon RX 9070 XT] [1002:7550] (rev c0)'
INTEL = '00:02.0 VGA compatible controller [0300]: Intel Corporation Raptor Lake-S GT1 [UHD Graphics 770] [8086:a780] (rev 04)'
RDNA2 = '03:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 22 [Radeon RX 6700 XT] [1002:73df] (rev c1)'
DROPIN = '[Sleep]\nSuspendState=mem\n'
SUSPEND = '[Login]\nHandlePowerKey=suspend\n'
POWEROFF = '[Login]\nHandlePowerKey=poweroff\n'


class Machine:
    def __init__(self, tmp, lspci):
        self.root = Path(tmp)
        self.lspci = lspci
        self.dropin = self.root / 'sleep.conf.d/50-mainstream-rdna4.conf'
        self.key = self.root / 'logind.conf.d/10-power-key.conf'
        self.stamp = self.root / 'state/rdna4-power-key'
        self.calls = self.root / 'calls'

    def write(self, path, text):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def read(self, path):
        return path.read_text() if path.exists() else None

    def bash(self, body):
        (self.root / 'lspci').write_text(self.lspci + '\n')
        script = (
            't() { printf "%s" "$1"; }; ok() { echo "OK $*"; }; warn() { echo "WARN $*"; }\n'
            f'source {ROOT / "sdata/lib/gpu-config.sh"}\n'
            '_gpu_lspci() { cat "$S/lspci"; }; _gpu_lspci_nn() { cat "$S/lspci"; }\n'
            'systemctl() { echo "systemctl $*" >>"$S/calls"; }\n' + body)
        env = {'S': str(self.root), 'PATH': '/usr/bin:/bin', 'GPU_SUDO': '',
               'RDNA4_SLEEP_DROPIN': str(self.dropin), 'RDNA4_KEY_STAMP': str(self.stamp),
               'POWER_KEY_CONF': str(self.key)}
        return subprocess.run(['bash', '-uc', script], capture_output=True, text=True, env=env, timeout=60)

    def install(self):
        """What ./setup and the ISO do for the power button on a new install."""
        self.bash('gpu_detect >/dev/null 2>&1 || true; gpu_write_power_key_default\n')

    def run(self):
        """Runs the update step once; returns what it said and the RC it left."""
        out = self.bash('RC=0\n' + STEP + '\n_rdna4_sleep_guards; echo "RC=$RC"\n')
        said = [line for line in out.stdout.splitlines() if line.split(' ', 1)[0] in ('OK', 'WARN')]
        rc = [line for line in out.stdout.splitlines() if line.startswith('RC=')]
        return said, rc[-1] if rc else out.stderr

    def hups(self):
        return self.read(self.calls) or ''


class Rdna4SleepStepTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()

    def tearDown(self):
        self._tmp.cleanup()

    def machine(self, *gpus):
        return Machine(self._tmp.name, '\n'.join(gpus))

    def test_rx_9000_gets_both_once(self):
        m = self.machine(RDNA4)
        m.write(m.key, SUSPEND)
        said, rc = m.run()
        self.assertEqual(rc, 'RC=0')
        self.assertEqual(m.read(m.dropin), DROPIN)
        self.assertEqual(m.read(m.key), POWEROFF)
        self.assertTrue(m.stamp.exists())
        self.assertEqual(m.hups(), 'systemctl kill -s HUP systemd-logind\n')
        self.assertEqual(len(said), 2)
        self.assertTrue(all(line.startswith('OK RX 9000 ') for line in said))
        # A second update finds nothing to do and says nothing.
        self.assertEqual(m.run(), ([], 'RC=0'))
        self.assertEqual(m.hups(), 'systemctl kill -s HUP systemd-logind\n')

    def test_an_rx_9000_beside_an_intel_igpu_counts(self):
        m = self.machine(INTEL, RDNA4)
        m.write(m.key, SUSPEND)
        m.run()
        self.assertEqual((m.read(m.dropin), m.read(m.key)), (DROPIN, POWEROFF))

    def test_the_owners_own_power_button_choice_stays(self):
        m = self.machine(RDNA4)
        m.write(m.key, '[Login]\nHandlePowerKey=hibernate\n')
        said, rc = m.run()
        self.assertEqual(m.read(m.key), '[Login]\nHandlePowerKey=hibernate\n')
        self.assertTrue(m.stamp.exists())
        self.assertEqual(m.hups(), '')
        self.assertEqual((len(said), rc), (1, 'RC=0'))
        # Set back to suspend in Settings later: once means once.
        m.write(m.key, SUSPEND)
        m.run()
        self.assertEqual(m.read(m.key), SUSPEND)

    def test_no_power_button_file_is_left_to_logind(self):
        m = self.machine(RDNA4)
        m.run()
        self.assertIsNone(m.read(m.key))
        self.assertTrue(m.stamp.exists())

    def test_a_card_swapped_out_takes_the_drop_in_with_it(self):
        m = self.machine(RDNA2)
        m.write(m.dropin, DROPIN)
        m.write(m.key, SUSPEND)
        said, rc = m.run()
        self.assertIsNone(m.read(m.dropin))
        self.assertEqual(said, ['OK Removed the RX 9000 sleep workaround (no RX 9000 GPU detected)'])
        self.assertEqual(m.read(m.key), SUSPEND)
        self.assertFalse(m.stamp.exists())
        self.assertEqual(rc, 'RC=0')

    def test_a_new_install_keeps_a_suspend_picked_in_settings(self):
        m = self.machine(RDNA4)
        m.install()
        self.assertEqual((m.read(m.key), m.stamp.exists()), (POWEROFF, True))
        m.write(m.key, SUSPEND)
        said, rc = m.run()
        self.assertEqual(m.read(m.key), SUSPEND)
        self.assertEqual(m.hups(), '')
        self.assertEqual((said, rc), (['OK RX 9000 graphics: failed sleep will now return to the desktop instead of hanging'], 'RC=0'))

    def test_a_new_install_on_another_card_keeps_suspend(self):
        m = self.machine(RDNA2)
        m.install()
        self.assertEqual((m.read(m.key), m.stamp.exists()), (SUSPEND, False))

    def test_the_owners_edit_stays_while_the_card_is_here(self):
        m = self.machine(RDNA4)
        m.write(m.dropin, '[Sleep]\nSuspendState=mem freeze\n')
        m.write(m.key, POWEROFF)
        self.assertEqual(m.run(), ([], 'RC=0'))
        self.assertEqual(m.read(m.dropin), '[Sleep]\nSuspendState=mem freeze\n')

    def test_an_edited_drop_in_stays_without_the_card(self):
        m = self.machine(RDNA2)
        m.write(m.dropin, '[Sleep]\nSuspendState=mem freeze\n')
        self.assertEqual(m.run(), ([], 'RC=0'))
        self.assertEqual(m.read(m.dropin), '[Sleep]\nSuspendState=mem freeze\n')

    def test_a_failed_gpu_detection_changes_nothing(self):
        m = self.machine('')
        m.write(m.dropin, DROPIN)
        m.write(m.key, SUSPEND)
        self.assertEqual(m.run(), ([], 'RC=0'))
        self.assertEqual((m.read(m.dropin), m.read(m.key)), (DROPIN, SUSPEND))
        self.assertFalse(m.stamp.exists())
        self.assertEqual(m.hups(), '')

    def test_other_cards_are_left_alone(self):
        m = self.machine(RDNA2)
        m.write(m.key, SUSPEND)
        self.assertEqual(m.run(), ([], 'RC=0'))
        self.assertIsNone(m.read(m.dropin))
        self.assertEqual(m.read(m.key), SUSPEND)
        self.assertEqual(m.hups(), '')

    def test_a_failed_write_is_said_and_tried_again(self):
        m = self.machine(RDNA4)
        m.write(m.key, SUSPEND)
        m.key.chmod(0o444)
        m.key.parent.chmod(0o555)
        try:
            said, rc = m.run()
        finally:
            m.key.parent.chmod(0o755)
            m.key.chmod(0o644)
        self.assertEqual(rc, 'RC=1')
        self.assertIn("WARN Couldn't change the power button setting", said)
        self.assertFalse(m.stamp.exists())
        self.assertEqual(m.read(m.key), SUSPEND)
        m.run()
        self.assertEqual(m.read(m.key), POWEROFF)

    def test_a_sleep_drop_in_that_cannot_be_written_is_said(self):
        m = self.machine(RDNA4)
        m.dropin.parent.mkdir(parents=True)
        m.dropin.parent.chmod(0o555)
        try:
            said, rc = m.run()
        finally:
            m.dropin.parent.chmod(0o755)
        self.assertEqual(rc, 'RC=1')
        self.assertIn("WARN Couldn't update the sleep setting for the RX 9000 graphics card", said)
        self.assertIsNone(m.read(m.dropin))


if __name__ == '__main__':
    unittest.main()
