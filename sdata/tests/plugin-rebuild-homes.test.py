#!/usr/bin/env python3
"""The title bar and overview rebuilds run as root and update a plugin inside each account's home.
Both real scripts run here in a sealed namespace with its own /home, /etc and /var and stub build
tools, and whatever an account does to its folder, nothing outside it may change. Needs bwrap and
a subuid range; REBUILD_DIR runs other copies of the scripts."""
import os
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SCRIPTS = pathlib.Path(os.environ.get('REBUILD_DIR', ROOT / 'sdata/dist-arch/mainstream-system'))
NAMESPACE = ['unshare', '--user', '--map-root-user', '--map-auto', '--mount']
SHA = '1234567890abcdef1234567890abcdef12345678'

STUBS = {
    'git': f'''[[ $1 != -C ]] || shift 2
case "$*" in
    clone*) [[ ! -e /state/no-network ]] || exit 1; mkdir -p "$3/.git" "$3/hyprbars" ;;
    "config --get remote.origin.url") grep -ohE "https://[^\\"]+" /opt/mainstream/*/rebuild.sh | grep -m1 "$(</state/repo)" ;;
    *refs/tags/*) exit 1 ;;
    "rev-parse --short"*) echo 1234567 ;;
    rev-parse*) echo {SHA} ;;
esac''',
    'make': '''[[ $3 == all ]] || exit 0
touch /state/armed
[[ ! -e /state/build-fails ]] || exit 1
printf 'new\\n' > "$2/$(</state/plugin).so"''',
    'pacman': 'echo "hyprland 0.58.0-1"',
    'pkg-config': 'exit 0',
    'gcc': 'exit 0',
    'hyprctl': 'exit 1',
    # The same limits, sooner.
    'timeout': 'exec /usr/bin/timeout -k 1 3 "${@:4}"',
    # Once the build is done, the call numbered in /state/swap-at finds alice's folder swapped for a link.
    'tick': '''if [[ -e /state/stall && $EUID == 1000 ]]; then exec /usr/bin/sleep 100; fi
[[ -e /state/armed && -e /state/swap-at ]] || exit 0
n=$(($(</state/calls) + 1)); echo "$n" > /state/calls
(( n == $(</state/swap-at) )) || exit 0
as=(); (( EUID != 0 )) || as=(/usr/bin/setpriv --reuid=1000 --regid=1000 --clear-groups)
cd /home/alice/.local/share/hyprland && "${as[@]}" /usr/bin/mv plugins away \\
    && "${as[@]}" /usr/bin/ln -s /protected plugins && echo yes > /state/swapped''',
} | {tool: f'/stubs/tick; exec /usr/bin/{tool} "$@"' for tool in
     ('stat', 'id', 'install', 'realpath', 'mktemp', 'cat', 'chmod', 'mv', 'head', 'rm', 'sed')}

SETUP = '''
P=$(</state/plugin); L=.local/share/hyprland/plugins
as() { local u=$1; shift; /usr/bin/setpriv --reuid="$u" --regid="$(/usr/bin/id -g "$u")" --clear-groups "$@"; }
# A home with a plugin built for the last version: name, uid, gid.
home() {
    /usr/bin/mkdir -p "/home/$1/$L"
    printf 'old\\n' > "/home/$1/$L/$P.so"; printf '0.57.0-1\\nabc\\n' > "/home/$1/$L/$P.so.builtfor"
    /usr/bin/chown -R "$2:$3" "/home/$1"
}
rebuild() { local rc=0; /usr/bin/timeout 20 bash /opt/mainstream/$P/rebuild.sh 2>&1 || rc=$?; echo "rc=$rc"; }
show() { (cd "$1" && /usr/bin/find . -mindepth 1 -printf '%p %y %m %U:%G ' \\( -type f -exec /usr/bin/cat {} + -o -print \\) | /usr/bin/sort); }
files() { (cd "/home/$1/$L" && for f in * .[!.]*; do [[ ! -e $f ]] || /usr/bin/stat -c '%n %a %u:%g' "$f"; done); }
/usr/bin/mkdir /protected; printf 'root\\n' > "/protected/$P.so"; printf 'root\\n' > "/protected/$P.so.stale"
printf 'SECRET\\n' > "/protected/$P.so.builtfor"; /usr/bin/chmod 600 "/protected/$P.so.builtfor"
'''


def available():
    try:
        return subprocess.run([*NAMESPACE, 'bwrap', '--ro-bind', '/', '/', 'true'], capture_output=True).returncode == 0
    except FileNotFoundError:
        return False


@unittest.skipUnless(available(), 'needs bwrap, user namespaces and a subuid range')
class PluginRebuildTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = pathlib.Path(tmp.name)
        for name, body in STUBS.items():
            stub = self.tmp / name
            stub.write_text(f'#!/usr/bin/bash\n{body}\n')
            stub.chmod(0o755)
        self.tmp.chmod(0o755)
        (self.tmp / 'passwd').write_text(
            'root:x:0:0::/root:/bin/bash\nkiosk:x:900:900::/home/kiosk:/bin/bash\n'
            'alice:x:1000:1000::/home/alice:/bin/bash\nbob:x:1001:100::/home/bob:/bin/bash\n')

    def run_in(self, plugin, body):
        repo = {'hyprbars': 'hyprland-plugins', 'scrolloverview': 'scroll-overview'}[plugin]
        cmd = [*NAMESPACE, 'bwrap', '--unshare-net', '--unshare-pid', '--unshare-ipc', '--die-with-parent',
               '--ro-bind', '/usr', '/usr', '--symlink', 'usr/bin', '/bin', '--symlink', 'usr/lib', '/lib',
               '--symlink', 'usr/lib', '/lib64', '--proc', '/proc', '--dev', '/dev', '--perms', '1777', '--tmpfs', '/tmp',
               '--tmpfs', '/home', '--tmpfs', '/var', '--perms', '0777', '--dir', '/state',
               '--ro-bind', str(self.tmp), '/stubs', '--ro-bind', str(self.tmp / 'passwd'), '/etc/passwd']
        for name in ('hyprbars', 'scrolloverview'):
            cmd += ['--ro-bind', str(SCRIPTS / f'{name}-rebuild.sh'), f'/opt/mainstream/{name}/rebuild.sh']
        cmd += ['--ro-bind-try', str(SCRIPTS / 'helper-common.sh'), '/opt/mainstream/helper-common.sh',
                '--clearenv', '--setenv', 'PATH', '/stubs:/usr/bin', '--chdir', '/', 'bash', '-uc',
                f'umask 022; echo {plugin} > /state/plugin; echo {repo} > /state/repo\n{SETUP}\n{body}']
        out = subprocess.run(cmd, capture_output=True, text=True, timeout=110)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        return out.stdout

    def each(self, body):
        return [(plugin, self.run_in(plugin, body)) for plugin in ('hyprbars', 'scrolloverview')]

    def test_two_accounts_are_updated_and_then_left_alone(self):
        for p, out in self.each('''home alice 1000 1000; home bob 1001 100; as 1001 /usr/bin/mv "/home/bob/$L/$P.so" "/home/bob/$L/$P.so.stale"
/usr/bin/mkdir -p "/var/lib/$P"; printf 'state=failed\\nhyprland_version=0.57.0-1\\n' > "/var/lib/$P/status"
rebuild; for u in alice bob; do files $u; /usr/bin/cat /home/$u/$L/$P.so{,.builtfor}; done; /usr/bin/head -n 3 "/var/lib/$P/status"
echo ====; rebuild; [[ -e /var/lib/$P/status ]] || echo cleared'''):
            first, second = out.split('====\n')
            for user, ids in (('alice', '1000:1000'), ('bob', '1001:100')):
                self.assertIn(f'Updated /home/{user}/.local/share/hyprland/plugins/{p}.so (owner: {user})', first)
                self.assertIn(f'{p}.so 755 {ids}\n{p}.so.builtfor 644 {ids}\nnew\n0.58.0-1\n{SHA}\n', first)
            self.assertIn('Done. 2 user(s) updated against Hyprland 0.58.0-1.', first)
            self.assertIn('rc=0', first)
            self.assertIn('state=recovered\nrecovered_from=0.57.0-1\nhyprland_version=0.58.0-1', first)
            self.assertIn('Already built from 1234567 against Hyprland 0.58.0-1', second)
            self.assertNotIn('Updated', second)
            self.assertIn('rc=0\ncleared', second)

    def test_a_plugin_for_another_version_is_set_aside_when_nothing_builds(self):
        for p, out in self.each('''home alice 1000 1000; home bob 1001 100; printf '0.58.0-1\\nabc\\n' > "/home/bob/$L/$P.so.builtfor"
touch /state/build-fails; rebuild; files alice; files bob; /usr/bin/cat "/var/lib/$P/status"'''):
            self.assertIn(f'quarantined /home/alice/.local/share/hyprland/plugins/{p}.so (built for 0.57.0-1, Hyprland is 0.58.0-1)', out)
            self.assertNotIn('quarantined /home/bob', out)
            self.assertIn(f'rc=0\n{p}.so.builtfor 644 1000:1000\n{p}.so.stale 644 1000:1000\n{p}.so 644 1001:100\n', out)
            self.assertIn('state=failed\nhyprland_version=0.58.0-1\n', out)
        for p, out in self.each('home alice 1000 1000; touch /state/no-network; rebuild'):
            self.assertIn('quarantined /home/alice', out)
            self.assertIn('rc=1', out)

    def test_a_folder_that_is_a_link_is_skipped(self):
        for p, out in self.each('''home alice 1000 1000; home bob 1001 100; show /protected > /state/before
as 1000 /usr/bin/mv /home/alice/$L /home/alice/away; as 1000 /usr/bin/ln -s /protected /home/alice/$L
rebuild; show /protected | /usr/bin/diff /state/before - && echo untouched'''):
            self.assertIn(f'Skipped /home/alice/.local/share/hyprland/plugins/{p}.so: its path goes through a link', out)
            self.assertIn('Updated /home/bob', out)
            self.assertIn('rc=0\nuntouched', out)

    def test_a_folder_swapped_during_the_run_leads_nowhere(self):
        for mode in ('', 'touch /state/build-fails'):
            with self.subTest(mode or 'write'):
                for _, out in self.each(f'{mode}\n' + '''show /protected > /state/before; /usr/bin/chmod 666 /state/before
for ((at = 1; at < 40; at++)); do
    /usr/bin/rm -rf /home/alice /state/armed /state/swapped; home alice 1000 1000
    for f in calls swap-at; do echo 0 > /state/$f; /usr/bin/chmod 666 /state/$f; done; echo $at > /state/swap-at
    rebuild > /state/log
    [[ -e /state/swapped ]] || break
    show /protected | /usr/bin/diff /state/before - || { echo "LANDED at $at"; break; }
done; echo "swaps=$((at - 1))"'''):
                    self.assertNotIn('LANDED', out)
                    self.assertGreaterEqual(int(out.split('swaps=')[1]), 4, out)

    def test_the_copy_setup_installs_finds_its_helper(self):
        for p, out in self.each('''home alice 1000 1000; /usr/bin/mkdir /state/lib
/usr/bin/cp /opt/mainstream/{$P/rebuild.sh,helper-common.sh} /state/lib; bash /state/lib/rebuild.sh'''):
            self.assertIn('Updated /home/alice', out)
        setup = (ROOT / 'sdata/subcmd-install/3.files.sh').read_text()
        for file in ('rebuild.sh', 'helper-common.sh'):
            self.assertIn(f'"/usr/local/lib/$name/{file}"', setup)

    def test_a_pipe_in_place_of_the_stamp_does_not_hang_the_run(self):
        for p, out in self.each('''home alice 1000 1000; home bob 1001 100; cd /home/alice/$L; as 1000 /usr/bin/rm $P.so.builtfor
as 1000 /usr/bin/mkfifo $P.so.builtfor; rebuild; files alice; /usr/bin/timeout 1 /usr/bin/cat $P.so.builtfor || true'''):
            self.assertIn('Updated /home/bob', out)
            self.assertIn(f'rc=0\n{p}.so 755 1000:1000\n{p}.so.builtfor 644 1000:1000\n0.58.0-1\n', out)

    def test_a_stamp_that_leads_to_a_file_of_root_is_not_read_out(self):
        for p, out in self.each('''home alice 1000 1000; touch /state/build-fails
as 1000 /usr/bin/ln -sfT /protected/$P.so.builtfor /home/alice/$L/$P.so.builtfor; rebuild'''):
            self.assertIn('(built for unknown, Hyprland is 0.58.0-1)', out)
            self.assertNotIn('SECRET', out)

    def test_a_stalled_account_does_not_hold_up_the_others(self):
        for p, out in self.each('home alice 1000 1000; home bob 1001 100; touch /state/stall; rebuild; files alice'):
            self.assertIn(f'Skipped /home/alice/.local/share/hyprland/plugins/{p}.so: its account took too long to answer', out)
            self.assertIn('Updated /home/bob', out)
            self.assertIn('Done. 1 user(s) updated', out)
            self.assertIn(f'rc=0\n{p}.so 644 1000:1000\n{p}.so.builtfor 644 1000:1000\n', out)

    def test_a_folder_that_cannot_be_written_fails_the_run_after_the_others(self):
        # The build itself worked, so an earlier failed one is over for the whole PC.
        for p, out in self.each('''home alice 1000 1000; home bob 1001 100; as 1000 /usr/bin/chmod 555 /home/alice/$L
/usr/bin/mkdir -p "/var/lib/$P"; printf 'state=failed\\nhyprland_version=0.57.0-1\\n' > "/var/lib/$P/status"
rebuild; files alice; /usr/bin/head -n 1 "/var/lib/$P/status"; rebuild > /dev/null; [[ -e /var/lib/$P/status ]] || echo cleared'''):
            self.assertRegex(out, rf'ERROR: could not write /home/alice/.local/share/hyprland/plugins/{p}.so \(mktemp: .*Permission denied\)\n')
            self.assertIn('Updated /home/bob', out)
            self.assertIn('rc=1', out)
            self.assertTrue(out.endswith('state=recovered\ncleared\n'), out)

    def test_the_reason_an_account_gives_is_one_short_clean_line(self):
        for p, out in self.each('''home alice 1000 1000; home bob 1001 100; rebuild > /dev/null; home alice 1000 1000
printf '#!/usr/bin/bash\\n[[ $EUID != 1000 ]] || { printf "\\\\e[31mred\\\\xe2\\\\x80\\\\xae%%0500d\\\\nNEXT\\\\n" 7 >&2; for i in {1..9999}; do echo NEXT; done >&2; exit 1; }\\nexec /usr/bin/mktemp "$@"\\n' > /state/mktemp
/usr/bin/chmod 755 /state/mktemp; PATH=/state:$PATH; rebuild'''):
            line = next(line for line in out.splitlines() if 'could not write' in line)
            self.assertIn('.so (?[31mred???000', line)
            self.assertLess(len(line), 400)
            self.assertNotIn('NEXT', out)
            self.assertNotIn('too long', out)

    def test_root_keeps_a_stamp_beside_its_own_build(self):
        for p, out in self.each('''home alice 1000 1000; rebuild; F=$(/usr/bin/find /var/cache/$P/src -name $P.so.builtfor); file=$F
/usr/bin/cat "$F"; echo old > "/home/alice/$L/$P.so.builtfor"; touch /state/build-fails; rebuild; [[ -e $F ]] || echo dropped'''):
            self.assertIn(f'0.58.0-1\n{SHA}\n', out)
            self.assertTrue(out.endswith('dropped\n'), out)

    def test_homes_of_root_and_system_accounts_are_skipped(self):
        for p, out in self.each('''home admin 0 0; home kiosk 900 900; rebuild; home alice 1000 1000; rebuild
/usr/bin/cat /home/{admin,kiosk,alice}/$L/$P.so'''):
            self.assertIn(f'No user has {p}.so installed', out)
            self.assertIn('Done. 1 user(s) updated', out)
            self.assertTrue(out.endswith('old\nold\nnew\n'), out)


if __name__ == '__main__':
    unittest.main()
