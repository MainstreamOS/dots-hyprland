"""Running the shipped Hyprland config in plain Lua against a stand-in for hl, so a check never
contacts the compositor."""
from pathlib import Path
import subprocess

CONFIG = Path(__file__).resolve().parents[2] / 'dots/.config'

# Any hl.* name is a callable that returns itself, so the whole config runs.
STUB = f'''
package.path = "{CONFIG}/hypr/?.lua;" .. package.path
local function anything()
    local t = {{}}
    return setmetatable(t, {{ __index = function() return t end, __call = function() return t end }})
end
hl = anything()
hl.get_config = function() return 1, nil end
'''


def lua(home, source):
    """What `source` prints when it runs after the stand-in, with home as HOME."""
    done = subprocess.run(['lua', '-'], input=STUB + source, text=True, capture_output=True,
                          env={'HOME': str(home), 'PATH': '/usr/bin:/bin'})
    if done.returncode:
        raise AssertionError(f'lua exited {done.returncode}:\n{done.stderr}')
    return done.stdout
