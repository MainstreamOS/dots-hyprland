#!/usr/bin/env python3
"""Generate a Kvantum theme and KDE's colors from the Material You colors.

Counterpart to applycolor.sh's apply_term(): Qt apps take their widget
colors from the Kvantum style, which paints from a static SVG plus the
`[GeneralColors]` block of its kvconfig. Neither follows the wallpaper on
its own, so both are re-derived here from the generated palette.

Source is the generated `colors.json`, the palette of the desktop's own mode:

    "surface": "#141311",
    "primary": "#cac8ad",

Not `material_colors.scss`, which stays dark for the terminals in Light.

The stock MaterialAdw theme is the template and is never written to; the
recolored copy is emitted as a separate theme and selected in
kvantum.kvconfig, so every run re-derives from the same pristine source.

SVG mapping (MaterialAdw's own palette -> Material You roles):

    #0f1416 -> surface                  window/base background
    #151b1e -> surfaceContainer         raised background
    #343a3c -> surfaceContainerHighest  hovered/pressed background
    #3f484b -> surfaceVariant           borders, separators
    #84d2e7 -> primary                  accent (sliders, checks, focus)
    #cee7ef -> primaryFixed             accent highlight
    #b2cbd2 -> primaryFixedDim          accent, dimmed
    #bfc4eb -> primary                  links
    #acb1bc -> outline                  disabled accent
    #ffb4ab -> error                    error indicators

The template is a dark one. Its arrows and low-opacity tints are white, and
each widget's text is written out in a near white, so in Light those become
onSurface or nothing would show. Black is left alone: it is only shadows.

KDE apps draw some of their text and backgrounds from kdeglobals instead, so
its color groups follow along while it names the scheme Mainstream ships.
"""

import argparse
import json
import os
import re
import shutil
import sys
import tempfile

XDG_CONFIG_HOME = os.environ.get("XDG_CONFIG_HOME", os.path.expanduser("~/.config"))
XDG_STATE_HOME = os.environ.get("XDG_STATE_HOME", os.path.expanduser("~/.local/state"))
DEFAULT_COLORS = os.path.join(XDG_STATE_HOME, "quickshell/user/generated/colors.json")
DEFAULT_KVANTUM_DIR = os.path.join(XDG_CONFIG_HOME, "Kvantum")
DEFAULT_SOURCE_THEME = "MaterialAdw"
DEFAULT_OUTPUT_THEME = "MaterialYou"
DEFAULT_KDEGLOBALS = os.path.join(XDG_CONFIG_HOME, "kdeglobals")

GENERAL_COLORS = re.compile(r"^\[GeneralColors\]\n(?:[^\[\n][^\n]*\n|\n)*", re.M)
WIDGET_TEXT = re.compile(r"^(text\.(?:normal|focus|press|toggle)\.color=).*$", re.M)
TOGGLED_BUTTON = re.compile(r"^(\[PanelButton(?:Command|Tool)\]\n(?:[^\[\n][^\n]*\n)*?text\.toggle\.color=).*$", re.M)
THEME_KEY = re.compile(r"^theme=.*$", re.M)

SVG_MAP = {
    "#0f1416": "surface",
    "#151b1e": "surfaceContainer",
    "#343a3c": "surfaceContainerHighest",
    "#3f484b": "surfaceVariant",
    "#84d2e7": "primary",
    "#cee7ef": "primaryFixed",
    "#b2cbd2": "primaryFixedDim",
    "#bfc4eb": "primary",
    "#acb1bc": "outline",
    "#ffb4ab": "error",
}

PALETTE_MAP = [
    ("window.color", "surface"),
    ("base.color", "background"),
    ("alt.base.color", "surfaceContainer"),
    ("button.color", "surfaceContainer"),
    ("light.color", "surfaceContainer"),
    ("mid.light.color", "surfaceContainer"),
    ("dark.color", "surfaceVariant"),
    ("mid.color", "surfaceVariant"),
    ("highlight.color", "primary"),
    ("inactive.highlight.color", "primaryContainer"),
    ("text.color", "onSurface"),
    ("window.text.color", "onSurface"),
    ("button.text.color", "onSurface"),
    ("disabled.text.color", "outline"),
    ("tooltip.text.color", "onSurface"),
    ("highlight.text.color", "onPrimary"),
    ("link.color", "primary"),
    ("link.visited.color", "inversePrimary"),
    ("progress.indicator.text.color", "onSurface"),
]

KDE_SCHEME = re.compile(r"^\[General\]\n(?:(?!\[)[^\n]*\n)*?ColorScheme=MaterialYouDark$", re.M)

# Links, errors, warnings, successes and visited links, on a dark and on a light background.
KDE_SIGNALS = ("Link", "Negative", "Neutral", "Positive", "Visited")
KDE_ON_DARK = ("#8fc9fc", "#ffb3b4", "#fcb38a", "#00e479", "#ebb2ff")
KDE_ON_LIGHT = ("#004b73", "#920023", "#753400", "#005228", "#74009f")

# Section -> its two backgrounds, its text, and what differs from the others.
KDE_SECTIONS = {
    "Colors:Button": ("surfaceContainerHigh", "surfaceVariant", "onSurface", {}),
    "Colors:Complementary": ("surfaceContainer", "surface", "onSurfaceVariant", {}),
    "Colors:Header": ("surfaceContainer", "surfaceContainer", "onSurfaceVariant", {}),
    "Colors:Header][Inactive": ("surfaceContainer", "surfaceContainer", "onSurfaceVariant", {}),
    "Colors:Selection": ("primary", "primary", "onPrimary", {
        "DecorationHover": "secondary", "ForegroundActive": "onPrimary", "ForegroundInactive": "onPrimary"}),
    "Colors:Tooltip": ("surfaceContainer", "surfaceVariant", "onSurface", {}),
    "Colors:View": ("surface", "surfaceContainer", "onSurface", {"DecorationHover": "inversePrimary"}),
    "Colors:Window": ("surfaceContainer", "surfaceVariant", "onSurfaceVariant", {}),
}


def read_colors(path: str) -> dict:
    """Read colors.json into a {name: '#hex'} dict, surface_container as surfaceContainer."""
    with open(path, "r") as f:
        colors = json.load(f)
    return {re.sub(r"_([a-z])", lambda m: m.group(1).upper(), name): value for name, value in colors.items()}


def is_light(c: dict) -> bool:
    return sum(int(color_of(c, "surface")[i:i + 2], 16) for i in (1, 3, 5)) > 3 * 127


def color_of(c: dict, name: str) -> str:
    if name not in c:
        sys.exit(f"error: color '{name}' missing from {DEFAULT_COLORS}")
    return c[name].lower()


def build_svg(source: str, c: dict) -> str:
    for src, role in SVG_MAP.items():
        source = re.sub(re.escape(src), color_of(c, role), source, flags=re.I)
    if is_light(c):
        source = re.sub(r"#(?:ffffff|fff|dfdfdf)\b", color_of(c, "onSurface"), source, flags=re.I)
    return source


def build_kvconfig(source: str, c: dict) -> str:
    block = "[GeneralColors]\n"
    block += "".join(f"{key}={color_of(c, role)}\n" for key, role in PALETTE_MAP)
    result, n = GENERAL_COLORS.subn(block, source, count=1)
    if n == 0:
        sys.exit("error: no [GeneralColors] section in source kvconfig")
    if is_light(c):
        result = WIDGET_TEXT.sub(rf"\g<1>{color_of(c, 'onSurface')}", result)
        # A toggled button is filled with the accent.
        result = TOGGLED_BUTTON.sub(rf"\g<1>{color_of(c, 'onPrimary')}", result)
    return result


def kde_sections(c: dict) -> dict:
    """Every color kdeglobals gets, as {section: {key: '#hex'}}."""
    sections = {
        "ColorEffects:Disabled": {"Color": color_of(c, "surfaceContainer")},
        "ColorEffects:Inactive": {"Color": color_of(c, "surfaceContainerLowest")},
    }
    for section, (normal, alternate, text, other) in KDE_SECTIONS.items():
        roles = {
            "BackgroundNormal": normal, "BackgroundAlternate": alternate, "ForegroundNormal": text,
            "DecorationFocus": "primary", "DecorationHover": "primary",
            "ForegroundActive": "onSurface", "ForegroundInactive": "outline", **other,
        }
        keys = {key: color_of(c, role) for key, role in roles.items()}
        # A selection is filled with the accent, which is dark in Light and light in Dark.
        light = is_light(c) != (section == "Colors:Selection")
        keys.update((f"Foreground{name}", value) for name, value in zip(KDE_SIGNALS, KDE_ON_LIGHT if light else KDE_ON_DARK))
        sections[section] = keys
    return sections


def build_kdeglobals(source: str, c: dict) -> str:
    sections, keys, lines = kde_sections(c), {}, []
    for line in source.splitlines(keepends=True):
        if line.startswith("["):
            keys = sections.get(line.strip()[1:-1], {})
        key = line.partition("=")[0]
        lines.append(f"{key}={keys[key]}\n" if key in keys else line)
    return "".join(lines)


def update_kdeglobals(path: str, c: dict) -> None:
    """Only the scheme Mainstream ships: one picked in KDE's own settings stays."""
    path = os.path.realpath(path)
    for _ in range(3):
        try:
            with open(path, "r") as f:
                source = f.read()
        except OSError:
            return
        result = build_kdeglobals(source, c)
        if not KDE_SCHEME.search(source) or result == source:
            return
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".kdeglobals.")
        try:
            with os.fdopen(fd, "w") as f:
                f.write(result)
            shutil.copymode(path, tmp)
            # KDE apps keep their own settings in here too, so one saved meanwhile is read again.
            with open(path, "r") as f:
                if f.read() == source:
                    os.replace(tmp, path)
                    return
        finally:
            if os.path.exists(tmp):
                os.unlink(tmp)


def select_theme(path: str, theme: str) -> None:
    if os.path.isfile(path):
        with open(path, "r") as f:
            text = f.read()
        if THEME_KEY.search(text):
            text = THEME_KEY.sub(f"theme={theme}", text, count=1)
        else:
            text = text.rstrip("\n") + f"\ntheme={theme}\n"
    else:
        text = f"[General]\ntheme={theme}\n"
    with open(path, "w") as f:
        f.write(text)


def main():
    parser = argparse.ArgumentParser(description="Generate the Kvantum theme and KDE's colors from Material colors")
    parser.add_argument("--colors", default=DEFAULT_COLORS, help="path to colors.json")
    parser.add_argument("--kvantum-dir", default=DEFAULT_KVANTUM_DIR, help="Kvantum config directory")
    parser.add_argument("--source-theme", default=DEFAULT_SOURCE_THEME, help="template theme name")
    parser.add_argument("--output-theme", default=DEFAULT_OUTPUT_THEME, help="generated theme name")
    parser.add_argument("--kdeglobals", default=DEFAULT_KDEGLOBALS, help="KDE's settings file")
    parser.add_argument("--only-kde", action="store_true", help="Leave Kvantum alone")
    args = parser.parse_args()

    if not os.path.isfile(args.colors):
        sys.exit(f"error: color source not found: {args.colors}")
    colors = read_colors(args.colors)
    try:
        update_kdeglobals(args.kdeglobals, colors)
    except (OSError, UnicodeDecodeError) as e:
        print(f"KDE's colors were left as they are: {e}", file=sys.stderr)
    if args.only_kde:
        return

    src_dir = os.path.join(args.kvantum_dir, args.source_theme)
    src_svg = os.path.join(src_dir, f"{args.source_theme}.svg")
    src_kvconfig = os.path.join(src_dir, f"{args.source_theme}.kvconfig")
    for path in (src_svg, src_kvconfig):
        if not os.path.isfile(path):
            sys.exit(f"error: source theme file not found: {path}")

    with open(src_svg, "r") as f:
        svg = build_svg(f.read(), colors)
    with open(src_kvconfig, "r") as f:
        kvconfig = build_kvconfig(f.read(), colors)

    out_dir = os.path.join(args.kvantum_dir, args.output_theme)
    os.makedirs(out_dir, exist_ok=True)
    with open(os.path.join(out_dir, f"{args.output_theme}.svg"), "w") as f:
        f.write(svg)
    with open(os.path.join(out_dir, f"{args.output_theme}.kvconfig"), "w") as f:
        f.write(kvconfig)

    select_theme(os.path.join(args.kvantum_dir, "kvantum.kvconfig"), args.output_theme)


if __name__ == "__main__":
    main()
