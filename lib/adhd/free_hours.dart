import 'package:googleapis/calendar/v3.dart' as cal;
import 'package:googleapis/tasks/v1.dart' as tasks_api;

import 'task_time_utils.dart';

/// Free time between now and the task due (end of due day, local), minus Calendar busy blocks.
class FreeTimeResult {
  FreeTimeResult({
    required this.free,
    required this.busy,
    required this.window,
    required this.blockingSummaries,
  });

  final Duration free;
  final Duration busy;
  final Duration window;
  final List<String> blockingSummaries;
}

/// Calendar busy interval in local time, or null if event does not block time.
({DateTime start, DateTime endExclusive})? parseCalendarEventInterval(
  cal.Event e,
) {
  if (e.status == 'cancelled') {
    return null;
  }
  if (e.transparency == 'transparent') {
    return null;
  }
  final cal.EventDateTime? s = e.start;
  final cal.EventDateTime? en = e.end;
  if (s == null || en == null) {
    return null;
  }
  if (s.dateTime != null && en.dateTime != null) {
    return (
      start: s.dateTime!.toLocal(),
      endExclusive: en.dateTime!.toLocal(),
    );
  }
  if (s.date != null && en.date != null) {
    final DateTime start = DateTime(s.date!.year, s.date!.month, s.date!.day);
    final DateTime endExclusive =
        DateTime(en.date!.year, en.date!.month, en.date!.day);
    return (start: start, endExclusive: endExclusive);
  }
  return null;
}

List<({int startMs, int endMs})> mergeBusyIntervalsMs(
  List<({int startMs, int endMs})> raw,
) {
  if (raw.isEmpty) {
    return raw;
  }
  raw.sort((({int startMs, int endMs}) a, ({int startMs, int endMs}) b) =>
      a.startMs.compareTo(b.startMs));
  final List<({int startMs, int endMs})> out = <({int startMs, int endMs})>[
    raw.first,
  ];
  for (int i = 1; i < raw.length; i++) {
    final ({int startMs, int endMs}) cur = raw[i];
    final ({int startMs, int endMs}) last = out.last;
    if (cur.startMs <= last.endMs) {
      out[out.length - 1] = (
        startMs: last.startMs,
        endMs: cur.endMs > last.endMs ? cur.endMs : last.endMs,
      );
    } else {
      out.add(cur);
    }
  }
  return out;
}

/// Busy intervals from [events] clipped to [windowStart, windowEnd), merged (no overlaps).
List<({int startMs, int endMs})> mergedBusyIntervalsInWindow({
  required DateTime windowStart,
  required DateTime windowEnd,
  required List<cal.Event> events,
}) {
  if (!windowEnd.isAfter(windowStart)) {
    return <({int startMs, int endMs})>[];
  }
  final int w0 = windowStart.millisecondsSinceEpoch;
  final int w1 = windowEnd.millisecondsSinceEpoch;
  final List<({int startMs, int endMs})> clipped = <({int startMs, int endMs})>[];
  for (final cal.Event e in events) {
    final ({DateTime start, DateTime endExclusive})? iv = parseCalendarEventInterval(e);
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
    if (a < w0) {
      a = w0;
    }
    if (b > w1) {
      b = w1;
    }
    if (b <= a) {
      continue;
    }
    clipped.add((startMs: a, endMs: b));
  }
  return mergeBusyIntervalsMs(clipped);
}

/// Clips busy intervals to [windowStart, windowEnd) and returns merged busy + free duration.
FreeTimeResult computeFreeTime({
  required DateTime windowStart,
  required DateTime windowEnd,
  required List<cal.Event> events,
  int maxBlockingLabels = 4,
}) {
  if (!windowEnd.isAfter(windowStart)) {
    return FreeTimeResult(
      free: Duration.zero,
      busy: Duration.zero,
      window: Duration.zero,
      blockingSummaries: <String>[],
    );
  }
  final int w0 = windowStart.millisecondsSinceEpoch;
  final int w1 = windowEnd.millisecondsSinceEpoch;
  final List<String> labels = <String>[];

  if (maxBlockingLabels > 0) {
    for (final cal.Event e in events) {
      if (labels.length >= maxBlockingLabels) {
        break;
      }
      final ({DateTime start, DateTime endExclusive})? iv = parseCalendarEventInterval(e);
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
      if (a < w0) {
        a = w0;
      }
      if (b > w1) {
        b = w1;
      }
      if (b <= a) {
        continue;
      }
      final String title = (e.summary ?? 'Busy').trim();
      final String when = _formatRange(
        DateTime.fromMillisecondsSinceEpoch(a),
        DateTime.fromMillisecondsSinceEpoch(b),
      );
      labels.add('$title ($when)');
    }
  }

  final List<({int startMs, int endMs})> merged = mergedBusyIntervalsInWindow(
    windowStart: windowStart,
    windowEnd: windowEnd,
    events: events,
  );
  int busyMs = 0;
  for (final ({int startMs, int endMs}) m in merged) {
    busyMs += m.endMs - m.startMs;
  }
  final int windowMs = w1 - w0;
  int freeMs = windowMs - busyMs;
  if (freeMs < 0) {
    freeMs = 0;
  }
  return FreeTimeResult(
    free: Duration(milliseconds: freeMs),
    busy: Duration(milliseconds: busyMs),
    window: Duration(milliseconds: windowMs),
    blockingSummaries: labels,
  );
}

String _formatRange(DateTime a, DateTime b) {
  final String d1 = '${a.month}/${a.day}';
  if (a.day == b.day && a.month == b.month && a.year == b.year) {
    return '$d1 ${_fmtClock(a)}–${_fmtClock(b)}';
  }
  final String d2 = '${b.month}/${b.day}';
  return '$d1 ${_fmtClock(a)} → $d2 ${_fmtClock(b)}';
}

String _fmtClock(DateTime t) {
  final int h = t.hour;
  final int m = t.minute;
  final String mm = m.toString().padLeft(2, '0');
  if (h == 0 && m == 0) {
    return 'all-day';
  }
  final bool pm = h >= 12;
  final int h12 = h > 12 ? h - 12 : (h == 0 ? 12 : h);
  return '$h12:$mm ${pm ? 'pm' : 'am'}';
}

FreeTimeResult? freeTimeForTask(
  tasks_api.Task t,
  List<cal.Event> events,
  DateTime now,
) {
  final DateTime? deadline = endOfDueDayLocal(t);
  if (deadline == null || !deadline.isAfter(now)) {
    return null;
  }
  return computeFreeTime(
    windowStart: now,
    windowEnd: deadline,
    events: events,
  );
}

String formatHoursOneDecimal(Duration d) {
  if (d.inMinutes <= 0) {
    return '0';
  }
  return (d.inMinutes / 60.0).toStringAsFixed(1);
}
