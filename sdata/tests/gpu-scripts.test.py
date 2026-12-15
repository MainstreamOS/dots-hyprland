#!/usr/bin/env python3
"""The shell's GPU readers (dots/.config/quickshell/ii/scripts/gpu) against a made-up set of cards.

Each run happens in a private mount namespace (unshare -rm) where a temporary folder is mounted
over /sys/class/drm, so the scripts see only the cards a test lays out. nvidia-smi and lspci are
stand-ins that log each call, which is how the tests see whether a sleeping card was woken.
Skipped when unprivileged namespaces are not available.
"""
from pathlib import Path
import json
import os
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
GPU = ROOT / 'dots/.config/quickshell/ii/scripts/gpu'
UNSHARE = shutil.which('unshare')

NVIDIA_SMI = '''#!/bin/bash
echo "nvidia-smi $*" >> "$GPU_LOG"
# As with no NVIDIA card bound: the tests that want a card lay one out in sysfs.
[[ "$1" == "-L" ]] && exit 9
echo "NVIDIA GeForce RTX 4060 Laptop GPU, 37, 1024, 8188, 52, 14.20, 80.00, [N/A]"
'''
LSPCI = '''#!/bin/bash
echo "lspci $*" >> "$GPU_LOG"
echo "03:00.0 VGA compatible controller: Advanced Micro Devices, Inc. [AMD/ATI] Navi 33 [Radeon RX 7600/7600 XT] (rev c0)"
'''


def namespaces_work():
    if not UNSHARE:
        return False
    return subprocess.run([UNSHARE, '-rm', 'true'], capture_output=True).returncode == 0


@unittest.skipUnless(namespaces_work(), 'unprivileged mount namespaces are not available')
class GpuScriptTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='gpu-scripts-')
        self.base = Path(self.tmp.name)
        self.drm = self.base / 'drm'
        self.drm.mkdir()
        self.run_dir = self.base / 'run'
        self.run_dir.mkdir()
        self.bin = self.base / 'bin'
        self.bin.mkdir()
        for name in ('bash', 'readlink', 'mount'):
            os.symlink(shutil.which(name), self.bin / name)
        self.log = self.base / 'calls.log'
        self.log.touch()

    def tearDown(self):
        self.tmp.cleanup()

    def tool(self, name, text):
        path = self.bin / name
        path.write_text(text)
        path.chmod(0o755)

    def card(self, index, vendor, **files):
        device = self.drm / f'card{index}' / 'device'
        device.mkdir(parents=True, exist_ok=True)
        (device / 'vendor').write_text(vendor + '\n')
        for name, value in files.items():
            (device / name).write_text(f'{value}\n')
        # A connector, which the scan has to pass over.
        (self.drm / f'card{index}-DP-1').mkdir(exist_ok=True)
        return device

    def run_script(self, name='get_dgpuinfo.sh'):
        script = (
            f'mount --bind {self.drm} /sys/class/drm && '
            f'exec bash {GPU / name}'
        )
        env = {'PATH': str(self.bin), 'XDG_RUNTIME_DIR': str(self.run_dir), 'GPU_LOG': str(self.log),
               'LANG': 'C.UTF-8'}
        done = subprocess.run([UNSHARE, '-rm', str(self.bin / 'bash'), '-c', script], env=env,
                              capture_output=True, text=True, timeout=30)
        self.assertEqual(done.returncode, 0, done.stderr)
        return json.loads(done.stdout)

    def calls(self):
        lines = self.log.read_text().splitlines()
        self.log.write_text('')
        return lines

    def test_sleeping_nvidia_card_stays_listed_without_waking(self):
        self.tool('nvidia-smi', NVIDIA_SMI)
        nvidia = self.card(1, '0x10de', power_state='D0')
        awake = self.run_script()
        self.assertEqual(awake['vendor'], 'nvidia')
        self.assertNotIn('asleep', awake)
        self.assertEqual(awake['usagePercent'], 37)
        self.assertEqual(awake['vramTotalGB'], 8.0)
        self.assertTrue(self.calls(), 'an awake card is asked')

        (nvidia / 'power_state').write_text('D3cold\n'.lower())
        asleep = self.run_script()
        self.assertEqual(self.calls(), [], 'a sleeping card is never asked')
        self.assertEqual(asleep['vendor'], 'nvidia')
        self.assertIs(asleep['asleep'], True)
        self.assertEqual(asleep['name'], 'NVIDIA GeForce RTX 4060 Laptop GPU')
        self.assertEqual(asleep['usagePercent'], 0)
        self.assertEqual(asleep['vramUsedGB'], 0)
        self.assertEqual(asleep['vramTotalGB'], 8.0)
        self.assertEqual(asleep['powerLimitW'], 80.0)

    def test_a_card_asleep_from_the_start_is_listed(self):
        self.tool('nvidia-smi', NVIDIA_SMI)
        self.card(0, '0x8086')
        self.card(1, '0x10de', power_state='d3cold')
        for _ in range(2):  # the scan, then the cached path
            asleep = self.run_script()
            self.assertEqual(asleep['vendor'], 'nvidia')
            self.assertIs(asleep['asleep'], True)
            self.assertEqual(asleep['usagePercent'], 0)
            self.assertEqual(self.calls(), [], 'nothing woke the card, not even nvidia-smi -L')

    def test_vendor_cache_follows_the_cards(self):
        self.tool('nvidia-smi', NVIDIA_SMI)
        self.card(0, '0x8086')
        self.assertEqual(self.run_script(), {})
        self.assertEqual(self.run_script(), {}, 'cached as none')
        self.card(1, '0x10de', power_state='D0')
        self.assertEqual(self.run_script()['vendor'], 'nvidia', 'a card plugged in later is found')
        shutil.rmtree(self.drm / 'card1')
        self.assertEqual(self.run_script(), {}, 'and dropped once it goes')

    def test_vendor_cache_follows_nvidia_smi(self):
        self.card(1, '0x10de', power_state='D0')
        self.assertEqual(self.run_script(), {}, 'no nvidia-smi, no NVIDIA readings')
        self.tool('nvidia-smi', NVIDIA_SMI)
        self.assertEqual(self.run_script()['vendor'], 'nvidia', 'nvidia-utils installed afterwards')

    def test_sleeping_amd_card_is_not_woken_for_its_name(self):
        self.tool('lspci', LSPCI)
        amd = self.card(1, '0x1002', mem_info_vram_total=8 * 2**30, power_state='d3cold')
        asleep = self.run_script()
        self.assertEqual((asleep['vendor'], asleep['asleep'], asleep['name']), ('amd', True, 'AMD GPU'),
                         'a card asleep from the start is listed')
        self.assertEqual(self.calls(), [], 'lspci reads config space, which wakes the card')
        (amd / 'power_state').write_text('D0\n')
        awake = self.run_script()
        self.assertEqual(awake['vendor'], 'amd')
        self.assertNotIn('asleep', awake)
        self.assertEqual(awake['name'], 'Radeon RX 7600 XT')
        self.assertEqual(len(self.calls()), 1)
        self.run_script()
        self.assertEqual(self.calls(), [], 'the name is cached')
        (amd / 'power_state').write_text('d3cold\n')
        asleep = self.run_script()
        self.assertEqual((asleep['asleep'], asleep['name']), (True, 'Radeon RX 7600 XT'), 'and kept while it sleeps')
        self.assertEqual(self.calls(), [])

    def test_amd_card_choice_follows_the_cards(self):
        self.tool('lspci', LSPCI)
        self.card(1, '0x1002', mem_info_vram_total=8 * 2**30, mem_info_vram_used=2**30)
        self.assertEqual(self.run_script()['vramTotalGB'], 8.0)
        self.card(2, '0x1002', mem_info_vram_total=16 * 2**30, mem_info_vram_used=2**30)
        self.assertEqual(self.run_script()['vramTotalGB'], 16.0, 'a bigger card plugged in later is picked')


if __name__ == '__main__':
    unittest.main()
