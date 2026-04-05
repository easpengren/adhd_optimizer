import 'package:adhd_optimizer/google_tasks_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis/tasks/v1.dart' as tasks_api;

void main() {
  test('pickPrimaryList prefers My Tasks', () {
    final List<tasks_api.TaskList> lists = <tasks_api.TaskList>[
      tasks_api.TaskList(id: 'a', title: 'Other'),
      tasks_api.TaskList(id: 'b', title: 'My Tasks'),
    ];
    final tasks_api.TaskList? p = GoogleTasksRepository.pickPrimaryList(lists);
    expect(p?.id, 'b');
  });

  test('pickPrimaryList falls back to first', () {
    final List<tasks_api.TaskList> lists = <tasks_api.TaskList>[
      tasks_api.TaskList(id: 'x', title: 'Work'),
    ];
    final tasks_api.TaskList? p = GoogleTasksRepository.pickPrimaryList(lists);
    expect(p?.id, 'x');
  });
}
