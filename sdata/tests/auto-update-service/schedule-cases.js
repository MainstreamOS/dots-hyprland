// Slot arithmetic checks for services/AutoUpdateSchedule.js, grouped by the time zone each
// needs. auto-update-schedule.test.cjs runs them under node, and the service test runs them
// in the shell's own engine. The two read a time the clock skips or repeats differently
// (an hour either way), so the daylight saving checks accept both.

var MIN = 60 * 1000;
var HOUR = 60 * MIN;
var DAY = 24 * HOUR;

function local(year, month, day, hour, minute) {
    return new Date(year, month - 1, day, hour, minute, 0, 0).getTime();
}

function utc(year, month, day, hour, minute) {
    return Date.UTC(year, month - 1, day, hour, minute, 0, 0);
}

function weekday(time) {
    return new Date(time).getDay();
}

function clock(time) {
    const date = new Date(time);
    return date.getHours() * 60 + date.getMinutes();
}

// What must hold at every moment, whatever the zone: the due slot's notice time has
// come, the next one's has not, and no slot lies between them.
function sweep(S, check, from, to, stepMs, frequency, day, time, strictClock) {
    const wanted = S.days(frequency, day);
    const at = S.timeOf(time);
    let failures = 0;
    let lastDue = 0;
    for (let now = from; now <= to && failures < 5; now += stepMs) {
        const due = S.dueSlot(now, frequency, day, time);
        const next = S.nextSlot(now, frequency, day, time);
        const gap = next - due;
        const days = Math.round(gap / DAY);
        let problem = "";
        if (!(due > 0 && next > 0))
            problem = "a slot is missing";
        else if (due - S.leadMs > now)
            problem = "the due slot's notice time is still ahead";
        else if (next - S.leadMs <= now)
            problem = "the next slot's notice time has passed";
        else if (Math.abs(gap - days * DAY) > HOUR)
            problem = "the slots are not whole days apart";
        else if (frequency === "once" ? days !== 7 : (days !== 3 && days !== 4))
            problem = `the slots are ${days} days apart`;
        else if (due < lastDue)
            problem = "the due slot went backwards";
        else if (strictClock && (wanted.indexOf(weekday(due)) === -1 || wanted.indexOf(weekday(next)) === -1))
            problem = "a slot is on the wrong day";
        else if (strictClock && (clock(due) !== at.hour * 60 + at.minute || clock(next) !== at.hour * 60 + at.minute))
            problem = "a slot is at the wrong time";
        if (problem !== "") {
            failures += 1;
            check(false, `${frequency} ${day} ${time} at ${new Date(now).toString()}: ${problem} (due ${new Date(due).toString()}, next ${new Date(next).toString()})`);
        }
        lastDue = due;
    }
    check(failures === 0, `${frequency} ${day} ${time}: every moment from ${new Date(from).toDateString()} to ${new Date(to).toDateString()} holds`);
}

function wholeYear(S, check) {
    // 59 minutes a step, so the steps drift across every minute of the hour.
    for (const frequency of ["twice", "once"]) {
        for (let day = 0; day < 7; day++)
            sweep(S, check, local(2026, 1, 1, 0, 0), local(2027, 1, 10, 0, 0), 59 * MIN, frequency, day, "12:00", true);
    }
    sweep(S, check, local(2026, 1, 1, 0, 0), local(2027, 1, 10, 0, 0), 59 * MIN, "twice", 6, "00:15", false);
    sweep(S, check, local(2026, 1, 1, 0, 0), local(2027, 1, 10, 0, 0), 59 * MIN, "twice", 0, "23:45", false);
    sweep(S, check, local(2026, 1, 1, 0, 0), local(2027, 1, 10, 0, 0), 59 * MIN, "once", 0, "02:30", false);
}

// The distinct due slots seen minute by minute across a stretch of time.
function dueSlots(S, from, to, frequency, day, time) {
    let seen = [];
    for (let now = from; now <= to; now += MIN) {
        const due = S.dueSlot(now, frequency, day, time);
        if (seen.length === 0 || seen[seen.length - 1] !== due)
            seen.push(due);
    }
    return seen;
}

var chicago = [
    {
        name: "the default schedule around its Monday slot",
        run: function (S, check) {
            const thursdayBefore = utc(2026, 12, 3, 18, 0);
            const monday = utc(2026, 12, 7, 18, 0);
            const thursday = utc(2026, 12, 10, 18, 0);
            check(local(2026, 12, 7, 12, 0) === monday, "noon on Monday 7 December 2026 is 18:00 UTC here");
            check(S.dueSlot(local(2026, 12, 7, 10, 59), "twice", 1, "12:00") === thursdayBefore, "a minute before the notice time, last Thursday's slot is the due one");
            check(S.nextSlot(local(2026, 12, 7, 10, 59), "twice", 1, "12:00") === monday, "and Monday's is next");
            check(S.dueSlot(local(2026, 12, 7, 11, 0), "twice", 1, "12:00") === monday, "at the notice time Monday's slot is due");
            check(S.nextSlot(local(2026, 12, 7, 11, 0), "twice", 1, "12:00") === thursday, "and Thursday's is next");
            check(S.dueSlot(local(2026, 12, 7, 23, 59), "twice", 1, "12:00") === monday, "it stays due for the rest of the day");
            check(S.dueSlot(local(2026, 12, 10, 11, 0), "twice", 1, "12:00") === thursday, "until Thursday's notice time");
        }
    },
    {
        name: "once a week",
        run: function (S, check) {
            check(S.dueSlot(local(2026, 12, 7, 10, 59), "once", 1, "12:00") === utc(2026, 11, 30, 18, 0), "before the notice time last week's slot is due");
            check(S.dueSlot(local(2026, 12, 7, 11, 0), "once", 1, "12:00") === utc(2026, 12, 7, 18, 0), "then this week's");
            check(S.nextSlot(local(2026, 12, 7, 11, 0), "once", 1, "12:00") === utc(2026, 12, 14, 18, 0), "and next week's is next");
            check(S.dueSlot(local(2026, 12, 10, 12, 0), "once", 1, "12:00") === utc(2026, 12, 7, 18, 0), "Thursday is not a slot once a week");
        }
    },
    {
        name: "the second day of twice a week wraps past Saturday",
        run: function (S, check) {
            const pairs = [[0, 3], [1, 4], [2, 5], [3, 6], [4, 0], [5, 1], [6, 2]];
            for (const pair of pairs) {
                const days = S.days("twice", pair[0]);
                check(days.length === 2 && days[0] === pair[0] && days[1] === pair[1], `day ${pair[0]} pairs with day ${pair[1]}`);
            }
            check(S.days("once", 4).length === 1 && S.days("once", 4)[0] === 4, "once a week is the one day");
            // Friday and Monday: on Saturday the Friday slot is due and Monday's is next.
            check(S.dueSlot(local(2026, 12, 12, 9, 0), "twice", 5, "12:00") === local(2026, 12, 11, 12, 0), "Friday's slot is due on Saturday");
            check(S.nextSlot(local(2026, 12, 12, 9, 0), "twice", 5, "12:00") === local(2026, 12, 14, 12, 0), "Monday's is next");
        }
    },
    {
        name: "a slot just after midnight is due from the evening before",
        run: function (S, check) {
            const slot = local(2026, 12, 7, 0, 15);
            check(S.dueSlot(local(2026, 12, 6, 23, 14), "once", 1, "00:15") === local(2026, 11, 30, 0, 15), "not yet at 23:14 on Sunday");
            check(S.dueSlot(local(2026, 12, 6, 23, 15), "once", 1, "00:15") === slot, "due at 23:15 on Sunday");
            check(S.nextSlot(local(2026, 12, 6, 23, 14), "once", 1, "00:15") === slot, "and next until then");
            // The year turns between a slot and its notice time.
            check(S.dueSlot(local(2026, 12, 31, 23, 30), "once", 5, "00:10") === local(2027, 1, 1, 0, 10), "and so across New Year");
        }
    },
    {
        name: "after weeks away only the newest slot is due",
        run: function (S, check) {
            const back = local(2026, 12, 28, 9, 0);
            const due = S.dueSlot(back, "twice", 1, "12:00");
            check(due === local(2026, 12, 24, 12, 0), "three weeks on, the due slot is last Thursday's");
            check(back - due < 7 * DAY, "never one from more than a week ago");
            check(S.dueSlot(local(2027, 6, 1, 9, 0), "once", 1, "12:00") === local(2027, 5, 31, 12, 0), "nor after half a year");
        }
    },
    {
        name: "settings that make no sense fall back to the defaults",
        run: function (S, check) {
            check(S.key("twice", 1, "12:00") === "twice|1|12:00", "the default key");
            check(S.key("once", 0, "7:5") === "once|0|07:05", "a time is written out in full");
            check(S.key("weekly", 9, "25:00") === "twice|2|12:00", "an unknown frequency is twice a week, a day wraps, a bad time is noon");
            check(S.key(undefined, undefined, undefined) === "twice|1|12:00", "nothing at all is the default");
            check(S.key("once", -1, "ab:cd") === "once|6|12:00", "a negative day wraps too");
            check(S.dueSlot(local(2026, 12, 7, 11, 0), "nonsense", "x", "") === local(2026, 12, 7, 12, 0), "and slots follow the same defaults");
        }
    },
    {
        name: "the lead can be left out of it",
        run: function (S, check) {
            check(S.dueSlot(local(2026, 12, 7, 11, 59), "twice", 1, "12:00", 0) === local(2026, 12, 3, 12, 0), "with no lead a slot is due at its own time");
            check(S.dueSlot(local(2026, 12, 7, 12, 0), "twice", 1, "12:00", 0) === local(2026, 12, 7, 12, 0), "and not before");
        }
    },
    {
        name: "every day and both frequencies through a year",
        run: wholeYear
    },
    {
        name: "the same moment in another zone (the Chicago side)",
        run: function (S, check) {
            const moment = utc(2026, 12, 7, 16, 30);
            check(S.dueSlot(moment, "twice", 1, "12:00") === utc(2026, 12, 3, 18, 0), "at 10:30 here Thursday's slot is due");
            check(S.nextSlot(moment, "twice", 1, "12:00") === utc(2026, 12, 7, 18, 0), "and Monday noon, 18:00 UTC, is next");
        }
    }
];

var losAngeles = [
    {
        name: "the same moment in another zone (the Los Angeles side)",
        run: function (S, check) {
            const moment = utc(2026, 12, 7, 16, 30);
            check(S.dueSlot(moment, "twice", 1, "12:00") === utc(2026, 12, 3, 20, 0), "at 08:30 here Thursday's slot is due");
            check(S.nextSlot(moment, "twice", 1, "12:00") === utc(2026, 12, 7, 20, 0), "and Monday noon, 20:00 UTC, is next");
            // A slot handled at noon in Chicago is an earlier moment than noon here, so after
            // travelling west the same day's slot is due again.
            check(S.dueSlot(utc(2026, 12, 7, 19, 0), "twice", 1, "12:00") > utc(2026, 12, 7, 18, 0), "Monday's slot here is later than Chicago's");
        }
    },
    {
        name: "every day and both frequencies through a year",
        run: wholeYear
    }
];

var newYork = [
    {
        name: "noon stays noon when the clocks go forward",
        run: function (S, check) {
            const before = S.dueSlot(local(2026, 3, 1, 13, 0), "once", 0, "12:00");
            const after = S.dueSlot(local(2026, 3, 8, 13, 0), "once", 0, "12:00");
            check(before === utc(2026, 3, 1, 17, 0), "the Sunday before is noon EST");
            check(after === utc(2026, 3, 8, 16, 0), "the Sunday of the change is noon EDT");
            check(after - before === 7 * DAY - HOUR, "which is an hour short of a week later");
        }
    },
    {
        name: "a time the clock skips still happens once",
        run: function (S, check) {
            // 02:30 on 8 March 2026 does not exist: 02:00 EST is followed by 03:00 EDT.
            const seen = dueSlots(S, local(2026, 3, 7, 12, 0), local(2026, 3, 9, 12, 0), "once", 0, "02:30");
            check(seen.length === 2, `two slots are due across the weekend, last week's and this one (${seen.length})`);
            check(seen[0] === utc(2026, 3, 1, 7, 30), "last week's is 02:30 EST");
            check(seen[1] === utc(2026, 3, 8, 6, 30) || seen[1] === utc(2026, 3, 8, 7, 30), "this week's is an hour to one side of the gap");
            sweep(S, check, local(2026, 3, 1, 0, 0), local(2026, 3, 16, 0, 0), MIN, "once", 0, "02:30", false);
        }
    },
    {
        name: "noon stays noon when the clocks go back",
        run: function (S, check) {
            const before = S.dueSlot(local(2026, 10, 25, 13, 0), "once", 0, "12:00");
            const after = S.dueSlot(local(2026, 11, 1, 13, 0), "once", 0, "12:00");
            check(before === utc(2026, 10, 25, 16, 0), "the Sunday before is noon EDT");
            check(after === utc(2026, 11, 1, 17, 0), "the Sunday of the change is noon EST");
            check(after - before === 7 * DAY + HOUR, "which is an hour more than a week later");
        }
    },
    {
        name: "a time the clock repeats still happens once",
        run: function (S, check) {
            // 01:30 on 1 November 2026 comes twice: 02:00 EDT is followed by 01:00 EST.
            const seen = dueSlots(S, utc(2026, 10, 31, 16, 0), utc(2026, 11, 2, 17, 0), "once", 0, "01:30");
            check(seen.length === 2, `two slots are due across the weekend, last week's and this one (${seen.length})`);
            check(seen[0] === utc(2026, 10, 25, 5, 30), "last week's is 01:30 EDT");
            check(seen[1] === utc(2026, 11, 1, 5, 30) || seen[1] === utc(2026, 11, 1, 6, 30), "this week's is one of the two 01:30s");
            sweep(S, check, utc(2026, 10, 25, 4, 0), utc(2026, 11, 9, 5, 0), MIN, "once", 0, "01:30", false);
        }
    },
    {
        name: "twice a week across both changes",
        run: function (S, check) {
            sweep(S, check, local(2026, 3, 1, 0, 0), local(2026, 3, 16, 0, 0), MIN, "twice", 0, "02:30", false);
            sweep(S, check, utc(2026, 10, 25, 4, 0), utc(2026, 11, 9, 5, 0), MIN, "twice", 4, "01:30", false);
        }
    },
    {
        name: "every day and both frequencies through a year",
        run: wholeYear
    }
];

var kolkata = [
    {
        name: "a zone half an hour off the hour",
        run: function (S, check) {
            check(S.dueSlot(utc(2026, 12, 7, 5, 30), "twice", 1, "12:00") === utc(2026, 12, 7, 6, 30), "noon here is 06:30 UTC, due from 05:30 UTC");
            check(S.dueSlot(utc(2026, 12, 7, 5, 29), "twice", 1, "12:00") === utc(2026, 12, 3, 6, 30), "and not a minute sooner");
        }
    },
    {
        name: "every day and both frequencies through a year",
        run: wholeYear
    }
];

var sydney = [
    {
        name: "daylight saving the other way round",
        run: function (S, check) {
            // Clocks go back on 5 April 2026 and forward on 4 October 2026.
            const autumn = S.dueSlot(local(2026, 4, 5, 13, 0), "once", 0, "12:00") - S.dueSlot(local(2026, 3, 29, 13, 0), "once", 0, "12:00");
            const spring = S.dueSlot(local(2026, 10, 4, 13, 0), "once", 0, "12:00") - S.dueSlot(local(2026, 9, 27, 13, 0), "once", 0, "12:00");
            check(autumn === 7 * DAY + HOUR, "an hour more than a week in April");
            check(spring === 7 * DAY - HOUR, "an hour less in October");
        }
    },
    {
        name: "every day and both frequencies through a year",
        run: wholeYear
    }
];

var groups = {
    "America/Chicago": chicago,
    "America/Los_Angeles": losAngeles,
    "America/New_York": newYork,
    "Asia/Kolkata": kolkata,
    "Australia/Sydney": sydney
};

// Minutes behind UTC in January, so a runner can tell that its zone took effect.
var januaryOffsets = {
    "America/Chicago": 360,
    "America/Los_Angeles": 480,
    "America/New_York": 300,
    "Asia/Kolkata": -330,
    "Australia/Sydney": -660
};

function zoneInEffect(zone) {
    return new Date(utc(2026, 1, 15, 12, 0)).getTimezoneOffset() === januaryOffsets[zone];
}
