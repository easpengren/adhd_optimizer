import 'package:googleapis/calendar/v3.dart' as cal;

import 'free_hours.dart';

/// True if [day] (local date, time ignored) has any blocking event overlapping 6am–10pm.
bool weekdayDaytimeHasBlocking(
  DateTime dayLocalDate,
  List<cal.Event> events,
) {
  final DateTime start = DateTime(
    dayLocalDate.year,
    dayLocalDate.month,
    dayLocalDate.day,
    6,
    0,
  );
  final DateTime end = DateTime(
    dayLocalDate.year,
    dayLocalDate.month,
    dayLocalDate.day,
    22,
    0,
  );
  final int w0 = start.millisecondsSinceEpoch;
  final int w1 = end.millisecondsSinceEpoch;
  for (final cal.Event e in events) {
    final ({DateTime start, DateTime endExclusive})? iv =
        parseCalendarEventInterval(e);
    if (iv == null) {
      continue;
    }
    int a = iv.start.millisecondsSinceEpoch;
    int b = iv.endExclusive.millisecondsSinceEpoch;
    if (b <= a) {
      continue;
    }
    if (b <= w0 || a >= w1) {
      continue;
    }
    return true;
  }
  return false;
}

/// Upcoming **weekdays** (Mon–Fri), starting tomorrow, with **no** events in the 6am–10pm window.
/// Skips weekends — work/school schedules usually matter on weekdays.
List<DateTime> upcomingEmptyWeekdays(
  List<cal.Event> events,
  DateTime now, {
  int lookAheadDays = 14,
}) {
  final DateTime today =
      DateTime(now.year, now.month, now.day);
  final List<DateTime> out = <DateTime>[];
  for (int i = 1; i <= lookAheadDays; i++) {
    final DateTime d = today.add(Duration(days: i));
    if (d.weekday == DateTime.saturday || d.weekday == DateTime.sunday) {
      continue;
    }
    if (!weekdayDaytimeHasBlocking(d, events)) {
      out.add(d);
    }
  }
  return out;
}

String formatGapDayLabel(DateTime d) {
  const List<String> wd = <String>[
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];
  return '${wd[d.weekday - 1]} ${d.month}/${d.day}';
}
