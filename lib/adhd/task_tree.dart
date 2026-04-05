import 'package:googleapis/tasks/v1.dart' as tasks_api;

import 'task_time_utils.dart';

/// Google Tasks supports one nesting level: roots and children of a root.
class TaskForest {
  TaskForest({
    required this.roots,
    required this.childrenOf,
    required this.orphans,
  });

  final List<tasks_api.Task> roots;
  final Map<String, List<tasks_api.Task>> childrenOf;
  /// Subtasks whose parent id is not in this list (e.g. parent completed).
  final List<tasks_api.Task> orphans;
}

TaskForest buildTaskForest(List<tasks_api.Task> tasks) {
  final Set<String> ids = <String>{
    for (final tasks_api.Task t in tasks)
      if (t.id != null) t.id!,
  };
  final Map<String, List<tasks_api.Task>> childrenOf =
      <String, List<tasks_api.Task>>{};
  final List<tasks_api.Task> roots = <tasks_api.Task>[];
  final List<tasks_api.Task> orphans = <tasks_api.Task>[];

  for (final tasks_api.Task t in tasks) {
    final String? pid = t.parent;
    if (pid == null || pid.isEmpty) {
      roots.add(t);
      continue;
    }
    if (ids.contains(pid)) {
      childrenOf.putIfAbsent(pid, () => <tasks_api.Task>[]).add(t);
    } else {
      orphans.add(t);
    }
  }

  for (final String k in childrenOf.keys.toList()) {
    childrenOf[k] = sortTasksByDueAndTitle(childrenOf[k]!);
  }

  return TaskForest(
    roots: sortTasksByDueAndTitle(roots),
    childrenOf: childrenOf,
    orphans: sortTasksByDueAndTitle(orphans),
  );
}
