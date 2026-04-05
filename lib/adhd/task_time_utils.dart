import 'package:googleapis/tasks/v1.dart' as tasks_api;

import 'task_notes.dart' show effectiveTaskPriority;

/// Buckets for grouping tasks by due date (local calendar day).
enum DueBucket {
  overdue,
  today,
  thisWeek,
  later,
  noDate,
}

DateTime? parseTaskDueUtc(String? dueRfc3339) {
  if (dueRfc3339 == null || dueRfc3339.isEmpty) {
    return null;
  }
  return DateTime.tryParse(dueRfc3339);
}

/// End of the due calendar day in local time (Google Tasks due is date-only).
DateTime? endOfDueDayLocal(tasks_api.Task t) {
  final DateTime? dueUtc = parseTaskDueUtc(t.due);
  if (dueUtc == null) {
    return null;
  }
  final DateTime l = dueUtc.toLocal();
  return DateTime(l.year, l.month, l.day, 23, 59, 59);
}

/// Short, high-salience label for UI chips (not a full sentence).
String dueSalienceLabel(tasks_api.Task t, DateTime now) {
  final DateTime? due = parseTaskDueUtc(t.due);
  if (due == null) {
    return 'NO DATE';
  }
  final DateTime dueLocal = due.toLocal();
  final DateTime startToday = _startOfLocalDay(now);
  final DateTime dueDay = _startOfLocalDay(dueLocal);
  final int d = dueDay.difference(startToday).inDays;
  if (d < 0) {
    return 'OVERDUE ${-d}D';
  }
  if (d == 0) {
    return 'DUE TODAY';
  }
  if (d == 1) {
    return 'DUE TOMORROW';
  }
  if (d <= 7) {
    return 'IN $d DAYS';
  }
  return 'DUE ${dueLocal.month}/${dueLocal.day}';
}

/// Time until end of the due day when the task is due **today**; otherwise null.
String? timeLeftUntilEndOfDueDayText(tasks_api.Task t, DateTime now) {
  if (dueBucketForTask(t, now) != DueBucket.today) {
    return null;
  }
  final DateTime? end = endOfDueDayLocal(t);
  if (end == null) {
    return null;
  }
  if (!now.isBefore(end)) {
    return 'End of this due day';
  }
  return 'About ${_formatHoursMinutes(end.difference(now))} left today';
}

String _formatHoursMinutes(Duration d) {
  final int h = d.inHours;
  final int m = d.inMinutes.remainder(60);
  if (h <= 0) {
    return '$m min';
  }
  if (m == 0) {
    return '${h}h';
  }
  return '${h}h ${m}m';
}

/// Start of "today" in local time.
DateTime _startOfLocalDay(DateTime now) {
  return DateTime(now.year, now.month, now.day);
}

DueBucket dueBucketForTask(tasks_api.Task t, DateTime now) {
  final DateTime? due = parseTaskDueUtc(t.due);
  if (due == null) {
    return DueBucket.noDate;
  }
  final DateTime dueLocal = due.toLocal();
  final DateTime startToday = _startOfLocalDay(now);
  final DateTime dueDay = _startOfLocalDay(dueLocal);
  if (dueDay.isBefore(startToday)) {
    return DueBucket.overdue;
  }
  if (dueDay == startToday) {
    return DueBucket.today;
  }
  final DateTime weekEnd = startToday.add(const Duration(days: 7));
  if (dueDay.isBefore(weekEnd)) {
    return DueBucket.thisWeek;
  }
  return DueBucket.later;
}

/// 0 = overdue / due now, 1 = far future (for progress bar: "time left in window").
double urgencyFill(tasks_api.Task t, DateTime now) {
  final DateTime? due = parseTaskDueUtc(t.due);
  if (due == null) {
    return 0.5;
  }
  final DateTime dueLocal = due.toLocal();
  final DateTime startToday = _startOfLocalDay(now);
  final int daysUntil =
      dueLocal.difference(startToday).inDays.clamp(-365, 365);
  if (daysUntil < 0) {
    return 0.05;
  }
  if (daysUntil == 0) {
    return 0.15;
  }
  if (daysUntil <= 7) {
    return 0.15 + (daysUntil / 7) * 0.5;
  }
  return 0.85;
}

String describeDue(tasks_api.Task t, DateTime now) {
  final DateTime? due = parseTaskDueUtc(t.due);
  if (due == null) {
    return 'No due date';
  }
  final DateTime dueLocal = due.toLocal();
  final DateTime startToday = _startOfLocalDay(now);
  final DateTime dueDay = _startOfLocalDay(dueLocal);
  final int d = dueDay.difference(startToday).inDays;
  if (d < 0) {
    return 'Overdue by ${-d} day${-d == 1 ? '' : 's'}';
  }
  if (d == 0) {
    return 'Due today';
  }
  if (d == 1) {
    return 'Due tomorrow';
  }
  return 'Due in $d days (${dueLocal.month}/${dueLocal.day})';
}

/// Same due date → lower priority number first (P1 before P5), then title.
int compareTasksByDuePriorityTitle(tasks_api.Task a, tasks_api.Task b) {
  final DateTime? da = parseTaskDueUtc(a.due);
  final DateTime? db = parseTaskDueUtc(b.due);
  if (da == null && db == null) {
    final int pr =
        effectiveTaskPriority(a.notes).compareTo(effectiveTaskPriority(b.notes));
    if (pr != 0) {
      return pr;
    }
    return (a.title ?? '').compareTo(b.title ?? '');
  }
  if (da == null) {
    return 1;
  }
  if (db == null) {
    return -1;
  }
  final int c = da.compareTo(db);
  if (c != 0) {
    return c;
  }
  final int pr =
      effectiveTaskPriority(a.notes).compareTo(effectiveTaskPriority(b.notes));
  if (pr != 0) {
    return pr;
  }
  return (a.title ?? '').compareTo(b.title ?? '');
}

/// Sort by due date, then 5-level priority (P1 highest), then title.
List<tasks_api.Task> sortTasksByDueAndTitle(List<tasks_api.Task> tasks) {
  final List<tasks_api.Task> copy = List<tasks_api.Task>.from(tasks);
  copy.sort(compareTasksByDuePriorityTitle);
  return copy;
}

tasks_api.Task? pickNextTask(List<tasks_api.Task> incomplete, DateTime now) {
  if (incomplete.isEmpty) {
    return null;
  }
  final List<tasks_api.Task> sorted = sortTasksByDueAndTitle(incomplete);
  for (final tasks_api.Task t in sorted) {
    if (dueBucketForTask(t, now) == DueBucket.overdue) {
      return t;
    }
  }
  for (final tasks_api.Task t in sorted) {
    if (dueBucketForTask(t, now) == DueBucket.today) {
      return t;
    }
  }
  return sorted.first;
}

Map<DueBucket, List<tasks_api.Task>> groupByBucket(
  List<tasks_api.Task> tasks,
  DateTime now,
) {
  final Map<DueBucket, List<tasks_api.Task>> out = <DueBucket, List<tasks_api.Task>>{
    DueBucket.overdue: <tasks_api.Task>[],
    DueBucket.today: <tasks_api.Task>[],
    DueBucket.thisWeek: <tasks_api.Task>[],
    DueBucket.later: <tasks_api.Task>[],
    DueBucket.noDate: <tasks_api.Task>[],
  };
  for (final tasks_api.Task t in tasks) {
    out[dueBucketForTask(t, now)]!.add(t);
  }
  for (final DueBucket b in DueBucket.values) {
    out[b]!.sort(compareTasksByDuePriorityTitle);
  }
  return out;
}
