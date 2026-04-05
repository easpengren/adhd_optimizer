import 'package:googleapis/tasks/v1.dart' as tasks_api;

import 'task_notes.dart';
import 'task_time_utils.dart';

/// When to place a focus block on Google Calendar.
enum BudgetTimeChoice {
  /// Next 15-minute boundary from now (or the following slot if already aligned).
  nextQuarterHour,

  /// 9:00 local on the task due day (falls back to [nextQuarterHour] if no due or if past).
  morningOfDueDate,
}

int budgetMinutesForTask(tasks_api.Task t) {
  final int? e = readEstimateMinutes(t.notes);
  if (e != null && e > 0) {
    return e.clamp(5, 24 * 60);
  }
  return 30;
}

/// Rounds up to the next 15-minute tick (local clock).
DateTime nextQuarterHourStart(DateTime now) {
  final int epoch = now.millisecondsSinceEpoch;
  const int q = 15 * 60 * 1000;
  int next = ((epoch + q - 1) ~/ q) * q;
  if (next <= epoch) {
    next += q;
  }
  return DateTime.fromMillisecondsSinceEpoch(next);
}

DateTime resolveBudgetStart({
  required tasks_api.Task task,
  required BudgetTimeChoice choice,
  required DateTime now,
}) {
  if (choice == BudgetTimeChoice.nextQuarterHour) {
    return nextQuarterHourStart(now);
  }
  final DateTime? dueUtc = parseTaskDueUtc(task.due);
  if (dueUtc == null) {
    return nextQuarterHourStart(now);
  }
  final DateTime l = dueUtc.toLocal();
  final DateTime nine = DateTime(l.year, l.month, l.day, 9, 0);
  if (!nine.isAfter(now)) {
    return nextQuarterHourStart(now);
  }
  return nine;
}
