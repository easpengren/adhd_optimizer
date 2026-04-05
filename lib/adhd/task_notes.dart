/// Optional metadata stored in Google Tasks [Task.notes] (hidden in UI strings).
/// Lines: `adhd: est=25`, `adhd: cue=...`, `adhd: deadline=soft|hard`, `adhd: pri=1–5`.
const String kAdhdMetaPrefix = 'adhd:';

/// **1** = highest, **5** = lowest. Unset behaves like **3** (normal) in ordering.
const int kTaskPriorityMin = 1;
const int kTaskPriorityMax = 5;
const int kTaskPriorityDefault = 3;

/// Soft due dates can move; hard ones are treated as fixed in the app.
enum DeadlineKind { soft, hard }

/// Visible user notes without our `adhd:` lines.
String stripAdhdMetaLines(String? notes) {
  if (notes == null || notes.isEmpty) {
    return '';
  }
  return notes
      .split('\n')
      .where((String line) {
        final String t = line.trim();
        return !t.startsWith('adhd: est=') &&
            !t.startsWith('adhd: cue=') &&
            !t.startsWith('adhd: deadline=') &&
            !t.startsWith('adhd: pri=');
      })
      .join('\n')
      .trim();
}

/// After [existingNotes], writes estimate, cue, and/or deadline kind lines.
String composeAdhdNotes(
  String? existingNotes, {
  int? estimateMinutes,
  String? implementationCue,
  DeadlineKind? deadlineKind,
  int? taskPriority,
}) {
  final String base = stripAdhdMetaLines(existingNotes);
  final List<String> out = <String>[];
  if (base.isNotEmpty) {
    out.add(base);
  }
  if (implementationCue != null && implementationCue.trim().isNotEmpty) {
    out.add('$kAdhdMetaPrefix cue=${implementationCue.trim()}');
  }
  if (estimateMinutes != null && estimateMinutes > 0) {
    out.add('$kAdhdMetaPrefix est=$estimateMinutes');
  }
  final DeadlineKind? dk = deadlineKind ?? readDeadlineKind(existingNotes);
  if (dk != null) {
    out.add(
      '$kAdhdMetaPrefix deadline=${dk == DeadlineKind.hard ? 'hard' : 'soft'}',
    );
  }
  final int? p = taskPriority ?? readTaskPriority(existingNotes);
  if (p != null &&
      p >= kTaskPriorityMin &&
      p <= kTaskPriorityMax) {
    out.add('$kAdhdMetaPrefix pri=$p');
  }
  return out.join('\n');
}

String embedEstimateInNotes(String? existingNotes, int? estimateMinutes) {
  final String? cue = readImplementationCue(existingNotes);
  return composeAdhdNotes(
    existingNotes,
    estimateMinutes: estimateMinutes,
    implementationCue: cue,
    deadlineKind: readDeadlineKind(existingNotes),
    taskPriority: readTaskPriority(existingNotes),
  );
}

/// `adhd: pri=1` … `adhd: pri=5`, or null if unset.
int? readTaskPriority(String? notes) {
  if (notes == null || notes.isEmpty) {
    return null;
  }
  final RegExp exp = RegExp(r'adhd:\s*pri=(\d+)');
  final Match? m = exp.firstMatch(notes);
  if (m == null) {
    return null;
  }
  final int? v = int.tryParse(m.group(1)!);
  if (v == null) {
    return null;
  }
  return v.clamp(kTaskPriorityMin, kTaskPriorityMax);
}

/// Unset metadata uses [kTaskPriorityDefault] for sort order.
int effectiveTaskPriority(String? notes) {
  return readTaskPriority(notes) ?? kTaskPriorityDefault;
}

String taskPriorityShortLabel(int priority) {
  final int p = priority.clamp(kTaskPriorityMin, kTaskPriorityMax);
  return 'P$p';
}

String taskPriorityDescription(int priority) {
  switch (priority.clamp(kTaskPriorityMin, kTaskPriorityMax)) {
    case 1:
      return 'Critical';
    case 2:
      return 'High';
    case 3:
      return 'Normal';
    case 4:
      return 'Low';
    case 5:
      return 'Backlog';
    default:
      return 'Normal';
  }
}

String taskPriorityMenuLabel(int priority) {
  final int p = priority.clamp(kTaskPriorityMin, kTaskPriorityMax);
  return '${taskPriorityShortLabel(p)} — ${taskPriorityDescription(p)}';
}

/// Preserves other `adhd:` lines while setting priority (1–5).
String notesWithTaskPriority(String? notes, int priority) {
  final int p = priority.clamp(kTaskPriorityMin, kTaskPriorityMax);
  return composeAdhdNotes(
    notes,
    estimateMinutes: readEstimateMinutes(notes),
    implementationCue: readImplementationCue(notes),
    deadlineKind: readDeadlineKind(notes),
    taskPriority: p,
  );
}

/// `adhd: deadline=soft|hard` or null if unset (treat as soft for behavior).
DeadlineKind? readDeadlineKind(String? notes) {
  if (notes == null || notes.isEmpty) {
    return null;
  }
  final RegExp exp = RegExp(r'adhd:\s*deadline=(soft|hard)');
  final Match? m = exp.firstMatch(notes);
  if (m == null) {
    return null;
  }
  return m.group(1) == 'hard' ? DeadlineKind.hard : DeadlineKind.soft;
}

/// Unset metadata defaults to soft (deadline can move).
DeadlineKind effectiveDeadlineKind(String? notes) {
  return readDeadlineKind(notes) ?? DeadlineKind.soft;
}

/// Preserves est/cue while setting deadline kind.
String notesWithDeadlineKind(String? notes, DeadlineKind kind) {
  return composeAdhdNotes(
    notes,
    estimateMinutes: readEstimateMinutes(notes),
    implementationCue: readImplementationCue(notes),
    deadlineKind: kind,
    taskPriority: readTaskPriority(notes),
  );
}

int? readEstimateMinutes(String? notes) {
  if (notes == null || notes.isEmpty) {
    return null;
  }
  final RegExp exp = RegExp(r'adhd:\s*est=(\d+)');
  final Match? m = exp.firstMatch(notes);
  if (m == null) {
    return null;
  }
  return int.tryParse(m.group(1)!);
}

/// Free-text **when / then** plan (implementation intention), one line.
String? readImplementationCue(String? notes) {
  if (notes == null || notes.isEmpty) {
    return null;
  }
  for (final String line in notes.split('\n')) {
    final String t = line.trim();
    if (t.startsWith('adhd: cue=')) {
      return t.substring('adhd: cue='.length).trim();
    }
  }
  return null;
}
