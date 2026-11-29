#!/usr/bin/env python3
"""Fixtures for the updater's hold between the anti-cheat kernel's NVIDIA modules and
NVIDIA's userspace; does not run the privileged updater."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
source = (ROOT / 'sdata/update/mainstream-update-helper').read_text()
start = source.index('EAC_HOLD_ARGS=()\n')
end = source.index('\n}\n', source.index('eac_nvidia_holds() {')) + 3
FUNCTIONS = source[start:end]
notice_start = source.index('held_packages_notice() {')
NOTICE = source[notice_start:source.index('\n}\n', notice_start) + 3]

OPEN = 'mainstream-performance-eac-nvidia-open'
F580 = 'mainstream-performance-eac-nvidia-580xx'
KERNEL = 'mainstream-performance-eac'

# pacman answers from one file per package and database: Qi/<name> and Si/<name>, and
# a kernel's file list from Ql/<name>. -Qi with no name lists every installed package.
PACMAN = '''pacman() {
    local op=$1 name
    shift
    [[ ${1:-} == -- ]] && shift
    name=${1:-}
    case $op in
        -Qq) [[ -f "$FIX/Qi/$name" ]] && printf '%s\\n' "$name" ;;
        -Qi) if [[ -z $name ]]; then cat "$FIX"/Qi/*; else [[ -f "$FIX/Qi/$name" ]] && cat "$FIX/Qi/$name"; fi ;;
        -Qlq) [[ -f "$FIX/Qi/$name" ]] || return 1; [[ -f "$FIX/Ql/$name" ]] && cat "$FIX/Ql/$name"; return 0 ;;
        -Si) [[ -f "$FIX/Si/$name" ]] && cat "$FIX/Si/$name" ;;
        *) echo "unexpected pacman $op" >&2; return 99 ;;
    esac
}
'''


def info(name, version, depends=(), required_by=(), base=None):
    lines = [f'Name            : {name}', f'Version         : {version}']
    if base:
        lines.append(f'Base            : {base}')
    deps = list(depends) or ['None']
    # pacman wraps a long field onto indented lines.
    lines.append('Depends On      : ' + '  '.join(deps[:2]))
    for i in range(2, len(deps), 2):
        lines.append('                  ' + '  '.join(deps[i:i + 2]))
    lines.append('Required By     : ' + ('  '.join(required_by) or 'None'))
    lines.append('Installed Size  : 1.00 MiB')
    return '\n'.join(lines) + '\n\n'


def system(installed, offered, kernels=(), bases=None):
    """installed and offered map a name to (version, depends, required by); kernels are
    the installed packages that own a vmlinuz; bases maps a name to the base -Qi shows."""
    tmp = tempfile.TemporaryDirectory()
    for kind, table in (('Qi', installed), ('Si', offered)):
        d = Path(tmp.name) / kind
        d.mkdir()
        for name, (version, deps, req) in table.items():
            (d / name).write_text(info(name, version, deps, req, (bases or {}).get(name) if kind == 'Qi' else None))
    ql = Path(tmp.name) / 'Ql'
    ql.mkdir()
    for name in installed:
        files = ['/usr/bin/', f'/usr/share/doc/{name}/README']
        if name in kernels:
            files += ['/usr/lib/modules/7.3.9-arch1-1/', '/usr/lib/modules/7.3.9-arch1-1/vmlinuz']
        elif name.endswith('-headers'):
            files += ['/usr/lib/modules/7.3.9-arch1-1/build/vmlinux']
        (ql / name).write_text('\n'.join(files) + '\n')
    return tmp


def holds(installed, offered, kernels=(), bases=None):
    with system(installed, offered, kernels, bases) as fix:
        out = subprocess.run(['bash', '-uc',
            't() { printf "%s" "$1"; }\n' + PACMAN + FUNCTIONS
            + '\neac_nvidia_holds\nprintf "ARGS=%s\\n" "${EAC_HOLD_ARGS[*]}"'],
            capture_output=True, text=True, env={'FIX': fix, 'PATH': '/usr/bin:/bin'})
    lines = out.stdout.splitlines()
    args = next(line[5:] for line in lines if line.startswith('ARGS='))
    said = [line for line in lines if line.startswith('>>> ')]
    return args.split(), said, out.stderr


def open_system(utils='620.73.04-1', module_needs='620.73.04'):
    return {
        KERNEL: ('7.3.6-1', [], [OPEN]),
        OPEN: ('7.3.6-1', [f'{KERNEL}=7.3.6-1', f'nvidia-utils={module_needs}'], []),
        'nvidia-utils': (utils, ['libglvnd', 'egl-wayland'],
                         ['lib32-nvidia-utils', 'nvidia-open-dkms', 'nvidia-settings', OPEN]),
        'lib32-nvidia-utils': (utils, ['lib32-libglvnd', f'nvidia-utils={utils.rsplit("-", 1)[0]}'], []),
        'nvidia-open-dkms': (utils, ['dkms', f'nvidia-utils={utils.rsplit("-", 1)[0]}', 'libglvnd'], []),
        'nvidia-settings': (utils, ['nvidia-utils', 'gtk3'], []),
    }


def repo(utils='620.73.04-1', module_needs='620.73.04', kernel='7.3.6-1', with_module=True):
    table = {
        'nvidia-utils': (utils, [], []),
        KERNEL: (kernel, [], []),
    }
    if with_module:
        table[OPEN] = (kernel, [f'{KERNEL}={kernel}', f'nvidia-utils={module_needs}'], [])
    return table


class EacNvidiaHoldTests(unittest.TestCase):
    def test_no_module_package_no_hold(self):
        installed = open_system()
        del installed[OPEN]
        args, said, err = holds(installed, repo(utils='621.10.01-1', module_needs='620.73.04'))
        self.assertEqual((args, said, err), ([], [], ''))

    def test_matching_pair_no_hold(self):
        self.assertEqual(holds(open_system(), repo())[:2], ([], []))

    def test_both_move_together_no_hold(self):
        args, said, _ = holds(open_system(), repo(utils='621.10.01-1', module_needs='621.10.01', kernel='7.3.6-2'))
        self.assertEqual((args, said), ([], []))

    def test_userspace_moved_on_alone_is_held(self):
        args, said, err = holds(open_system(), repo(utils='621.10.01-1', module_needs='620.73.04'))
        self.assertEqual(err, '')
        self.assertEqual(args, ['--ignore', 'nvidia-utils', '--ignore', 'lib32-nvidia-utils',
                                '--ignore', 'nvidia-open-dkms'])
        self.assertEqual(said, [">>> The NVIDIA driver waits for the anti-cheat kernel's matching modules, "
                                "so it keeps its version in this update."])

    def test_userspace_held_while_modules_are_not_offered(self):
        args, _, _ = holds(open_system(), repo(utils='621.10.01-1', with_module=False))
        self.assertIn('nvidia-utils', args)
        self.assertNotIn(KERNEL, args)

    def test_modules_built_for_a_userspace_not_offered_hold_the_kernel(self):
        args, said, _ = holds(open_system(), repo(module_needs='621.10.01', kernel='7.3.7-1'))
        self.assertEqual(args, ['--ignore', KERNEL, '--ignore', OPEN])
        self.assertEqual(said, [">>> The anti-cheat kernel waits for the NVIDIA driver its modules are built for, "
                                "so it keeps its version in this update."])

    def test_both_sides_wait_when_neither_pairs(self):
        installed = open_system()
        installed[f'{KERNEL}-headers'] = ('7.3.6-1', [], [])
        args, said, _ = holds(installed, repo(utils='621.10.01-1', module_needs='622.00.01'))
        self.assertEqual(args[:2], ['--ignore', 'nvidia-utils'])
        self.assertEqual(args[-6:], ['--ignore', KERNEL, '--ignore', f'{KERNEL}-headers', '--ignore', OPEN])
        self.assertEqual(len(said), 2)

    def test_release_in_the_dependency_is_exact(self):
        args, _, _ = holds(open_system(module_needs='620.73.04-1'), repo(utils='620.73.04-2', module_needs='620.73.04-1'))
        self.assertIn('nvidia-utils', args)
        self.assertEqual(holds(open_system(module_needs='620.73.04-1'), repo(module_needs='620.73.04-1'))[0], [])

    def test_580xx_modules_hold_their_own_userspace(self):
        installed = {
            KERNEL: ('7.3.6-1', [], [F580]),
            F580: ('7.3.6-1', [f'{KERNEL}=7.3.6-1', 'nvidia-580xx-utils=580.196.07'], []),
            'nvidia-580xx-utils': ('580.196.07-1', [], ['lib32-nvidia-580xx-utils', 'nvidia-580xx-dkms', F580]),
            'lib32-nvidia-580xx-utils': ('580.196.07-1', ['nvidia-580xx-utils=580.196.07'], []),
            'nvidia-580xx-dkms': ('580.196.07-1', ['nvidia-580xx-utils=580.196.07'], []),
        }
        offered = {
            'nvidia-580xx-utils': ('580.200.01-1', [], []),
            F580: ('7.3.6-1', [f'{KERNEL}=7.3.6-1', 'nvidia-580xx-utils=580.196.07'], []),
            # Arch's userspace moving on is nothing to this system.
            'nvidia-utils': ('630.10.01-1', [], []),
        }
        args, _, _ = holds(installed, offered)
        self.assertEqual(args, ['--ignore', 'nvidia-580xx-utils', '--ignore', 'lib32-nvidia-580xx-utils',
                                '--ignore', 'nvidia-580xx-dkms'])

    def test_siblings_without_a_version_dependency_are_held(self):
        installed = open_system()
        installed['opencl-nvidia'] = ('620.73.04-1', ['zlib'], [])
        installed['lib32-opencl-nvidia'] = ('620.73.04-1', ['lib32-zlib', 'lib32-gcc-libs'], [])
        args, _, _ = holds(installed, repo(utils='621.10.01-1', module_needs='620.73.04'))
        self.assertEqual(args, ['--ignore', 'nvidia-utils', '--ignore', 'lib32-nvidia-utils',
                                '--ignore', 'nvidia-open-dkms', '--ignore', 'opencl-nvidia',
                                '--ignore', 'lib32-opencl-nvidia'])

    def test_siblings_that_are_not_installed_are_not_named(self):
        args, _, _ = holds(open_system(), repo(utils='621.10.01-1', module_needs='620.73.04'))
        self.assertNotIn('opencl-nvidia', args)
        self.assertNotIn('lib32-opencl-nvidia', args)
        self.assertNotIn('nvidia-open', args)

    def test_siblings_are_not_held_while_the_pair_matches(self):
        installed = open_system()
        installed['opencl-nvidia'] = ('620.73.04-1', ['zlib'], [])
        self.assertEqual(holds(installed, repo())[0], [])

    def test_siblings_by_the_base_pacman_shows(self):
        installed = open_system()
        installed['nvidia-utils-extra'] = ('620.73.04-1', ['zlib'], [])
        installed['opencl-nvidia'] = ('620.73.04-1', ['zlib'], [])
        bases = {'nvidia-utils': 'nvidia-utils', 'nvidia-utils-extra': 'nvidia-utils',
                 'opencl-nvidia': 'nvidia-utils', 'nvidia-settings': 'nvidia-settings'}
        args, _, _ = holds(installed, repo(utils='621.10.01-1', module_needs='620.73.04'), bases=bases)
        self.assertIn('nvidia-utils-extra', args)
        self.assertIn('opencl-nvidia', args)
        self.assertNotIn('nvidia-settings', args)
        self.assertEqual(args.count('nvidia-utils'), 1)

    def test_580xx_siblings_are_held(self):
        installed = {
            KERNEL: ('7.3.6-1', [], [F580]),
            F580: ('7.3.6-1', [f'{KERNEL}=7.3.6-1', 'nvidia-580xx-utils=580.196.07'], []),
            'nvidia-580xx-utils': ('580.196.07-1', [], ['nvidia-580xx-dkms', F580]),
            'nvidia-580xx-dkms': ('580.196.07-1', ['nvidia-580xx-utils=580.196.07'], []),
            'opencl-nvidia-580xx': ('580.196.07-1', ['zlib'], []),
            'lib32-nvidia-580xx-utils': ('580.196.07-1', ['lib32-libglvnd'], []),
            'lib32-opencl-nvidia-580xx': ('580.196.07-1', ['lib32-zlib'], []),
            # Another family's sibling stays out of it.
            'opencl-nvidia': ('620.73.04-1', ['zlib'], []),
        }
        offered = {
            'nvidia-580xx-utils': ('580.200.01-1', [], []),
            F580: ('7.3.6-1', [f'{KERNEL}=7.3.6-1', 'nvidia-580xx-utils=580.196.07'], []),
        }
        args, _, _ = holds(installed, offered)
        self.assertEqual(args, ['--ignore', 'nvidia-580xx-utils', '--ignore', 'nvidia-580xx-dkms',
                                '--ignore', 'opencl-nvidia-580xx', '--ignore', 'lib32-nvidia-580xx-utils',
                                '--ignore', 'lib32-opencl-nvidia-580xx'])

    def test_prebuilt_module_holds_its_kernel_and_headers(self):
        installed = open_system()
        del installed['nvidia-open-dkms']
        installed['nvidia-open'] = ('620.73.04-3', ['linux', 'nvidia-utils=620.73.04', 'libglvnd'], [])
        installed['linux'] = ('7.3.9.arch1-1', ['coreutils', 'kmod'], ['nvidia-open'])
        installed['linux-headers'] = ('7.3.9.arch1-1', ['pahole'], [])
        installed['kmod'] = ('34-1', [], ['linux'])
        args, said, err = holds(installed, repo(utils='621.10.01-1', module_needs='620.73.04'), kernels={'linux'})
        self.assertEqual(err, '')
        self.assertEqual(args, ['--ignore', 'nvidia-utils', '--ignore', 'lib32-nvidia-utils',
                                '--ignore', 'nvidia-open', '--ignore', 'linux', '--ignore', 'linux-headers'])
        self.assertIn(">>> The kernel NVIDIA's driver is built for waits with it, so it keeps its version in this update.", said)
        self.assertNotIn('kmod', args)

    def test_kernel_without_headers_is_held_alone(self):
        installed = open_system()
        installed['nvidia-open-lts'] = ('620.73.04-1', ['linux-lts', 'nvidia-utils=620.73.04'], [])
        installed['linux-lts'] = ('6.18.9-1', [], ['nvidia-open-lts'])
        v, d, req = installed['nvidia-utils']
        installed['nvidia-utils'] = (v, d, req + ['nvidia-open-lts'])
        args, _, _ = holds(installed, repo(utils='621.10.01-1', module_needs='620.73.04'), kernels={'linux-lts'})
        self.assertIn('linux-lts', args)
        self.assertNotIn('linux-lts-headers', args)

    def test_versioned_or_non_kernel_dependencies_hold_no_kernel(self):
        installed = open_system()
        # A versioned dependency on a kernel is the module package's own business.
        installed['nvidia-open'] = ('620.73.04-3', ['linux=7.3.9.arch1-1', 'nvidia-utils=620.73.04'], [])
        installed['linux'] = ('7.3.9.arch1-1', [], [])
        args, said, _ = holds(installed, repo(utils='621.10.01-1', module_needs='620.73.04'), kernels={'linux'})
        self.assertNotIn('linux', args)
        self.assertEqual(len(said), 1)

    def test_580xx_dkms_holds_no_kernel(self):
        installed = {
            KERNEL: ('7.3.6-1', [], [F580]),
            F580: ('7.3.6-1', [f'{KERNEL}=7.3.6-1', 'nvidia-580xx-utils=580.196.07'], []),
            'nvidia-580xx-utils': ('580.196.07-1', [], ['nvidia-580xx-dkms', F580]),
            'nvidia-580xx-dkms': ('580.196.07-1', ['dkms', 'nvidia-580xx-utils=580.196.07'], []),
            'dkms': ('3.2-1', [], ['nvidia-580xx-dkms']),
            'linux': ('7.3.9.arch1-1', [], []),
            'linux-headers': ('7.3.9.arch1-1', [], []),
        }
        offered = {'nvidia-580xx-utils': ('580.200.01-1', [], []),
                   F580: ('7.3.6-1', [f'{KERNEL}=7.3.6-1', 'nvidia-580xx-utils=580.196.07'], [])}
        args, _, _ = holds(installed, offered, kernels={'linux'})
        self.assertEqual(args, ['--ignore', 'nvidia-580xx-utils', '--ignore', 'nvidia-580xx-dkms'])

    def test_580xx_prebuilt_module_holds_its_kernel(self):
        installed = {
            KERNEL: ('7.3.6-1', [], [F580]),
            F580: ('7.3.6-1', [f'{KERNEL}=7.3.6-1', 'nvidia-580xx-utils=580.196.07'], []),
            'nvidia-580xx-utils': ('580.196.07-1', [], ['nvidia-580xx-lts', F580]),
            'nvidia-580xx-lts': ('580.196.07-1', ['linux-lts', 'nvidia-580xx-utils=580.196.07'], []),
            'linux-lts': ('6.18.9-1', [], ['nvidia-580xx-lts']),
            'linux-lts-headers': ('6.18.9-1', [], []),
        }
        offered = {'nvidia-580xx-utils': ('580.200.01-1', [], []),
                   F580: ('7.3.6-1', [f'{KERNEL}=7.3.6-1', 'nvidia-580xx-utils=580.196.07'], [])}
        args, _, _ = holds(installed, offered, kernels={'linux-lts'})
        self.assertEqual(args, ['--ignore', 'nvidia-580xx-utils', '--ignore', 'nvidia-580xx-lts',
                                '--ignore', 'linux-lts', '--ignore', 'linux-lts-headers'])

    def test_own_holds_are_not_blamed_on_the_person(self):
        log = ('warning: nvidia-utils: ignoring package upgrade (620.73.04-1 => 621.10.01-1)\n'
               'warning: hyprland: ignoring package upgrade (1-1 => 2-1)\n'
               'error: failed to prepare transaction (could not satisfy dependencies)\n'
               ":: unable to satisfy dependency 'nvidia-utils=621.10.01' required by some-package\n")
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'pacman.log'
            path.write_text(log)
            script = ('t() { printf "%s" "$1"; }; tf() { printf "$@"; }; pacman() { :; }\n'
                      + NOTICE + '\nEAC_HOLD_ARGS=(--ignore nvidia-utils)\nheld_packages_notice "$1"')
            out = subprocess.run(['bash', '-uc', script, 'fixture', str(path)], capture_output=True, text=True,
                                 env={'PATH': '/usr/bin:/bin'}).stdout
        self.assertEqual(out, '')


if __name__ == '__main__': unittest.main()
