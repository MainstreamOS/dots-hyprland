#!/usr/bin/env python3
# eds-events.py — dump upcoming calendar events from evolution-data-server as
# JSON for the sidebar calendar. Reads the same calendars GNOME Calendar
# shows (local ones and every online account added through Online Accounts),
# including expanded recurrences. Prints [] when EDS or its bindings are
# missing so the shell degrades gracefully on installs without the calendar
# bundle.
#
# Usage: eds-events.py [DAYS_BACK] [DAYS_FORWARD]   (defaults 45 120)
# Output: [{"date":"YYYY-MM-DD","title":str,"allDay":bool,
#           "start":"HH:MM"|null,"end":"HH:MM"|null,
#           "calendar":str,"color":"#RRGGBB"|null}, ...]

import json
import os
import sys
from datetime import datetime, timedelta


def _has_goa_accounts():
    cfg = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
    path = os.path.join(cfg, "goa-1.0", "accounts.conf")
    try:
        with open(path, "r", encoding="utf-8", errors="ignore") as f:
            return any(line.lstrip().startswith("[Account ") for line in f)
    except OSError:
        return False


def _keyring_is_unlocked():
    try:
        from gi.repository import Gio, GLib
        bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    except Exception:
        return False
    for obj_path in ("/org/freedesktop/secrets/aliases/default",
                     "/org/freedesktop/secrets/collection/login"):
        try:
            res = bus.call_sync(
                "org.freedesktop.secrets",
                obj_path,
                "org.freedesktop.DBus.Properties",
                "Get",
                GLib.Variant("(ss)", ("org.freedesktop.Secret.Collection", "Locked")),
                GLib.VariantType("(v)"),
                Gio.DBusCallFlags.NO_AUTO_START,
                2000,
                None,
            )
            return not bool(res.unpack()[0])
        except Exception:
            continue
    return False


def main():
    try:
        import gi
        gi.require_version("ECal", "2.0")
        gi.require_version("EDataServer", "1.2")
        gi.require_version("ICalGLib", "4.0")
        from gi.repository import ECal, EDataServer, ICalGLib  # noqa: F401
    except Exception:
        print("[]")
        return 0

    args = sys.argv[1:]
    do_sync = False
    require_unlocked = False
    while args and args[0].startswith("--"):
        flag = args.pop(0)
        if flag == "--sync":
            do_sync = True
        elif flag == "--if-unlocked":
            require_unlocked = True

    if require_unlocked and not do_sync and _has_goa_accounts() and not _keyring_is_unlocked():
        return 2

    def _int(value, default):
        try:
            return int(value)
        except Exception:
            return default

    days_back = _int(args[0], 45) if len(args) > 0 else 45
    days_forward = _int(args[1], 120) if len(args) > 1 else 120
    now = datetime.now()
    t0 = int((now - timedelta(days=days_back)).timestamp())
    t1 = int((now + timedelta(days=days_forward)).timestamp())

    try:
        registry = EDataServer.SourceRegistry.new_sync(None)
    except Exception:
        print("[]")
        return 0

    events = []

    def add_instance(summary, ical_start, ical_end, cal_name, cal_color):
        try:
            all_day = bool(ical_start.is_date())
            start_ts = ical_start.as_timet()
            end_ts = ical_end.as_timet() if ical_end else start_ts
            start_dt = datetime.fromtimestamp(start_ts)
            end_dt = datetime.fromtimestamp(end_ts)
            # all-day DTEND is exclusive; walk each covered day
            last = (end_dt - timedelta(seconds=1)) if all_day else end_dt
            day = start_dt.date()
            while day <= last.date():
                events.append({
                    "date": day.isoformat(),
                    "title": summary or "(untitled)",
                    "allDay": all_day,
                    "start": None if all_day else start_dt.strftime("%H:%M"),
                    "end": None if all_day else end_dt.strftime("%H:%M"),
                    "calendar": cal_name,
                    "color": cal_color,
                })
                day += timedelta(days=1)
        except Exception:
            pass

    for source in registry.list_enabled(EDataServer.SOURCE_EXTENSION_CALENDAR):
        try:
            ext = source.get_extension(EDataServer.SOURCE_EXTENSION_CALENDAR)
            cal_color = ext.get_color() if ext else None
            cal_name = source.get_display_name()
            client = ECal.Client.connect_sync(
                source, ECal.ClientSourceType.EVENTS, 3, None)
            if client is None:
                continue

            if do_sync:
                try:
                    if client.check_refresh_supported():
                        client.refresh_sync(None)
                except Exception:
                    pass

            def cb(comp, start, end, *_args, _n=cal_name, _c=cal_color):
                summary = None
                try:
                    if hasattr(comp, "get_summary"):
                        s = comp.get_summary()
                        summary = s.get_value() if hasattr(s, "get_value") else s
                    if summary is None and hasattr(comp, "get_icalcomponent"):
                        summary = comp.get_icalcomponent().get_summary()
                except Exception:
                    pass
                add_instance(summary, start, end, _n, _c)
                return True

            client.generate_instances_sync(t0, t1, None, cb)
        except Exception:
            continue

    print(json.dumps(events))
    return 0


sys.exit(main())
