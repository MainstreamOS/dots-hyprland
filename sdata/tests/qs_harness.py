"""What the offscreen Quickshell tests share: a copy of the shell, a PATH of stand-ins that
refuses to start when anything would resolve elsewhere, the sealed environment, and reading
what a case printed."""
from pathlib import Path
import os
import re
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[2]
SHELL = ROOT / 'dots/.config/quickshell/ii'
QS = shutil.which('qs', path='/usr/bin:/usr/local/bin')

# Plain tools the shell's scripts and the cases' own commands use.
REAL = ['bash', 'sh', 'cat', 'sed', 'awk', 'tail', 'head', 'stat', 'date', 'grep', 'rm', 'touch',
        'mkdir', 'dirname', 'readlink', 'sleep', 'env', 'tr', 'mv', 'cp', 'ls', 'basename',
        'find', 'whoami', 'printf', 'true', 'chmod']
TROUBLE = re.compile(r'WARN|ERROR|ReferenceError|TypeError|is not a type|not defined|Cannot ')


def sandbox_works():
    """Whether bubblewrap can make a sandbox here."""
    try:
        return subprocess.run(['bwrap', '--unshare-all', '--ro-bind', '/', '/', '--proc', '/proc', '--dev', '/dev', '/usr/bin/true'],
                              capture_output=True, timeout=10).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def executable(path, text):
    path.write_text(text)
    path.chmod(0o755)


def copy_shell(base):
    """A copy of the shell under base, without the two services that need a compositor."""
    tree = base / 'quickshell/ii'
    shutil.copytree(SHELL, tree, symlinks=True)
    # These two open a panel, which needs a compositor. Nothing here uses them.
    for name in ('Idle.qml', 'NotificationImageCache.qml'):
        (tree / 'services' / name).write_text('pragma Singleton\nimport Quickshell\n\nSingleton {}\n')
    return tree


def build_bin(base, real, stand_ins, guarded=()):
    """The only folder on PATH. stand_ins maps each name to a file to copy or a script's text.
    Refuses to go on when anything would resolve elsewhere."""
    bin_dir = base / 'bin'
    bin_dir.mkdir()
    for name in real:
        os.symlink(f'/usr/bin/{name}', bin_dir / name)
    for name, stand_in in stand_ins.items():
        if isinstance(stand_in, Path):
            shutil.copy(stand_in, bin_dir / name)
        else:
            executable(bin_dir / name, stand_in)
    for name in stand_ins:
        found = subprocess.run(['/usr/bin/bash', '-c', f'command -v {name}'], env={'PATH': str(bin_dir)},
                               capture_output=True, text=True).stdout.strip()
        if found != str(bin_dir / name) or (bin_dir / name).is_symlink():
            raise RuntimeError(f'{name} would run {found!r}, not its stand-in; nothing was started')
    for name in guarded:
        if not (bin_dir / name).is_file() or (bin_dir / name).is_symlink():
            raise RuntimeError(f'{name} has no stand-in; nothing was started')
    return bin_dir


def sealed_env(bin_dir, home, run, xdg=None, **extra):
    """No session or system bus, offscreen, and a home of its own. The XDG folders sit in
    home as usual, or side by side in xdg when given."""
    folders = ((xdg / 'config', xdg / 'state', xdg / 'cache', xdg / 'data') if xdg else
               (home / '.config', home / '.local/state', home / '.cache', home / '.local/share'))
    return {
        'PATH': str(bin_dir),
        'HOME': str(home),
        'XDG_CONFIG_HOME': str(folders[0]),
        'XDG_STATE_HOME': str(folders[1]),
        'XDG_CACHE_HOME': str(folders[2]),
        'XDG_DATA_HOME': str(folders[3]),
        'XDG_RUNTIME_DIR': str(run),
        'XDG_DATA_DIRS': '/usr/share',
        'QT_QPA_PLATFORM': 'offscreen',
        'DBUS_SYSTEM_BUS_ADDRESS': 'unix:path=/nonexistent',
        'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/nonexistent',
        'LANG': 'C.UTF-8',
        **extra,
    }


def run_qs(driver, env, timeout, out_file=None, stdin=subprocess.DEVNULL):
    """What Quickshell printed running driver. With out_file it goes into that file, since a
    pipe would be held open by whatever the case leaves running."""
    if out_file is None:
        try:
            return subprocess.run([QS, '-p', str(driver)], env=env, text=True, stdin=stdin,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout).stdout
        except subprocess.TimeoutExpired as late:
            return (late.stdout or b'').decode(errors='replace') + '\nTEST FAIL: Quickshell did not exit\n'
    with open(out_file, 'w+') as said:
        try:
            subprocess.run([QS, '-p', str(driver)], env=env, stdin=stdin, stdout=said,
                           stderr=subprocess.STDOUT, timeout=timeout)
            late = ''
        except subprocess.TimeoutExpired:
            late = '\nTEST FAIL: Quickshell did not exit\n'
        said.seek(0)
        return said.read() + late


def read_run(out, done, watched, trouble=TROUBLE, expected=None, label='the case '):
    """The lines a run printed, the problems in them, and whether the line `done` was among them."""
    lines = [re.sub(r'\x1b\[[0-9;]*m', '', line) for line in out.splitlines()]
    problems = [line.split('TEST ', 1)[1] for line in lines if 'TEST FAIL' in line]
    problems += [line.strip() for line in lines
                 if watched.search(line) and trouble.search(line) and 'TEST ' not in line
                 and not (expected and expected.search(line))]
    finished = [line for line in lines if done in line]
    if not finished:
        problems.append(f'{label}did not finish:\n' + '\n'.join(lines[-25:]))
    elif ' checks=0 ' in finished[0]:
        problems.append(f'{label}checked nothing')
    return lines, problems, bool(finished)


def logged(ctl, names=('refused.log',)):
    """A problem for each log a stand-in left behind."""
    return [f'{name}: ' + (ctl / name).read_text().strip() for name in names if (ctl / name).exists()]
