#!/usr/bin/env python3
"""Adding and repairing an account runs as root over homes whose owners can change any path at any
moment. The real library and user-manager run here in a sealed namespace with its own /home, /etc,
/var and /usr/local, and whatever an account does, nothing root alone can read may come out. Needs
bwrap, git, rsync and a subuid range; PROVISION_DIR runs other copies of the two scripts."""
import concurrent.futures
import itertools
import os
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SCRIPTS = os.environ.get('PROVISION_DIR')
LIB = pathlib.Path(SCRIPTS, 'provision-user.sh') if SCRIPTS else ROOT / 'sdata/lib/provision-user.sh'
MANAGER = pathlib.Path(SCRIPTS, 'user-manager') if SCRIPTS else ROOT / 'sdata/polkit/user-manager'
PLUGINS = '.local/share/hyprland/plugins'
NAMESPACE = ['unshare', '--user', '--map-root-user', '--map-auto', '--mount']

STUBS = {
    # The desktop settings need a session and PAM, which are no part of this.
    'su': 'exit 0', 'dconf': 'exit 0', 'chsh': 'exit 0', 'chpasswd': 'cat >/dev/null', 'lastlog2': '[[ $1 == -C ]] || grep -s "^$2 " /state/logins',
    'pacman': '[[ $1 == -Q && $2 == hyprland ]] && echo "hyprland 0.58.0-1"',
    'systemctl': 'echo "$*" >> /state/systemctl; [[ $1 != cat || -e /state/units ]]',
    'findmnt': 'echo "{}"',
    'date': 'exec /usr/bin/date "$@"',
    # The same limits, sooner.
    'timeout': '[[ ! -e /state/quick ]] || exec /usr/bin/timeout -k 1 3 "${@:4}"; exec /usr/bin/timeout "$@"',
    # The call numbered in /state/swap-at finds alice's file or folder swapped for a link.
    'tick': '''[[ -e /state/swap-at ]] || exit 0
exec 9>/state/tick; /usr/bin/flock 9
n=$(($(</state/calls) + 1)); echo "$n" > /state/calls
(( n == $(</state/swap-at) )) || exit 0
as=(); (( EUID != 0 )) || as=(/usr/bin/setpriv --reuid=1000 --regid=1000 --clear-groups)
IFS=' ' read -r what to < /state/swap
"${as[@]}" /usr/bin/mv -T "$what" "$what.away" && "${as[@]}" /usr/bin/ln -s "$to" "$what" && echo yes > /state/swapped''',
} | {tool: f'/stubs/tick; exec /usr/bin/{tool} "$@"' for tool in
     ('stat', 'id', 'cat', 'head', 'rsync', 'tar', 'find', 'getent', 'setpriv', 'basename', 'dirname', 'rm', 'cp', 'realpath')}

SETUP = r'''
umask 022
L=.local/share/hyprland/plugins C=.cache/dots-hyprland OWN=/var/lib/mainstream/update/dots-hyprland
as() { local u=$1; shift; /usr/bin/setpriv --reuid="$u" --regid="$(/usr/bin/id -g "$u")" --clear-groups "$@"; }
# A release as a checkout has it: what is in it, a program, a link, and what a home never gets.
release() {  # release <folder> <text>
    /usr/bin/mkdir -p "$1"/dots/{.config/{quickshell/ii/tests,hypr/{hyprland,custom}},.local/{bin,share/hyprland/plugins}} "$1"/sdata/{lib,polkit,update}
    echo "$2" > "$1/dots/.config/quickshell/ii/shell.qml"; echo "$2" > "$1/dots/.config/hypr/hyprland.lua"
    echo '-- mine' > "$1/dots/.config/hypr/custom/execs.lua"; echo "$2" > "$1/dots/.local/bin/tool"; /usr/bin/chmod 755 "$1/dots/.local/bin/tool"
    echo test > "$1/dots/.config/quickshell/ii/tests/one"; echo "$2" > "$1/dots/.bashrc"; echo space > "$1/dots/.config/a name"
    /usr/bin/ln -s hypr/hyprland.lua "$1/dots/.config/link"
    /usr/bin/cp /src/provision-user.sh "$1/sdata/lib/"; /usr/bin/cp /src/user-manager "$1/sdata/polkit/"
    echo system > "$1/sdata/update/updatems-system"; echo updatems > "$1/sdata/update/updatems"
}
g() { git -c user.name=t -c user.email=t@t -c init.defaultBranch=mainstream "$@"; }
commit() { g -C "$1" init -q 2>/dev/null; g -C "$1" add -A && g -C "$1" commit -qm "${2:-one}"; }
clone() {  # clone <text> <release name>, in alice's home
    release "/home/alice/$C" "$1"; commit "/home/alice/$C"; echo "$2" > "/home/alice/$C/.updatems-applied-tag"
    /usr/bin/chown -R 1000:1000 /home/alice
}
own() {  # own <text>: root's copy, installed whole
    release "$OWN" "$1"; commit "$OWN"; g -C "$OWN" rev-parse HEAD > /var/lib/mainstream/update/system-commit
    /usr/bin/cp "$OWN"/sdata/update/{updatems-system,updatems} /usr/local/bin/
}
plugin() {  # plugin <user> <text> <version>
    /usr/bin/mkdir -p "/home/$1/$L"; echo "$2" > "/home/$1/$L/hyprbars.so"; printf '%s\nabc\n' "$3" > "/home/$1/$L/hyprbars.so.builtfor"
    /usr/bin/chmod 755 "/home/$1/$L/hyprbars.so"; /usr/bin/chown -R "$1:" "/home/$1"
}
provision() { local rc=0; PKEXEC_UID=${BY-1000} bash /usr/local/bin/user-manager provision "$1" >/state/out 2>&1 </dev/null || rc=$?; echo "rc=$rc"; }
create() { local rc=0; echo pw | PKEXEC_UID=${BY-1000} bash /usr/local/bin/user-manager create "$1" "Some One" >/state/out 2>&1 || rc=$?; echo "rc=$rc"; }
tree() { (cd "$1" && /usr/bin/find . \( -name .git -o -path ./.dotfiles-pending-user-setup \) -prune -o -printf '%P|%y%m|%U:%G|%l\n' | /usr/bin/sort); }
file() { /usr/bin/stat -c '%n %a %u:%g' "$1"; /usr/bin/cat "$1"; }
/usr/bin/mkdir -p /var/{log,tmp,lib/hyprland-plugins,lib/mainstream,cache} /etc/{skel/.config,modules-load.d} /usr/local/{lib,bin} /home/{alice,bob}
/usr/bin/chmod 1777 /var/tmp; echo 0.58.0-1 > /var/lib/hyprland-plugins/hyprland-version
/usr/bin/cp /src/provision-user.sh /usr/local/lib/mainstream-provision-user.sh; /usr/bin/cp /src/user-manager /usr/local/bin/
echo old > /etc/skel/.config/left-over; echo skel > /etc/skel/.bashrc; /usr/bin/mkdir -p /etc/skel/$L
echo old > /etc/skel/$L/hyprbars.so; echo 0.57.0-1 > /etc/skel/$L/hyprbars.so.builtfor
/usr/bin/chown 1000:1000 /home/alice; /usr/bin/chown 1001:1001 /home/bob; /usr/bin/chmod 700 /home/{alice,bob}
/usr/bin/mkdir -m 700 /protected; echo SECRET > /protected/file; echo SECRET > /protected/shell.qml; /usr/bin/chmod 600 /protected/*
'''


def available():
    try:
        return subprocess.run([*NAMESPACE, 'bwrap', '--ro-bind', '/', '/', 'true'], capture_output=True).returncode == 0
    except FileNotFoundError:
        return False


@unittest.skipUnless(available(), 'needs bwrap, user namespaces and a subuid range')
class ProvisionUserTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = pathlib.Path(tmp.name)
        (self.tmp / 'stubs').mkdir()
        (self.tmp / 'etc').mkdir()
        for name, body in STUBS.items():
            stub = self.tmp / 'stubs' / name
            stub.write_text(f'#!/usr/bin/bash\n{body}\n')
            stub.chmod(0o755)
        self.tmp.chmod(0o755)
        (self.tmp / 'etc/passwd').write_text('root:x:0:0::/root:/bin/bash\nalice:x:1000:1000::/home/alice:/bin/bash\n'
                                             'bob:x:1001:1001::/home/bob:/bin/bash\n')
        (self.tmp / 'etc/group').write_text('root:x:0:\nwheel:x:998:alice\nalice:x:1000:\nbob:x:1001:\n')
        for name in ('shadow', 'gshadow'):
            (self.tmp / 'etc' / name).write_text('')

    def run_in(self, body, lib=LIB, manager=MANAGER):
        cmd = [*NAMESPACE, 'bwrap', '--unshare-net', '--unshare-pid', '--unshare-ipc', '--die-with-parent',
               '--ro-bind', '/usr', '/usr', '--symlink', 'usr/bin', '/bin', '--symlink', 'usr/lib', '/lib',
               '--symlink', 'usr/lib', '/lib64', '--proc', '/proc', '--dev', '/dev', '--perms', '1777', '--tmpfs', '/tmp',
               '--tmpfs', '/usr/local', '--tmpfs', '/home', '--tmpfs', '/var', '--perms', '0700', '--dir', '/root',
               '--perms', '0777', '--dir', '/state', '--tmpfs', '/etc', '--ro-bind', str(self.tmp / 'stubs'), '/stubs',
               '--ro-bind', str(self.tmp / 'etc'), '/etc-src', '--ro-bind', '/etc/login.defs', '/etc/login.defs',
               '--ro-bind', str(lib), '/src/provision-user.sh', '--ro-bind', str(manager), '/src/user-manager',
               '--clearenv', '--setenv', 'PATH', '/stubs:/usr/bin', '--setenv', 'HOME', '/root', '--chdir', '/root', 'bash', '-uc',
               f'/usr/bin/cp /etc-src/* /etc/\n{SETUP}\n{body}']
        out = subprocess.run(cmd, capture_output=True, text=True, timeout=110)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        return out.stdout

    def test_a_new_account_gets_the_release_from_the_clone(self):
        out = self.run_in('''clone new 5.0.0; plugin alice good 0.58.0-1; echo old > /etc/skel/.config/gone; create sam
tree /home/sam; echo ====; tree /etc/skel; echo ====; /usr/bin/cat /home/sam/{.local/state/mainstream/dotfiles-tag,.config/hypr/hyprland.lua}
ls -A /var/tmp /tmp''')
        home, skel, rest = out.split('====\n')
        files = [('', 'd755', ''), ('.bashrc', 'f644', ''), ('.config', 'd755', ''), ('.config/a name', 'f644', ''), ('.config/hypr', 'd755', ''),
                 ('.config/hypr/custom', 'd755', ''), ('.config/hypr/custom/execs.lua', 'f644', ''), ('.config/hypr/hyprland', 'd755', ''),
                 ('.config/hypr/hyprland.lua', 'f644', ''), ('.config/link', 'l777', 'hypr/hyprland.lua'), ('.config/quickshell', 'd755', ''),
                 ('.config/quickshell/ii', 'd755', ''), ('.config/quickshell/ii/shell.qml', 'f644', ''), ('.local', 'd755', ''),
                 ('.local/bin', 'd755', ''), ('.local/bin/tool', 'f755', ''), ('.local/share', 'd755', ''), ('.local/share/hyprland', 'd755', ''),
                 (PLUGINS, 'd755', ''), (f'{PLUGINS}/hyprbars.so.builtfor', 'f644', '')]
        account = [(f'{PLUGINS}/hyprbars.so', 'f755', ''), ('.local/state', 'd755', ''), ('.local/state/mainstream', 'd755', ''),
                   ('.local/state/mainstream/dotfiles-tag', 'f644', '')]
        self.assertEqual(sorted(home.splitlines()), sorted(['rc=0'] + [f'{path}|{mode}|1002:1002|{to}' for path, mode, to in files + account]))
        # The plugin of an image is one no home should run as it is.
        files.append((f'{PLUGINS}/hyprbars.so', 'f644', ''))
        self.assertEqual(sorted(skel.splitlines()), sorted(f'{path}|{mode}|0:0|{to}' for path, mode, to in files))
        self.assertEqual(rest, '5.0.0\nnew\n/tmp:\n\n/var/tmp:\n')

    def test_a_repair_keeps_what_the_account_has(self):
        out = self.run_in('''clone new 5.0.0; plugin alice good 0.58.0-1; plugin bob old 0.57.0-1; as 1001 /usr/bin/mkdir /home/bob/.config
echo mine | as 1001 tee /home/bob/.config/mine >/dev/null; /usr/bin/chmod 600 /home/bob/.config/mine; provision bob; cd /home/bob
file .config/mine; file .config/hypr/hyprland.lua; file $L/hyprbars.so; /usr/bin/cat $L/hyprbars.so.builtfor; ls $L
echo ====; echo "bob today" > /state/logins; echo changed > .config/hypr/hyprland.lua; provision bob; file .config/hypr/hyprland.lua''')
        first, used = out.split('====\n')
        self.assertEqual(first, 'rc=0\n.config/mine 600 1001:1001\nmine\n.config/hypr/hyprland.lua 644 1001:1001\nnew\n'
                                f'{PLUGINS}/hyprbars.so 755 1001:1001\ngood\n0.58.0-1\nabc\nhyprbars.so\nhyprbars.so.builtfor\n')
        self.assertEqual(used, 'rc=0\n.config/hypr/hyprland.lua 644 1001:1001\nchanged\n')

    def test_a_home_kept_from_an_earlier_account_is_set_up(self):
        out = self.run_in('''clone new 5.0.0; /usr/bin/mkdir -m 700 /home/sam; echo kept > /home/sam/kept; create sam
file /home/sam/kept; file /home/sam/.config/hypr/hyprland.lua''')
        self.assertEqual(out, 'rc=0\n/home/sam/kept 644 1002:1002\nkept\n/home/sam/.config/hypr/hyprland.lua 644 1002:1002\nnew\n')

    def test_the_copy_of_root_comes_before_any_clone(self):
        out = self.run_in('''own release; clone changed 9.9.9; g -C "$OWN" rev-parse --short HEAD; create sam
/usr/bin/cat /home/sam/{.config/hypr/hyprland.lua,.local/state/mainstream/dotfiles-tag} /etc/skel/.config/hypr/hyprland.lua
file /home/sam/.local/bin/tool
g -C "$OWN" tag 5.0.0; g -C "$OWN" tag 5.0.1; g -C "$OWN" tag other; provision bob; /usr/bin/cat /home/bob/.local/state/mainstream/dotfiles-tag''')
        sha = out.split('\n')[0]
        self.assertEqual(out, f'{sha}\nrc=0\nrelease\nedge-{sha}\nrelease\n/home/sam/.local/bin/tool 755 1002:1002\nrelease\nrc=0\n5.0.1\n')

    def test_a_copy_of_root_this_pc_does_not_run_is_left_alone(self):
        for name, change in {
            'an update that stopped after the checkout': 'echo next > "$OWN/dots/.config/hypr/hyprland.lua"; commit "$OWN" two',
            'an update that stopped during the checkout': 'echo next > "$OWN/dots/.config/hypr/hyprland.lua"',
            'an update at work': 'touch "$OWN/.git/index.lock"',
            'setup installed another release': 'echo other > /usr/local/bin/updatems',
            'no stamp': '/usr/bin/rm /var/lib/mainstream/update/system-commit',
        }.items():
            with self.subTest(name):
                out = self.run_in(f'''own release; clone clone edge-1a2b3c4d5; {change}; create sam
/usr/bin/cat /home/sam/{{.config/hypr/hyprland.lua,.local/state/mainstream/dotfiles-tag}}''')
                self.assertEqual(out, 'rc=0\nclone\nedge-1a2b3c4d5\n')

    def test_an_edge_copy_behind_the_clone_is_what_the_system_runs(self):
        out = self.run_in('''own system; clone ahead edge-1a2b3c4d5; create sam; /usr/bin/cat /home/sam/.config/hypr/hyprland.lua''')
        self.assertEqual(out, 'rc=0\nsystem\n')

    def test_without_any_copy_the_home_stays_as_skel_left_it(self):
        out = self.run_in('''echo 5.0.0 > /var/lib/mainstream/system-applied-tag; create sam; ls -A /home/sam/.config
/usr/bin/cat /home/sam/.local/state/mainstream/dotfiles-tag; provision bob; ls -A /home/bob''')
        self.assertEqual(out, 'rc=0\nleft-over\n5.0.0\nrc=0\n.dotfiles-pending-user-setup\n')

    def test_a_clone_a_standard_account_holds_is_not_used(self):
        out = self.run_in('''release /home/bob/$C theirs; commit /home/bob/$C; plugin bob theirs 0.58.0-1; BY=1001 create sam
ls -A /home/sam/.config /home/sam/$L''')
        self.assertEqual(out, f'rc=0\n/home/sam/.config:\nleft-over\n\n/home/sam/{PLUGINS}:\nhyprbars.so.builtfor\nhyprbars.so.stale\n')

    def test_the_newest_clone_is_used_when_the_caller_has_none(self):
        out = self.run_in('''sed -i 's/alice$/alice,bob/' /etc/group; clone older 5.0.0; release /home/bob/$C newer; commit /home/bob/$C
/usr/bin/chown -R 1001:1001 /home/bob; /usr/bin/touch -d 2020-01-01 /home/alice/$C/.git; BY=0 create sam; /usr/bin/cat /home/sam/.config/hypr/hyprland.lua''')
        self.assertEqual(out, 'rc=0\nnewer\n')

    def test_only_plain_files_come_out_of_a_clone(self):
        out = self.run_in('''clone new 5.0.0; cd /home/alice/$C/dots; as 1000 /usr/bin/mkfifo pipe; as 1000 /usr/bin/ln -s /protected out
as 1000 /usr/bin/ln -s ../../../protected up; as 1000 /usr/bin/ln -s .config/../../.. through; as 1000 /usr/bin/ln -s . here
as 1000 /usr/bin/ln .bashrc twin; as 1000 /usr/bin/cp .bashrc setuid; as 1000 /usr/bin/chmod 4777 setuid; provision bob
cd /home/bob; ls -A | tr '\\n' ' '; file twin; file setuid; cd /etc/skel; ls -A | tr '\\n' ' ' ''')
        self.assertEqual(out, 'rc=0\n.config .dotfiles-pending-user-setup .local here setuid twin twin 644 1001:1001\nnew\n'
                              'setuid 755 1001:1001\nnew\n.bashrc .config .local here setuid twin ')

    def test_the_build_of_root_comes_before_one_from_a_home(self):
        out = self.run_in('''plugin alice theirs 0.58.0-1; plugin bob old 0.57.0-1; B=/var/cache/hyprbars/src/hyprbars; /usr/bin/mkdir -p $B
echo built > $B/hyprbars.so; printf '0.58.0-1\\ndef\\n' > $B/hyprbars.so.builtfor; provision bob; /usr/bin/cat /home/bob/$L/hyprbars.so{,.builtfor}
printf '0.57.0-1\\ndef\\n' > $B/hyprbars.so.builtfor; plugin bob old 0.57.0-1; provision bob; file /home/bob/$L/hyprbars.so''')
        self.assertEqual(out, f'rc=0\nbuilt\n0.58.0-1\ndef\nrc=0\n/home/bob/{PLUGINS}/hyprbars.so 755 1001:1001\ntheirs\n')

    def test_a_pipe_in_place_of_a_stamp_does_not_hang(self):
        for user, left in (('alice', 'hyprbars.so.builtfor hyprbars.so.stale'), ('bob', 'hyprbars.so hyprbars.so.builtfor')):
            with self.subTest(user):
                out = self.run_in(f'''plugin alice good 0.58.0-1; plugin bob old 0.57.0-1; touch /state/quick; /usr/bin/rm /home/{user}/$L/*.builtfor
as {user} /usr/bin/mkfifo /home/{user}/$L/hyprbars.so.builtfor
export PKEXEC_UID=1000; /usr/bin/timeout 40 bash /usr/local/bin/user-manager provision bob >/dev/null 2>&1; echo "rc=$?"; ls /home/bob/$L | tr '\\n' ' ' ''')
                self.assertEqual(out, f'rc=0\n{left} ')

    def test_the_installer_sets_up_the_first_account(self):
        # What post-install-system runs in the new system, where no copy or clone is there yet.
        out = self.run_in('''touch /usr/local/bin/dotfiles-first-login; release /tmp/r new; /usr/bin/cp -r /tmp/r/dots/. /home/bob; set -e
source /usr/local/lib/mainstream-provision-user.sh; warn() { echo "warn $*"; }; PROVISION_ADMIN=1 PROVISION_CJK_IME="" PROVISION_FAILED=""
{ _pu_step groups provision_groups bob; _pu_step own /usr/bin/chown -R bob:bob /home/bob; _pu_step desktop provision_desktop bob
_pu_step own /usr/bin/chown -R bob:bob /home/bob; _pu_step firstrun provision_first_run bob; } 2>/dev/null
echo "failed=$PROVISION_FAILED"; /usr/bin/id -nG bob | tr ' ' '\\n' | /usr/bin/sort | tr '\\n' ' '; tree /home/bob/.config/systemd; tree /home/bob/.config/autostart
ls -A /home/bob; grep -c dotfiles-first-login /home/bob/.config/hypr/custom/execs.lua; file /home/bob/.dotfiles-pending-user-setup''')
        self.assertIn('failed=\nbob i2c render video wheel user', out)
        self.assertIn('user/dotfiles-first-login.service|f644|1001:1001|', out)
        self.assertIn('dotfiles-first-login.desktop|f644|1001:1001|', out)
        self.assertIn('\n1\n/home/bob/.dotfiles-pending-user-setup 644 1001:1001\n', out)
        self.assertNotIn('warn', out)

    def test_a_link_put_in_place_at_any_step_leads_nowhere(self):
        # The swapped path, where it is made to lead, and the account being repaired.
        cases = [('$C/dots', '/protected', 'bob'), ('$C', '/protected', 'bob'), ('$C/.updatems-applied-tag', '/protected/tag', 'bob'),
                 ('$L/hyprbars.so', '/protected/file', 'bob'), ('$L/hyprbars.so.builtfor', '/protected/tag', 'bob'),
                 ('$L', '/protected', 'bob'), ('$L/hyprbars.so', '/protected/file', 'alice'), ('$L', '/protected', 'alice')]
        body = '''/usr/bin/mkdir -p /protected/dots/.config/quickshell/ii; /usr/bin/cp /protected/{shell.qml,dots/.config/quickshell/ii/}
/usr/bin/cp -r /protected/dots/.config /protected/; echo SECRET > /protected/.config/hyprbars.so; echo SECRET > /protected/hyprbars.so
printf '0.58.0-1\\nSECRET\\n' | tee /protected/hyprbars.so.builtfor > /protected/tag; source /usr/local/lib/mainstream-provision-user.sh
clone new 5.0.0; /usr/bin/cp -a /home /state/home; export PKEXEC_UID=1000
for ((at = FIRST; at < 150; at += 4)); do
    /usr/bin/rm -rf /home/{alice,bob} /state/{swapped,swap-at,calls}; /usr/bin/cp -a /state/home/. /home/
    plugin alice good 0.58.0-1; plugin bob old 0.57.0-1; [[ WHO != alice ]] || echo 0.57.0-1 > /home/alice/$L/hyprbars.so.builtfor
    [[ WHO != alice ]] || { sed -i 's/alice$/alice,bob/' /etc/group; plugin bob good 0.58.0-1; }
    echo "/home/alice/WHAT TO" > /state/swap; echo 0 > /state/calls; echo $at > /state/swap-at; /usr/bin/chmod 666 /state/{calls,swap-at}; > /state/tick; /usr/bin/chmod 666 /state/tick
    { provision_dotfiles WHO; provision_plugins WHO; } > /state/out 2>&1
    [[ -e /state/swapped ]] || break
    if grep -rs SECRET /home /etc/skel /state/out /var/log /var/tmp; then echo "LANDED at $at"; break; fi
done; echo "swaps=$at"'''
        def run(case):
            (what, to, who), first = case
            return case, self.run_in(body.replace('WHAT', what).replace('TO"', to + '"').replace('WHO', who).replace('FIRST', str(first)))
        with concurrent.futures.ThreadPoolExecutor(8) as pool:
            for case, out in pool.map(run, itertools.product(cases, (1, 2, 3, 4))):
                with self.subTest(case):
                    self.assertNotIn('LANDED', out)
                    self.assertGreater(int(out.split('swaps=')[1]), 8, out)

    def test_a_plugin_name_with_a_line_break_is_left_out(self):
        with tempfile.TemporaryDirectory() as tmp:
            for name in ('good.so', 'old.so.stale', 'x.so\n--host=other.so', '.hidden.so'):
                pathlib.Path(tmp, name).touch()
            names = LIB.read_text().split('_pu_plugin_names() {', 1)[1].split('\n}\n', 1)[0]
            out = subprocess.run(['bash', '-c', '_pu_read_as() { "${@:4}"; }\nnames() {' + names + '\n}\nnames me "$1"', '_', tmp],
                                 capture_output=True, text=True, timeout=20)
            self.assertEqual(out.stdout.split('\n'), ['good.so', 'old.so', ''], out.stderr)


if __name__ == '__main__':
    unittest.main()
