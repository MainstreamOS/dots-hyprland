.pragma library

// When automatic updates are due. A slot is one weekly occurrence of a weekday and a
// time of day in local time, held as a single epoch value. The calendar fields go
// through Date's own local-time rules, so a time the clock skips or repeats on a
// daylight saving change still lands exactly once that day.

// How long before a slot its notice goes out.
var leadMs = 60 * 60 * 1000;

function frequencyOf(frequency) {
    return frequency === "once" ? "once" : "twice";
}

function dayOf(day) {
    const n = Math.floor(Number(day));
    return isNaN(n) ? 1 : ((n % 7) + 7) % 7;
}

function timeOf(text) {
    const parts = String(text === undefined || text === null ? "" : text).split(":");
    const hour = parseInt(parts[0], 10);
    const minute = parseInt(parts[1], 10);
    if (isNaN(hour) || isNaN(minute) || hour < 0 || hour > 23 || minute < 0 || minute > 59)
        return { hour: 12, minute: 0 };
    return { hour: hour, minute: minute };
}

// Twice a week is the chosen day and the one three days after it.
function days(frequency, day) {
    const first = dayOf(day);
    return frequencyOf(frequency) === "once" ? [first] : [first, (first + 3) % 7];
}

// A schedule as auto-update-setup keeps it, or null when a part is missing or malformed.
function parse(frequency, day, time) {
    if ((frequency !== "twice" && frequency !== "once") || !/^[0-6]$/.test(String(day))
            || !/^([01][0-9]|2[0-3]):[0-5][0-9]$/.test(String(time)))
        return null;
    return { frequency: frequency, day: parseInt(day, 10), time: time };
}

// The arguments auto-update-setup takes for a schedule: FREQUENCY DAY HH:MM.
function args(frequency, day, time) {
    const at = timeOf(time);
    return [frequencyOf(frequency), String(dayOf(day)),
        String(at.hour).padStart(2, "0") + ":" + String(at.minute).padStart(2, "0")];
}

// Names a schedule, so a change to it can be told from a restart of the shell.
function key(frequency, day, time) {
    const at = timeOf(time);
    return frequencyOf(frequency) + "|" + dayOf(day) + "|"
        + String(at.hour).padStart(2, "0") + ":" + String(at.minute).padStart(2, "0");
}

// The slot on the calendar day `offset` days from the one `from` falls on, or -1
// when that weekday is not one of the schedule's.
function slotOnDay(from, offset, wanted, at) {
    // Noon names the calendar day whatever the clock does around midnight.
    const day = new Date(from.getFullYear(), from.getMonth(), from.getDate() + offset, 12, 0, 0, 0);
    if (wanted.indexOf(day.getDay()) === -1)
        return -1;
    return new Date(day.getFullYear(), day.getMonth(), day.getDate(), at.hour, at.minute, 0, 0).getTime();
}

// The newest slot whose notice time (the slot less `lead`) is at or before `now`.
function dueSlot(now, frequency, day, time, lead) {
    const wanted = days(frequency, day);
    const at = timeOf(time);
    const from = new Date(now);
    const ahead = lead === undefined ? leadMs : lead;
    for (let offset = 1; offset >= -8; offset--) {
        const slot = slotOnDay(from, offset, wanted, at);
        if (slot >= 0 && slot - ahead <= now)
            return slot;
    }
    return 0;
}

// The first slot whose notice time is still ahead of `now`.
function nextSlot(now, frequency, day, time, lead) {
    const wanted = days(frequency, day);
    const at = timeOf(time);
    const from = new Date(now);
    const ahead = lead === undefined ? leadMs : lead;
    for (let offset = 0; offset <= 9; offset++) {
        const slot = slotOnDay(from, offset, wanted, at);
        if (slot >= 0 && slot - ahead > now)
            return slot;
    }
    return 0;
}
