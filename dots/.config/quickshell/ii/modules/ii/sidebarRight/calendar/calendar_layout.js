// firstDay counts like Locale.firstDayOfWeek: 0 is Sunday, 1 is Monday.
// Translation is the singleton the importing file brings in.
function getWeekDays(firstDay) {
    const labels = [
        Translation.tr("Su@@weekday"),
        Translation.tr("Mo@@weekday"),
        Translation.tr("Tu@@weekday"),
        Translation.tr("We@@weekday"),
        Translation.tr("Th@@weekday"),
        Translation.tr("Fr@@weekday"),
        Translation.tr("Sa@@weekday"),
    ];
    return labels.map((_, i) => labels[(firstDay + i) % 7]);
}

// month is 1-based; Date carries 0 and 13 into the neighboring years.
function getDaysInMonth(year, month) {
    return new Date(year, month, 0).getDate();
}

function getDateInXMonthsTime(x) {
    var currentDate = new Date(); // Get the current date
    if (x == 0) return currentDate; // If x is 0, return the current date

    var targetMonth = currentDate.getMonth() + x; // Calculate the target month
    var targetYear = currentDate.getFullYear(); // Get the current year

    // Adjust the year and month if necessary
    targetYear += Math.floor(targetMonth / 12);
    targetMonth = (targetMonth % 12 + 12) % 12;

    // Create a new date object with the target year and month
    var targetDate = new Date(targetYear, targetMonth, 1);

    // Set the day to the last day of the month to get the desired date
    // targetDate.setDate(0);

    return targetDate;
}

function getCalendarLayout(dateObject, highlight, firstDay) {
    if (!dateObject) dateObject = new Date();
    const weekday = (dateObject.getDay() - firstDay + 7) % 7;
    const day = dateObject.getDate();
    const month = dateObject.getMonth() + 1;
    const year = dateObject.getFullYear();
    const weekdayOfMonthFirst = (weekday + 35 - (day - 1)) % 7;
    const daysInMonth = getDaysInMonth(year, month);
    const daysInNextMonth = getDaysInMonth(year, month + 1);
    const daysInPrevMonth = getDaysInMonth(year, month - 1);

    // Fill
    var monthDiff = (weekdayOfMonthFirst == 0 ? 0 : -1);
    var toFill, dim;
    if (weekdayOfMonthFirst == 0) {
        toFill = 1;
        dim = daysInMonth;
    }
    else {
        toFill = (daysInPrevMonth - (weekdayOfMonthFirst - 1));
        dim = daysInPrevMonth;
    }
    var calendar = [...Array(6)].map(() => Array(7));
    var i = 0, j = 0;
    while (i < 6 && j < 7) {
        // Calculate the actual year/month for this cell
        var cellMonth = month + monthDiff;
        var cellYear = year;
        if (cellMonth < 1) { cellMonth += 12; cellYear--; }
        else if (cellMonth > 12) { cellMonth -= 12; cellYear++; }

        calendar[i][j] = {
            "day": toFill,
            "today": ((toFill == day && monthDiff == 0 && highlight) ? 1 : (
                monthDiff == 0 ? 0 : -1
            )),
            "year": cellYear,
            "month": cellMonth - 1, // 0-indexed for JS Date compatibility
            "monthDay": toFill
        };
        // Increment
        toFill++;
        if (toFill > dim) { // Next month?
            monthDiff++;
            if (monthDiff == 0)
                dim = daysInMonth;
            else if (monthDiff == 1)
                dim = daysInNextMonth;
            toFill = 1;
        }
        // Next tile
        j++;
        if (j == 7) {
            j = 0;
            i++;
        }

    }
    return calendar;
}
