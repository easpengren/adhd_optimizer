import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/calendar/v3.dart' as cal_api;
import 'package:googleapis/tasks/v1.dart' as tasks_api;
import 'package:googleapis_auth/googleapis_auth.dart' as gapis;

import 'adhd/task_notes.dart';
import 'config/app_branding.dart';

/// Tasks read/write plus Calendar events (create/read) for scheduling and free-time math.
const List<String> kGoogleWorkspaceScopes = <String>[
  tasks_api.TasksApi.tasksScope,
  cal_api.CalendarApi.calendarEventsScope,
];

/// Google Tasks + primary Calendar access for the signed-in account.
class GoogleTasksRepository {
  GoogleTasksRepository();

  tasks_api.TasksApi? _api;
  cal_api.CalendarApi? _calendarApi;

  /// Builds API clients after the user has granted [kGoogleWorkspaceScopes].
  Future<tasks_api.TasksApi?> connect(GoogleSignInAccount user) async {
    GoogleSignInClientAuthorization? authz = await user
        .authorizationClient
        .authorizationForScopes(kGoogleWorkspaceScopes);
    authz ??=
        await user.authorizationClient.authorizeScopes(kGoogleWorkspaceScopes);
    final gapis.AuthClient client =
        authz.authClient(scopes: kGoogleWorkspaceScopes);
    _api = tasks_api.TasksApi(client);
    _calendarApi = cal_api.CalendarApi(client);
    return _api;
  }

  void disconnect() {
    _api = null;
    _calendarApi = null;
  }

  tasks_api.TasksApi? get api => _api;

  cal_api.CalendarApi? get calendarApi => _calendarApi;

  /// Primary calendar events in [timeMin, timeMax] (expanded single instances).
  Future<List<cal_api.Event>> fetchPrimaryCalendarEvents({
    required DateTime timeMin,
    required DateTime timeMax,
  }) async {
    final cal_api.CalendarApi? api = _calendarApi;
    if (api == null) {
      throw StateError('Not connected');
    }
    final cal_api.Events page = await api.events.list(
      'primary',
      timeMin: timeMin.toUtc(),
      timeMax: timeMax.toUtc(),
      singleEvents: true,
      orderBy: 'startTime',
      maxResults: 250,
    );
    return page.items ?? <cal_api.Event>[];
  }

  /// Creates a timed block on the primary calendar (e.g. budgeted focus time from a task estimate).
  Future<cal_api.Event> insertBudgetBlockOnPrimary({
    required String summary,
    required DateTime startLocal,
    required int durationMinutes,
    String? description,
    String? sourceTaskId,
  }) async {
    final cal_api.CalendarApi? api = _calendarApi;
    if (api == null) {
      throw StateError('Not connected');
    }
    final int mins = durationMinutes.clamp(5, 24 * 60);
    final DateTime start = startLocal;
    final DateTime end = start.add(Duration(minutes: mins));
    final cal_api.Event body = cal_api.Event(
      summary: summary,
      description: description,
      extendedProperties: sourceTaskId == null
          ? null
          : cal_api.EventExtendedProperties(
              private: <String, String>{'adhd_task_id': sourceTaskId},
            ),
      start: cal_api.EventDateTime(dateTime: start.toUtc()),
      end: cal_api.EventDateTime(dateTime: end.toUtc()),
    );
    return api.events.insert(body, 'primary');
  }

  /// Timed event on the primary calendar (e.g. user-added from the Schedule tab).
  Future<cal_api.Event> insertUserCalendarEventOnPrimary({
    required String summary,
    required DateTime startLocal,
    required int durationMinutes,
    String? description,
  }) {
    return insertBudgetBlockOnPrimary(
      summary: summary,
      startLocal: startLocal,
      durationMinutes: durationMinutes,
      description: description ?? 'Added from $kAppDisplayName.',
      sourceTaskId: null,
    );
  }

  /// Deletes a single event from the primary calendar (e.g. undo of a focus block).
  Future<void> deletePrimaryCalendarEvent(String eventId) async {
    final cal_api.CalendarApi? api = _calendarApi;
    if (api == null) {
      throw StateError('Not connected');
    }
    final String id = eventId.trim();
    if (id.isEmpty) {
      throw ArgumentError('empty eventId');
    }
    await api.events.delete('primary', id);
  }

  /// Recurring habit block (RRULE) on the primary calendar, e.g. weekend music practice.
  Future<cal_api.Event> insertRecurringHabitOnPrimary({
    required String summary,
    required DateTime startLocalFirst,
    required int durationMinutes,
    required List<String> recurrence,
    String? description,
  }) async {
    final cal_api.CalendarApi? api = _calendarApi;
    if (api == null) {
      throw StateError('Not connected');
    }
    final int mins = durationMinutes.clamp(10, 180);
    final DateTime start = startLocalFirst;
    final DateTime end = start.add(Duration(minutes: mins));
    final cal_api.Event body = cal_api.Event(
      summary: summary,
      description:
          description ?? 'Habit block — created from $kAppDisplayName.',
      extendedProperties: cal_api.EventExtendedProperties(
        private: <String, String>{'adhd_habit': '1'},
      ),
      start: cal_api.EventDateTime(dateTime: start.toUtc()),
      end: cal_api.EventDateTime(dateTime: end.toUtc()),
      recurrence: recurrence,
    );
    return api.events.insert(body, 'primary');
  }

  Future<List<tasks_api.TaskList>> fetchTaskLists() async {
    final tasks_api.TasksApi? api = _api;
    if (api == null) {
      throw StateError('Not connected');
    }
    final tasks_api.TaskLists result = await api.tasklists.list(maxResults: 100);
    return result.items ?? <tasks_api.TaskList>[];
  }

  Future<List<tasks_api.Task>> fetchIncompleteTasks(String taskListId) async {
    final tasks_api.TasksApi? api = _api;
    if (api == null) {
      throw StateError('Not connected');
    }
    final tasks_api.Tasks result = await api.tasks.list(
      taskListId,
      showCompleted: false,
      maxResults: 100,
    );
    return result.items ?? <tasks_api.Task>[];
  }

  /// Creates a task; optional [dueYyyyMmDd] as `YYYY-MM-DD`, [estimateMinutes] and
  /// [implementationCue] stored in notes (`adhd:` lines).
  Future<tasks_api.Task> insertTask({
    required String taskListId,
    required String title,
    String? dueYyyyMmDd,
    int? estimateMinutes,
    String? parentTaskId,
    String? implementationCue,
  }) async {
    final tasks_api.TasksApi? api = _api;
    if (api == null) {
      throw StateError('Not connected');
    }
    final String trimmed = title.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('empty title');
    }
    final String notes = composeAdhdNotes(
      null,
      estimateMinutes: estimateMinutes,
      implementationCue: implementationCue,
    );
    final tasks_api.Task body = tasks_api.Task(
      title: trimmed,
      status: 'needsAction',
      due: dueYyyyMmDd == null ? null : _dueRfc3339FromYyyyMmDd(dueYyyyMmDd),
      notes: notes.isEmpty ? null : notes,
    );
    return api.tasks.insert(
      body,
      taskListId,
      parent: parentTaskId,
    );
  }

  Future<void> patchTaskNotes({
    required String taskListId,
    required String taskId,
    required String notes,
  }) async {
    final tasks_api.TasksApi? api = _api;
    if (api == null) {
      throw StateError('Not connected');
    }
    await api.tasks.patch(
      tasks_api.Task(notes: notes.isEmpty ? null : notes),
      taskListId,
      taskId,
    );
  }

  Future<void> deleteTask({
    required String taskListId,
    required String taskId,
  }) async {
    final tasks_api.TasksApi? api = _api;
    if (api == null) {
      throw StateError('Not connected');
    }
    await api.tasks.delete(taskListId, taskId);
  }

  /// Moves due date forward by [days].
  /// Sets the task due date to [localDate] (year/month/day only, local calendar).
  Future<void> setTaskDueDate({
    required String taskListId,
    required String taskId,
    required DateTime localDate,
  }) async {
    final tasks_api.TasksApi? api = _api;
    if (api == null) {
      throw StateError('Not connected');
    }
    final String ymd =
        '${localDate.year.toString().padLeft(4, '0')}-'
        '${localDate.month.toString().padLeft(2, '0')}-'
        '${localDate.day.toString().padLeft(2, '0')}';
    await api.tasks.patch(
      tasks_api.Task(due: _dueRfc3339FromYyyyMmDd(ymd)),
      taskListId,
      taskId,
    );
  }

  Future<void> snoozeTask({
    required String taskListId,
    required tasks_api.Task task,
    int days = 7,
  }) async {
    final tasks_api.TasksApi? api = _api;
    if (api == null) {
      throw StateError('Not connected');
    }
    final String id = task.id!;
    final DateTime base = DateTime.now().toUtc().add(Duration(days: days));
    final String ymd =
        '${base.year.toString().padLeft(4, '0')}-${base.month.toString().padLeft(2, '0')}-${base.day.toString().padLeft(2, '0')}';
    await api.tasks.patch(
      tasks_api.Task(due: _dueRfc3339FromYyyyMmDd(ymd)),
      taskListId,
      id,
    );
  }

  /// Prefer the default "My Tasks" list when present; otherwise first list.
  static tasks_api.TaskList? pickPrimaryList(List<tasks_api.TaskList> lists) {
    if (lists.isEmpty) {
      return null;
    }
    for (final tasks_api.TaskList list in lists) {
      if (list.title == 'My Tasks') {
        return list;
      }
    }
    return lists.first;
  }
}

String _dueRfc3339FromYyyyMmDd(String ymd) {
  final List<String> p = ymd.split('-');
  if (p.length != 3) {
    return ymd;
  }
  final int y = int.parse(p[0]);
  final int m = int.parse(p[1]);
  final int d = int.parse(p[2]);
  return DateTime.utc(y, m, d).toIso8601String();
}
