#!/usr/bin/env python3
"""sdata/lib/tr.sh, the scripts' translations: it finds the shell's language and translations in
the person's home and, run as root, reads them as that person, with a time limit, so a pipe or a
link in their place can neither hold an update up nor hand root's files to it. Root is played by
an `id` stub, and `runuser` by one that records each call and runs the command as the test
account."""
import json
import os
import pathlib
import subprocess
import tempfile
import time
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
LIB = ROOT / 'sdata/lib/tr.sh'
KEY = 'Checking for updates...'


class ScriptTranslationTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = pathlib.Path(self._tmp.name)
        self.home = self.tmp / 'home'
        (self.home / '.config/illogical-impulse').mkdir(parents=True)
        (self.home / '.config/quickshell/ii/translations').mkdir(parents=True)
        self.config = self.home / '.config/illogical-impulse/config.json'
        self.config.write_text(json.dumps({'language': {'ui': 'de_DE'}}))
        (self.home / '.config/quickshell/ii/translations/de_DE.json').write_text(
            json.dumps({KEY: 'Suche nach Updates...'}))
        self.bin = self.tmp / 'bin'
        self.bin.mkdir()

    def tearDown(self):
        self._tmp.cleanup()

    def as_root(self):
        (self.bin / 'id').write_text('#!/bin/sh\n[ "$1" = -u ] && [ $# -eq 1 ] && { echo 0; exit 0; }\nexec /usr/bin/id "$@"\n')
        (self.bin / 'runuser').write_text(
            f'#!/bin/sh\necho "$*" >> {self.tmp}/runuser.log\nshift 2; [ "$1" = -- ] && shift\nexec "$@"\n')
        for name in ('id', 'runuser'):
            (self.bin / name).chmod(0o755)

    def say(self, user='nobody-here'):
        script = f'source {LIB}\ntr_init {user}\nprintf "%s|%s" "$MAINSTREAM_TR_LANG" "$(t "{KEY}")"\n'
        start = time.monotonic()
        out = subprocess.run(['bash', '-c', script], capture_output=True, text=True, timeout=60,
                             env={'PATH': f'{self.bin}:/usr/bin:/bin', 'HOME': str(self.home), 'LANG': 'C.UTF-8'})
        self.assertEqual(out.returncode, 0, out.stderr)
        return out.stdout, time.monotonic() - start

    def test_the_shells_language_and_translations_are_used(self):
        self.assertEqual(self.say()[0], 'de_DE|Suche nach Updates...')

    def test_as_root_every_file_is_read_as_the_person(self):
        self.as_root()
        self.assertEqual(self.say()[0], 'de_DE|Suche nach Updates...')
        log = (self.tmp / 'runuser.log').read_text()
        self.assertIn('config.json', log)
        self.assertIn('de_DE.json', log)

    def test_a_pipe_in_place_of_the_settings_does_not_hold_it_up(self):
        self.config.unlink()
        os.mkfifo(self.config)
        out, took = self.say()
        self.assertTrue(out.startswith('C|') or out.startswith('en_US|'), out)
        self.assertLess(took, 20)

    def test_a_language_that_is_not_a_name_is_not_used_in_a_path(self):
        self.config.write_text(json.dumps({'language': {'ui': '../../../../etc/os-release'}}))
        self.assertEqual(self.say()[0], f'en_US|{KEY}')

    def test_a_region_without_a_catalog_reads_the_same_language(self):
        shipped = self.home / '.config/quickshell/ii/translations'
        for name in ('en_US', 'es_MX', 'zh_CN', 'zh_TW'):
            (shipped / f'{name}.json').write_text(json.dumps({KEY: name}))
        generated = self.home / '.config/illogical-impulse/translations'
        generated.mkdir()
        (generated / 'fr_FR.json').write_text(json.dumps({KEY: 'fr_FR'}))
        (generated / 'es_CL.json').write_text(json.dumps({KEY: 'es_CL'}))
        for root in (False, True):
            if root:
                self.as_root()
            for lang, catalog in (('es_ES', 'es_MX'), ('de_AT', 'Suche nach Updates...'), ('fr_CA', 'fr_FR'), ('es_CL', 'es_CL'),
                                  ('zh_HK', 'zh_TW'), ('zh_SG', 'zh_CN'), ('en_GB', 'en_US'), ('sv_SE', KEY)):
                with self.subTest(root=root, lang=lang):
                    self.config.write_text(json.dumps({'language': {'ui': lang}}))
                    self.assertEqual(self.say()[0], f'{lang}|{catalog}')


if __name__ == '__main__':
    unittest.main()
