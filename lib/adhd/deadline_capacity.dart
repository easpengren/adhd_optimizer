import 'package:googleapis/calendar/v3.dart' as cal;

import 'free_hours.dart';
import 'rest_pacing.dart';
import '../services/day_pacing_store.dart';

/// One calendar day’s contribution toward finishing a block of work.
class DeadlineDaySlice {
  DeadlineDaySlice({
    required this.date,
    required this.availableAfterPacingMinutes,
    required this.appliedMinutes,
  });

  final DateTime date;
  final int availableAfterPacingMinutes;
  final int appliedMinutes;
}

/// Result of spreading [totalWorkMinutes] across days using calendar free time.
class DeadlineCapacityResult {
  DeadlineCapacityResult({
    required this.ok,
    required this.totalWorkMinutes,
    required this.slices,
    this.suggestedDueDate,
    this.message,
  });

  final bool ok;
  final int totalWorkMinutes;
  final DateTime? suggestedDueDate;
  final List<DeadlineDaySlice> slices;
  final String? message;
}

DateTime _windowEndDay(DateTime day, int endHour) {
  return DateTime(day.year, day.month, day.day, endHour, 0);
}

/// Start of the “working band” for [day]: from [startHour], or [now] if today.
DateTime _windowStartDay(DateTime day, int startHour, DateTime now) {
  final DateTime w0 = DateTime(day.year, day.month, day.day, startHour, 0);
  final DateTime sod = DateTime(day.year, day.month, day.day);
  final DateTime today = DateTime(now.year, now.month, now.day);
  if (sod.isAfter(today)) {
    return w0;
  }
  if (sod.isBefore(today)) {
    return w0;
  }
  final DateTime n = now.isAfter(w0) ? now : w0;
  return n;
}

const List<String> _weekdayNames = <String>[
  'Mon',
  'Tue',
  'Wed',
  'Thu',
  'Fri',
  'Sat',
  'Sun',
];

/// Human-readable local calendar day (no time zone surprises; date is local).
String formatDeadlineDueLabel(DateTime localDate) {
  final String wd = _weekdayNames[localDate.weekday - 1];
  return '$wd ${localDate.month}/${localDate.day}/${localDate.year}';
}

/// Spreads [totalWorkMinutes] across future days, using [computeFreeTime] per day
/// and the same rest + commute pacing as the schedule hints.
///
/// [maxUsableMinutesPerDay] caps how much of each day’s paced availability can go
/// to this engagement (e.g. consulting hours per day). Null = use full availability.
DeadlineCapacityResult computeDeadlineFromCapacity({
  required int totalWorkMinutes,
  required List<cal.Event> events,
  required DateTime now,
  required DayPacingSettings pacing,
  int dayStartHour = 6,
  int dayEndHour = 22,
  int maxHorizonDays = 180,
  int? maxUsableMinutesPerDay,
}) {
  if (totalWorkMinutes <= 0) {
    return DeadlineCapacityResult(
      ok: false,
      totalWorkMinutes: totalWorkMinutes,
      slices: <DeadlineDaySlice>[],
      message: 'Enter a positive amount of work time.',
    );
  }

  int remaining = totalWorkMinutes;
  final List<DeadlineDaySlice> slices = <DeadlineDaySlice>[];
  final DateTime today = DateTime(now.year, now.month, now.day);

  for (int i = 0; i < maxHorizonDays; i++) {
    final DateTime day = today.add(Duration(days: i));
    final DateTime ws = _windowStartDay(day, dayStartHour, now);
    final DateTime we = _windowEndDay(day, dayEndHour);
    if (!we.isAfter(ws)) {
      continue;
    }

    final FreeTimeResult fr = computeFreeTime(
      windowStart: ws,
      windowEnd: we,
      events: events,
      maxBlockingLabels: 0,
    );
    int usable = usableMinutesAfterRestCommute(
      fr.free.inMinutes,
      commuteRoundTripMinutes: pacing.commuteRoundTripMinutes,
      applyCommute: applyCommuteForDate(pacing, day),
    );
    final int? cap = maxUsableMinutesPerDay;
    if (cap != null && cap > 0 && usable > cap) {
      usable = cap;
    }

    if (usable <= 0) {
      slices.add(
        DeadlineDaySlice(
          date: day,
          availableAfterPacingMinutes: 0,
          appliedMinutes: 0,
        ),
      );
      continue;
    }

    final int take = usable < remaining ? usable : remaining;
    slices.add(
      DeadlineDaySlice(
        date: day,
        availableAfterPacingMinutes: usable,
        appliedMinutes: take,
      ),
    );
    remaining -= take;
    if (remaining <= 0) {
      return DeadlineCapacityResult(
        ok: true,
        totalWorkMinutes: totalWorkMinutes,
        suggestedDueDate: DateTime(day.year, day.month, day.day),
        slices: slices,
        message: null,
      );
    }
  }

  final int applied = totalWorkMinutes - remaining;
  return DeadlineCapacityResult(
    ok: false,
    totalWorkMinutes: totalWorkMinutes,
    slices: slices,
    suggestedDueDate: null,
    message:
        'Not enough open time in the next $maxHorizonDays days for '
        '~${(totalWorkMinutes / 60).toStringAsFixed(1)} h at this pace '
        '(only ~${(applied / 60).toStringAsFixed(1)} h could fit). '
        'Try a higher cap per day, fewer hours total, or extend your calendar horizon.',
  );
}
