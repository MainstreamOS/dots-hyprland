#!/usr/bin/env -S\_/bin/sh\_-c\_"source\_\$(eval\_echo\_\$ILLOGICAL_IMPULSE_VIRTUAL_ENV)/bin/activate&&exec\_python\_-E\_"\$0"\_"\$@""
import argparse
import fcntl
import re
import os
import subprocess
import tempfile

# Values given with --set-lua are written through untouched, for the settings
# that are a table rather than a scalar: a gradient border is
# {colors={"rgba(..)","rgba(..)"},angle=45}, and Lua rejects the single-string
# form hyprlang accepts.
RAW_PREFIX = "\0lua:"


def format_value(value):
    """Format value: quote strings, leave numbers and booleans as-is"""
    if value.startswith(RAW_PREFIX):
        return value[len(RAW_PREFIX):]
    if value in ('true', 'false'):
        return value
    try:
        float(value)
        return value
    except ValueError:
        return f'"{value}"'


def format_key(part):
    """A key with a dot in it has to be a bracket string, not a bare name."""
    if re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*', part):
        return part
    return f'["{part}"]'


def build_nested_structure(key_parts, value):
    """Recursively build nested structure from key parts"""
    if len(key_parts) == 1:
        return f'{format_key(key_parts[0])}={format_value(value)}'
    else:
        return f'{format_key(key_parts[0])}={{{build_nested_structure(key_parts[1:], value)}}}'

def generate_config_line(key, value):
    """Generate hl.config line for given key and value"""
    key_parts = key.split(':')
    nested_structure = build_nested_structure(key_parts, value)
    return f'hl.config({{{nested_structure}}})\n'

def edit_hyprland_config(file_path, set_args, reset_args, live_eval=False):
    # Several shell features rewrite this file at once; without the lock the last writer drops
    # the others' edits. It is held through the apply, so Hyprland gets them in order.
    path = os.path.abspath(file_path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        _edit_hyprland_config(file_path, set_args, reset_args, live_eval)


def _edit_hyprland_config(file_path, set_args, reset_args, live_eval):
    if os.path.exists(file_path):
        with open(file_path, 'r') as file:
            lines = file.readlines()
    else:
        lines = []
    
    set_dict = {k: v for k, v in set_args} if set_args else {}
    reset_set = set(reset_args) if reset_args else set()
    
    new_lines = []
    found_keys = set()
    removed = False
    
    patterns = {}
    for k in list(set_dict.keys()) + list(reset_set):
        key_parts = k.split(':')
        main_key = key_parts[0]
        if len(key_parts) > 1:
            # Build pattern to match nested structure
            pattern_parts = [rf'\s*{re.escape(part)}\s*=' for part in key_parts]
            nested_pattern = '\{'.join(pattern_parts)
            patterns[k] = re.compile(rf'^\s*hl\.config\(\{{\s*{nested_pattern}')
        else:
            patterns[k] = re.compile(rf'^\s*hl\.config\(\{{\s*{re.escape(main_key)}\s*=')
        
    for line in lines:
        matched = False
        
        # Check if line matches a key to be reset
        for key in reset_set:
            if patterns[key].match(line):
                matched = True
                break
                
        if matched:
            removed = True
            continue
            
        # Check if line matches a key to be set
        for key, value in set_dict.items():
            if patterns[key].match(line):
                new_line = generate_config_line(key, value)
                new_lines.append(new_line)
                found_keys.add(key)
                matched = True
                break
                
        if matched:
            continue
            
        new_lines.append(line)
        
    if set_dict:
        for key, value in set_dict.items():
            if key not in found_keys:
                if new_lines and not new_lines[-1].endswith('\n'):
                    new_lines[-1] += '\n'
                new_lines.append(generate_config_line(key, value))
                
    # An edit that leaves the file as it was has nothing to write and nothing
    # for the compositor to pick up, and a reload makes every client
    # re-configure. Resetting keys that are already absent is the usual case.
    if "".join(new_lines) == "".join(lines):
        return

    dir_name = os.path.dirname(os.path.abspath(file_path))
    os.makedirs(dir_name, exist_ok=True)
    temp_path = None
    try:
        with tempfile.NamedTemporaryFile(mode='w', dir=dir_name, delete=False) as temp_file:
            temp_file.writelines(new_lines)
            temp_path = temp_file.name
        
        if os.path.exists(file_path):
            os.chmod(temp_path, os.stat(file_path).st_mode)
        else:
            os.chmod(temp_path, 0o644)
            
        os.replace(temp_path, file_path)
    except Exception as e:
        if temp_path and os.path.exists(temp_path):
            os.remove(temp_path)
        print(f"Error saving file: {e}")
        return

    # The compositor watches its config files by inode, and the atomic
    # replace above hands it a new one — whether it noticed depended on a
    # race between its re-watch and the next write. The writer applies its
    # own edit instead of hoping to be seen.
    #
    # With --eval, lines that only set values are handed over as they are,
    # which is all a reload would do with them. A removed key still needs the
    # reload, since only re-reading the config brings back what it overrode.
    try:
        pushed = False
        if live_eval and not removed and set_dict:
            chunk = " ".join(generate_config_line(k, v).strip() for k, v in set_dict.items())
            done = subprocess.run(["hyprctl", "eval", chunk], capture_output=True, text=True, timeout=10)
            pushed = done.returncode == 0 and "error" not in (done.stdout + done.stderr).lower()
        if not pushed:
            subprocess.run(["hyprctl", "reload"], capture_output=True, timeout=10)
    except (FileNotFoundError, subprocess.TimeoutExpired):
        pass
        
    for key in reset_set:
        print(f"Removed '{key}' from '{file_path}'")
    for key, value in set_dict.items():
        print(f"Updated '{file_path}' with {generate_config_line(key, value).strip()}")

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Edit a Hyprland config file. Subkeys use colon (:) for nesting.")
    parser.add_argument("--file", default="~/.config/hypr/hyprland.conf", help="Path to the Hyprland config file (default: ~/.config/hypr/hyprland.conf).")
    
    parser.add_argument("--set", nargs=2, action="append", metavar=("KEY", "VALUE"), help="Set a configuration key to a value.")
    parser.add_argument("--set-lua", nargs=2, action="append", metavar=("KEY", "LUA"), help="Set a key to a literal Lua value, such as a table.")
    parser.add_argument("--reset", action="append", metavar="KEY", help="Remove a configuration key.")
    parser.add_argument("--eval", action="store_true", help="Push values that were only set with hyprctl eval instead of a reload.")
    
    args = parser.parse_args()
    
    file_path = os.path.expanduser(args.file)
    
    raw_set_args = args.set or []
    reset_args = args.reset or []
    
    set_args = []
    for key, value in raw_set_args:
        if value == "[[EMPTY]]":
            reset_args.append(key)
        else:
            set_args.append((key, value))
    for key, value in (args.set_lua or []):
        set_args.append((key, RAW_PREFIX + value))
    
    if not set_args and not reset_args:
        print("Error: Must specify at least one key to set or reset.")
    else:
        edit_hyprland_config(file_path, set_args, reset_args, live_eval=args.eval)
        