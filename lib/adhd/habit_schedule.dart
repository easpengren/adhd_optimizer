/// Helpers for recurring “habit” blocks on Google Calendar (RRULE + first start time).

List<String> buildHabitRrule({
  required String recurrence,
  required List<String> byDays,
}) {
  final String r = recurrence.toLowerCase().trim();
  if (r == 'daily') {
    return <String>['RRULE:FREQ=DAILY'];
  }
  if (r == 'weekdays') {
    return <String>['RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR'];
  }
  if (r == 'weekly') {
    if (byDays.isEmpty) {
      return <String>['RRULE:FREQ=WEEKLY'];
    }
    final String days = byDays.map((String s) => s.toUpperCase()).join(',');
    return <String>['RRULE:FREQ=WEEKLY;BYDAY=$days'];
  }
  return <String>['RRULE:FREQ=WEEKLY'];
}

int? _rruleDayToWeekday(String code) {
  switch (code.toUpperCase()) {
    case 'MO':
      return DateTime.monday;
    case 'TU':
      return DateTime.tuesday;
    case 'WE':
      return DateTime.wednesday;
    case 'TH':
      return DateTime.thursday;
    case 'FR':
      return DateTime.friday;
    case 'SA':
      return DateTime.saturday;
    case 'SU':
      return DateTime.sunday;
    default:
      return null;
  }
}

/// Next local [DateTime] at [hour]:[minute] matching the habit pattern, after [now].
DateTime computeFirstHabitStart({
  required DateTime now,
  required int hour,
  required int minute,
  required String recurrence,
  required List<String> byDays,
}) {
  final int h = hour.clamp(0, 23);
  final int m = minute.clamp(0, 59);
  final String r = recurrence.toLowerCase().trim();

  DateTime at(DateTime d) => DateTime(d.year, d.month, d.day, h, m);

  if (r == 'daily') {
    DateTime d = at(now);
    if (!d.isAfter(now)) {
      d = at(now.add(const Duration(days: 1)));
    }
    return d;
  }

  if (r == 'weekdays') {
    DateTime d = at(DateTime(now.year, now.month, now.day));
    for (int i = 0; i < 14; i++) {
      final int wd = d.weekday;
      if (wd >= DateTime.monday &&
          wd <= DateTime.friday &&
          d.isAfter(now)) {
        return d;
      }
      d = at(d.add(const Duration(days: 1)));
    }
    return at(now.add(const Duration(days: 1)));
  }

  if (r == 'weekly') {
    final Set<int> targets = <int>{};
    for (final String code in byDays) {
      final int? w = _rruleDayToWeekday(code);
      if (w != null) {
        targets.add(w);
      }
    }
    if (targets.isEmpty) {
      DateTime d = at(now);
      if (!d.isAfter(now)) {
        d = at(now.add(const Duration(days: 7)));
      }
      return d;
    }
    DateTime d = at(now);
    for (int i = 0; i < 21; i++) {
      if (targets.contains(d.weekday) && d.isAfter(now)) {
        return d;
      }
      d = at(d.add(const Duration(days: 1)));
    }
    return at(now.add(const Duration(days: 1)));
  }

  return at(now.add(const Duration(days: 1)));
}
