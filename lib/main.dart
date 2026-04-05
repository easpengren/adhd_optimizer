import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/calendar/v3.dart' as cal_api;
import 'package:googleapis/tasks/v1.dart' as tasks_api;

import 'adhd/calendar_budget.dart';
import 'adhd/deadline_capacity.dart';
import 'adhd/free_hours.dart';
import 'adhd/task_notes.dart';
import 'adhd/task_time_utils.dart';
import 'adhd/habit_schedule.dart';
import 'adhd/two_level_undo.dart';
import 'config/app_branding.dart';
import 'config/gemini_config.dart';
import 'config/oauth_config.dart';
import 'google_tasks_repository.dart';
import 'services/gemini_tasks_service.dart'
    show GeminiBreakdownStep, GeminiHabitBlock, GeminiParsedTask, GeminiTasksService;
import 'services/day_pacing_store.dart';
import 'services/notification_service.dart';
import 'services/speech_service.dart';
import 'theme/app_theme.dart';
import 'tools_tab.dart';
import 'ui/add_calendar_event_dialog.dart';
import 'ui/health_tab.dart';
import 'ui/schedule_map_view.dart';

bool get _isAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

String _formatSignInError(Object e) {
  if (e is GoogleSignInException) {
    return 'Google Sign-In [${e.code.name}]: ${e.description}';
  }
  return e.toString();
}

String _bucketTitle(DueBucket b) {
  switch (b) {
    case DueBucket.overdue:
      return 'Overdue';
    case DueBucket.today:
      return 'Today';
    case DueBucket.thisWeek:
      return 'This week';
    case DueBucket.later:
      return 'Later';
    case DueBucket.noDate:
      return 'No date';
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await NotificationService.instance.init();
  runApp(const AdhdOptimizerApp());
}

class AdhdOptimizerApp extends StatelessWidget {
  const AdhdOptimizerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: kAppDisplayName,
      theme: gaishanDarkTheme,
      home: const AdhdDashboard(),
    );
  }
}

class AdhdDashboard extends StatefulWidget {
  const AdhdDashboard({super.key});

  @override
  State<AdhdDashboard> createState() => _AdhdDashboardState();
}

class _AdhdDashboardState extends State<AdhdDashboard> with WidgetsBindingObserver {
  late Future<void> _signInReady;
  final GoogleTasksRepository _repo = GoogleTasksRepository();

  GoogleSignInAccount? _user;
  StreamSubscription<GoogleSignInAuthenticationEvent>? _authSub;

  List<tasks_api.TaskList> _lists = <tasks_api.TaskList>[];
  String? _selectedListId;
  List<tasks_api.Task> _selectedTasks = <tasks_api.Task>[];
  List<tasks_api.Task> _primaryTasks = <tasks_api.Task>[];
  tasks_api.Task? _nowTask;

  List<cal_api.Event> _calendarEvents = <cal_api.Event>[];
  String? _calendarError;
  bool _budgetBusy = false;
  bool _calendarUiBusy = false;
  bool _calendarAddFlowBusy = false;

  final TextEditingController _geminiController = TextEditingController();
  final TextEditingController _habitGeminiController = TextEditingController();
  final GeminiTasksService _gemini = GeminiTasksService();
  final SpeechService _speech = SpeechService();

  bool _loading = false;
  bool _addingTask = false;
  bool _geminiBusy = false;
  bool _habitBusy = false;
  bool _readAloudBusy = false;
  bool _motivationBusy = false;
  bool _triageBusy = false;
  String? _error;
  String? _geminiError;
  /// Projects tab: which task id is running Gemini break-down (shows spinner on menu).
  String? _breakDownTaskId;
  int _navIndex = 0;

  final DayPacingStore _dayPacingStore = DayPacingStore();
  int _commuteRoundTripMinutes = 0;
  bool _commuteWeekdaysOnly = true;

  /// Last two focus blocks added via Budget / free-time — each can be removed (Calendar delete).
  final TwoLevelUndoStack<String> _calendarBlockUndo = TwoLevelUndoStack<String>();
  bool _calendarUndoBusy = false;

  Timer? _poll;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final GoogleSignIn signIn = GoogleSignIn.instance;
    _signInReady = signIn.initialize(
      serverClientId:
          OAuthConfig.hasServerClientId ? OAuthConfig.serverClientId : null,
    );
    _authSub = signIn.authenticationEvents.listen(
      _onAuthEvent,
      onError: (Object e) {
        if (mounted) {
          setState(() => _error = e.toString());
        }
      },
    );
    _signInReady.then((_) async {
      if (_isAndroid && !OAuthConfig.hasServerClientId) {
        return;
      }
      try {
        await signIn.attemptLightweightAuthentication();
      } catch (e) {
        if (mounted) {
          setState(() => _error = _formatSignInError(e));
        }
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _authSub?.cancel();
    _geminiController.dispose();
    _habitGeminiController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bool fg = state == AppLifecycleState.resumed;
    if (fg != _foreground) {
      setState(() => _foreground = fg);
      if (fg) {
        _startForegroundPoll();
      } else {
        _poll?.cancel();
        _poll = null;
      }
    }
  }

  void _onAuthEvent(GoogleSignInAuthenticationEvent event) {
    switch (event) {
      case GoogleSignInAuthenticationEventSignIn():
        setState(() {
          _user = event.user;
          _error = null;
        });
        unawaited(_connectAndLoad());
      case GoogleSignInAuthenticationEventSignOut():
        _repo.disconnect();
        _poll?.cancel();
        _poll = null;
        setState(() {
          _user = null;
          _lists = <tasks_api.TaskList>[];
          _selectedListId = null;
          _selectedTasks = <tasks_api.Task>[];
          _primaryTasks = <tasks_api.Task>[];
          _nowTask = null;
          _calendarEvents = <cal_api.Event>[];
          _calendarError = null;
          _commuteRoundTripMinutes = 0;
          _commuteWeekdaysOnly = true;
          _calendarBlockUndo.clear();
        });
    }
  }

  Future<void> _connectAndLoad() async {
    final GoogleSignInAccount? user = _user;
    if (user == null) {
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _repo.connect(user);
      final DayPacingSettings pacing = await _dayPacingStore.load();
      if (mounted) {
        setState(() {
          _commuteRoundTripMinutes = pacing.commuteRoundTripMinutes;
          _commuteWeekdaysOnly = pacing.commuteWeekdaysOnly;
        });
      }
      await _refreshData();
      if (mounted && _foreground) {
        _startForegroundPoll();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _refreshData() async {
    final lists = await _repo.fetchTaskLists();
    if (!mounted) {
      return;
    }
    setState(() {
      _lists = lists;
      if (_selectedListId == null ||
          !lists.any((tasks_api.TaskList l) => l.id == _selectedListId)) {
        final tasks_api.TaskList? primary =
            GoogleTasksRepository.pickPrimaryList(lists);
        _selectedListId = primary?.id;
      }
    });
    await _reloadPrimaryTasks();
    await _reloadSelectedTasks();
    await _reloadCalendarEvents();
  }

  /// Tasks from primary + selected lists (deduped) for the schedule map.
  List<tasks_api.Task> _tasksForScheduleMap() {
    final Map<String, tasks_api.Task> byId = <String, tasks_api.Task>{};
    for (final tasks_api.Task t in _primaryTasks) {
      final String? id = t.id;
      if (id != null) {
        byId[id] = t;
      }
    }
    for (final tasks_api.Task t in _selectedTasks) {
      final String? id = t.id;
      if (id != null) {
        byId[id] = t;
      }
    }
    return byId.values.toList();
  }

  DateTime _calendarFetchHorizon(DateTime now) {
    DateTime end = now.add(const Duration(days: 21));
    for (final tasks_api.Task t in _primaryTasks) {
      final DateTime? eod = endOfDueDayLocal(t);
      if (eod != null && eod.isAfter(end)) {
        end = eod;
      }
    }
    for (final tasks_api.Task t in _selectedTasks) {
      final DateTime? eod = endOfDueDayLocal(t);
      if (eod != null && eod.isAfter(end)) {
        end = eod;
      }
    }
    final DateTime cap = now.add(const Duration(days: 90));
    return end.isAfter(cap) ? cap : end;
  }

  Future<void> _saveCommutePacing(DayPacingSettings settings) async {
    await _dayPacingStore.save(settings);
    if (mounted) {
      setState(() {
        _commuteRoundTripMinutes = settings.commuteRoundTripMinutes;
        _commuteWeekdaysOnly = settings.commuteWeekdaysOnly;
      });
    }
  }

  Future<void> _applySuggestedDueToNowTask(DateTime localDueDate) async {
    final tasks_api.Task? t = _nowTask;
    final String? lid = GoogleTasksRepository.pickPrimaryList(_lists)?.id;
    final String? tid = t?.id;
    if (t == null || lid == null || tid == null) {
      return;
    }
    try {
      await _repo.setTaskDueDate(
        taskListId: lid,
        taskId: tid,
        localDate: localDueDate,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Due date set to ${formatDeadlineDueLabel(localDueDate)}',
            ),
          ),
        );
      }
      await _reloadPrimaryTasks();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    }
  }

  Future<void> _reloadCalendarEvents() async {
    if (_repo.calendarApi == null) {
      return;
    }
    final DateTime now = DateTime.now();
    final DateTime end = _calendarFetchHorizon(now);
    try {
      final List<cal_api.Event> events = await _repo.fetchPrimaryCalendarEvents(
        timeMin: now,
        timeMax: end,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _calendarEvents = events;
        _calendarError = null;
      });
    } catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _calendarEvents = <cal_api.Event>[];
        _calendarError = e.toString();
      });
    }
  }

  Future<void> _reloadPrimaryTasks() async {
    final tasks_api.TaskList? primary =
        GoogleTasksRepository.pickPrimaryList(_lists);
    final String? listId = primary?.id;
    if (listId == null) {
      if (!mounted) {
        return;
      }
      setState(() {
        _primaryTasks = <tasks_api.Task>[];
        _nowTask = null;
      });
      return;
    }
    final List<tasks_api.Task> tasks = await _repo.fetchIncompleteTasks(listId);
    if (!mounted) {
      return;
    }
    final List<tasks_api.Task> sorted = sortTasksByDueAndTitle(tasks);
    setState(() {
      _primaryTasks = sorted;
      _nowTask = pickNextTask(sorted, DateTime.now());
    });
    await NotificationService.instance.syncDueReminders(
      taskListId: listId,
      tasks: sorted,
    );
  }

  Future<void> _reloadSelectedTasks() async {
    final String? id = _selectedListId;
    if (id == null) {
      setState(() => _selectedTasks = <tasks_api.Task>[]);
      return;
    }
    final List<tasks_api.Task> tasks = await _repo.fetchIncompleteTasks(id);
    if (!mounted) {
      return;
    }
    setState(() => _selectedTasks = sortTasksByDueAndTitle(tasks));
  }

  void _startForegroundPoll() {
    _poll?.cancel();
    if (!_foreground || _user == null || _repo.api == null) {
      return;
    }
    _poll = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_foreground || !mounted) {
        return;
      }
      unawaited(_refreshData());
    });
  }

  Future<void> _handleSignIn() async {
    try {
      await GoogleSignIn.instance.authenticate();
    } catch (e) {
      if (mounted) {
        setState(() => _error = _formatSignInError(e));
      }
    }
  }

  Future<void> _handleSignOut() async {
    _poll?.cancel();
    _poll = null;
    await GoogleSignIn.instance.disconnect();
  }

  Future<void> _budgetTaskOnCalendar(
    tasks_api.Task task,
    BudgetTimeChoice when,
  ) async {
    if (_repo.calendarApi == null) {
      return;
    }
    setState(() => _budgetBusy = true);
    try {
      final int minutes = budgetMinutesForTask(task);
      final DateTime start = resolveBudgetStart(
        task: task,
        choice: when,
        now: DateTime.now(),
      );
      final cal_api.Event created = await _repo.insertBudgetBlockOnPrimary(
        summary: 'Focus: ${task.title ?? 'Task'}',
        description:
            'Budgeted work block from $kAppDisplayName (~$minutes min estimate).',
        startLocal: start,
        durationMinutes: minutes,
        sourceTaskId: task.id,
      );
      final String? eid = created.id;
      if (eid != null) {
        _calendarBlockUndo.push(eid);
      }
      await _reloadCalendarEvents();
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Focus block added on your calendar.'),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () => unawaited(_undoLastCalendarBlock()),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _budgetBusy = false);
      }
    }
  }

  /// Ad-hoc block starting now (e.g. unexpected free time for work planned later).
  Future<void> _freeTimeBlockNow(tasks_api.Task task, int minutes) async {
    if (_repo.calendarApi == null) {
      return;
    }
    setState(() => _budgetBusy = true);
    try {
      final cal_api.Event created = await _repo.insertBudgetBlockOnPrimary(
        summary: 'Focus: ${task.title ?? 'Task'}',
        description:
            'Free-time session — work was budgeted for another time; doing it now (~$minutes min). $kAppDisplayName.',
        startLocal: DateTime.now(),
        durationMinutes: minutes,
        sourceTaskId: task.id,
      );
      final String? eid = created.id;
      if (eid != null) {
        _calendarBlockUndo.push(eid);
      }
      await _reloadCalendarEvents();
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Added ~$minutes min on your calendar starting now for “${task.title ?? 'Task'}”.',
            ),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () => unawaited(_undoLastCalendarBlock()),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _budgetBusy = false);
      }
    }
  }

  DateTime _roundSuggestedStartForNewEvent(DateTime t) {
    final int total = t.hour * 60 + t.minute;
    final int rounded = ((total + 7) ~/ 15) * 15;
    return DateTime(t.year, t.month, t.day, rounded ~/ 60, rounded % 60);
  }

  DateTime _defaultSuggestedStartForFab() {
    final DateTime now = DateTime.now();
    final DateTime dayStart = DateTime(now.year, now.month, now.day, 6, 0);
    DateTime t = now.isBefore(dayStart) ? dayStart : now;
    t = _roundSuggestedStartForNewEvent(t);
    final DateTime lastStart = DateTime(now.year, now.month, now.day, 21, 45);
    if (t.isAfter(lastStart)) {
      return lastStart;
    }
    return t;
  }

  Future<void> _handleAddCalendarEventAtTime(DateTime suggestedStartLocal) async {
    if (!mounted || _calendarAddFlowBusy || _calendarUiBusy) {
      return;
    }
    _calendarAddFlowBusy = true;
    try {
      final CalendarEventDraft? draft = await showAddCalendarEventDialog(
        context,
        initialStartLocal: suggestedStartLocal,
      );
      if (draft == null || !mounted) {
        return;
      }
      await _createUserCalendarEvent(draft);
    } finally {
      _calendarAddFlowBusy = false;
    }
  }

  Future<void> _promptAddCalendarEventFromFab() async {
    await _handleAddCalendarEventAtTime(_defaultSuggestedStartForFab());
  }

  Future<void> _createUserCalendarEvent(CalendarEventDraft draft) async {
    if (_repo.calendarApi == null) {
      return;
    }
    setState(() => _calendarUiBusy = true);
    try {
      final cal_api.Event created = await _repo.insertUserCalendarEventOnPrimary(
        summary: draft.title,
        startLocal: draft.startLocal,
        durationMinutes: draft.durationMinutes,
      );
      final String? eid = created.id;
      if (eid != null) {
        _calendarBlockUndo.push(eid);
      }
      await _reloadCalendarEvents();
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Event added to Google Calendar.'),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () => unawaited(_undoLastCalendarBlock()),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _calendarUiBusy = false);
      }
    }
  }

  Future<void> _undoLastCalendarBlock() async {
    if (_repo.calendarApi == null || _calendarUndoBusy || !_calendarBlockUndo.canUndo) {
      return;
    }
    final String eventId = _calendarBlockUndo.pop()!;
    setState(() => _calendarUndoBusy = true);
    try {
      await _repo.deletePrimaryCalendarEvent(eventId);
      await _reloadCalendarEvents();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Removed that calendar block.')),
        );
      }
    } catch (e) {
      _calendarBlockUndo.push(eventId);
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _calendarUndoBusy = false);
      }
    }
  }

  Future<void> _onRefreshPressed() async {
    if (_user == null || _repo.api == null) {
      return;
    }
    setState(() => _loading = true);
    try {
      await _refreshData();
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _addTaskToSelectedList(
    String title, {
    String? parentTaskId,
  }) async {
    final String? listId = _selectedListId;
    if (listId == null || title.trim().isEmpty || _user == null) {
      return;
    }
    setState(() {
      _addingTask = true;
      _error = null;
    });
    try {
      await _repo.insertTask(
        taskListId: listId,
        title: title,
        parentTaskId: parentTaskId,
      );
      await _refreshData();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _addingTask = false);
      }
    }
  }

  Future<void> _breakDownTaskWithGemini(tasks_api.Task task) async {
    final String? listId = _selectedListId;
    final String? taskId = task.id;
    if (listId == null || taskId == null || _user == null || !GeminiConfig.hasApiKey) {
      return;
    }
    setState(() {
      _breakDownTaskId = taskId;
      _geminiError = null;
    });
    try {
      final DateTime now = DateTime.now();
      final List<GeminiBreakdownStep> steps = await _gemini.breakDownTask(
        title: task.title ?? 'Task',
        dueSummary: describeDue(task, now),
        userNotes: stripAdhdMetaLines(task.notes),
        parentEstimateMinutes: readEstimateMinutes(task.notes),
      );
      if (steps.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No steps returned — try again or add a clearer title.'),
            ),
          );
        }
        return;
      }
      for (final GeminiBreakdownStep s in steps) {
        await _repo.insertTask(
          taskListId: listId,
          title: s.title,
          parentTaskId: taskId,
          estimateMinutes: s.estimateMinutes,
          implementationCue: s.implementationCue,
        );
      }
      await _refreshData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Added ${steps.length} subtasks under “${task.title ?? 'Task'}”.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _geminiError = e.toString());
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Break down: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _breakDownTaskId = null);
      }
    }
  }

  Future<void> _addTasksWithGemini() async {
    final String? listId = _selectedListId;
    if (listId == null || _user == null) {
      return;
    }
    setState(() {
      _geminiBusy = true;
      _geminiError = null;
    });
    try {
      final List<GeminiParsedTask> parsed =
          await _gemini.parseTasksFromText(_geminiController.text);
      for (final GeminiParsedTask p in parsed) {
        final tasks_api.Task parent = await _repo.insertTask(
          taskListId: listId,
          title: p.title,
          dueYyyyMmDd: p.dueYyyyMmDd,
          estimateMinutes: p.estimateMinutes,
        );
        for (final String sub in p.subtasks) {
          await _repo.insertTask(
            taskListId: listId,
            title: sub,
            parentTaskId: parent.id,
          );
        }
      }
      if (mounted) {
        _geminiController.clear();
      }
      await _refreshData();
    } catch (e) {
      if (mounted) {
        setState(() => _geminiError = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _geminiBusy = false);
      }
    }
  }

  Future<void> _createHabitBlocksWithGemini() async {
    if (_user == null || _repo.calendarApi == null) {
      setState(() {
        _geminiError = 'Sign in and ensure Calendar access is granted.';
      });
      return;
    }
    setState(() {
      _habitBusy = true;
      _geminiError = null;
    });
    try {
      final List<GeminiHabitBlock> habits =
          await _gemini.parseHabitBlocksFromText(_habitGeminiController.text);
      if (habits.isEmpty) {
        if (mounted) {
          setState(() {
            _geminiError =
                'No habits parsed — try describing 1–3 concrete habits.';
          });
        }
        return;
      }
      final DateTime now = DateTime.now();
      for (final GeminiHabitBlock h in habits) {
        final DateTime start = computeFirstHabitStart(
          now: now,
          hour: h.startHourLocal,
          minute: h.startMinuteLocal,
          recurrence: h.recurrence,
          byDays: h.byDays,
        );
        final List<String> rrule = buildHabitRrule(
          recurrence: h.recurrence,
          byDays: h.byDays,
        );
        await _repo.insertRecurringHabitOnPrimary(
          summary: 'Habit: ${h.title}',
          startLocalFirst: start,
          durationMinutes: h.durationMinutes,
          recurrence: rrule,
        );
      }
      if (mounted) {
        _habitGeminiController.clear();
      }
      await _reloadCalendarEvents();
    } catch (e) {
      if (mounted) {
        setState(() => _geminiError = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _habitBusy = false);
      }
    }
  }

  Future<void> _readAloudSelectedList() async {
    if (_selectedTasks.isEmpty) {
      setState(() => _geminiError = 'No tasks in this list to read.');
      return;
    }
    setState(() {
      _readAloudBusy = true;
      _geminiError = null;
    });
    try {
      final List<String> titles = _selectedTasks
          .map((tasks_api.Task t) => t.title ?? 'Untitled')
          .toList();
      final String script =
          await _gemini.buildReadAloudScript(titles);
      await _speech.speak(script);
    } catch (e) {
      if (mounted) {
        setState(() => _geminiError = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _readAloudBusy = false);
      }
    }
  }

  Future<void> _motivationReflectionForNowTask() async {
    final tasks_api.Task? t = _nowTask;
    if (t == null || !GeminiConfig.hasApiKey) {
      return;
    }
    setState(() {
      _motivationBusy = true;
      _geminiError = null;
    });
    try {
      final String text = await _gemini.buildMotivationReflection(
        title: t.title ?? 'Task',
        dueSummary: describeDue(t, DateTime.now()),
        estimateMinutes: readEstimateMinutes(t.notes),
        userNotes: stripAdhdMetaLines(t.notes),
        implementationCue: readImplementationCue(t.notes),
      );
      if (!mounted) {
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (BuildContext context) {
          return AlertDialog(
            title: const Text('Why this matters'),
            content: SingleChildScrollView(
              child: SelectableText(
                text,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.45),
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  unawaited(_speech.speak(text));
                },
                child: const Text('Read aloud'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ],
          );
        },
      );
    } catch (e) {
      if (mounted) {
        setState(() => _geminiError = e.toString());
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gemini: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _motivationBusy = false);
      }
    }
  }

  List<tasks_api.Task> _triageTasks() {
    final DateTime now = DateTime.now();
    return _primaryTasks.where((tasks_api.Task t) {
      final DueBucket b = dueBucketForTask(t, now);
      return b == DueBucket.overdue || b == DueBucket.today;
    }).toList();
  }

  Future<void> _snoozeTriage(tasks_api.Task task) async {
    final tasks_api.TaskList? primary =
        GoogleTasksRepository.pickPrimaryList(_lists);
    final String? listId = primary?.id;
    if (listId == null || task.id == null) {
      return;
    }
    setState(() => _triageBusy = true);
    try {
      await _repo.snoozeTask(taskListId: listId, task: task, days: 7);
      await _refreshData();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _triageBusy = false);
      }
    }
  }

  Future<void> _deleteTriage(tasks_api.Task task) async {
    final tasks_api.TaskList? primary =
        GoogleTasksRepository.pickPrimaryList(_lists);
    final String? listId = primary?.id;
    final String? taskId = task.id;
    if (listId == null || taskId == null) {
      return;
    }
    setState(() => _triageBusy = true);
    try {
      await _repo.deleteTask(taskListId: listId, taskId: taskId);
      await _refreshData();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _triageBusy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: _signInReady,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Scaffold(
            body: Center(child: Text('Sign-in init failed: ${snapshot.error}')),
          );
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return Scaffold(
          floatingActionButton: _user != null &&
                  _navIndex == 2 &&
                  _repo.calendarApi != null &&
                  _calendarError == null
              ? FloatingActionButton.extended(
                  onPressed: _calendarUiBusy
                      ? null
                      : () => unawaited(_promptAddCalendarEventFromFab()),
                  icon: _calendarUiBusy
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.event_available),
                  label: const Text('Add event'),
                )
              : null,
          appBar: AppBar(
            title: const Text(kAppDisplayName),
            actions: <Widget>[
              if (_user != null) ...<Widget>[
                IconButton(
                  tooltip: 'Refresh (pulls Gemini voice adds)',
                  onPressed: _loading ? null : _onRefreshPressed,
                  icon: _loading
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                ),
                IconButton(
                  tooltip: _calendarBlockUndo.canUndo
                      ? 'Undo last focus block on calendar '
                          '(${_calendarBlockUndo.depth} left)'
                      : 'Undo focus block (after you add one on the calendar)',
                  onPressed: _calendarBlockUndo.canUndo && !_calendarUndoBusy
                      ? () => unawaited(_undoLastCalendarBlock())
                      : null,
                  icon: _calendarUndoBusy
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.undo),
                ),
                IconButton(
                  tooltip: 'Sign out',
                  onPressed: _handleSignOut,
                  icon: const Icon(Icons.logout),
                ),
              ],
            ],
          ),
          body: _user == null
              ? _SignedOutBody(
                  onSignIn: _handleSignIn,
                  error: _error,
                  showAndroidOAuthHint:
                      _isAndroid && !OAuthConfig.hasServerClientId,
                )
              : Column(
                  children: <Widget>[
                    if (_error != null)
                      MaterialBanner(
                        content: Text(_error!),
                        actions: <Widget>[
                          TextButton(
                            onPressed: () => setState(() => _error = null),
                            child: const Text('Dismiss'),
                          ),
                        ],
                      ),
                    Expanded(
                      child: IndexedStack(
                        index: _navIndex,
                        children: <Widget>[
                          _NowTab(
                            task: _nowTask,
                            loading: _loading,
                            onRetry: _connectAndLoad,
                            calendarError: _calendarError,
                            freeTime: _nowTask == null
                                ? null
                                : freeTimeForTask(
                                    _nowTask!,
                                    _calendarEvents,
                                    DateTime.now(),
                                  ),
                            budgetBusy: _budgetBusy,
                            onBudgetOnCalendar: _nowTask == null
                                ? null
                                : (BudgetTimeChoice c) =>
                                    _budgetTaskOnCalendar(_nowTask!, c),
                            motivationBusy: _motivationBusy,
                            onMotivationReflection:
                                _nowTask != null && GeminiConfig.hasApiKey
                                    ? _motivationReflectionForNowTask
                                    : null,
                          ),
                          _ProjectsTab(
                            lists: _lists,
                            selectedListId: _selectedListId,
                            tasks: _selectedTasks,
                            addingTask: _addingTask,
                            onAddTask: _addTaskToSelectedList,
                            geminiBreakDownEnabled: GeminiConfig.hasApiKey,
                            breakDownTaskId: _breakDownTaskId,
                            onBreakDownTask: _breakDownTaskWithGemini,
                            onListChanged: (String? id) async {
                              setState(() => _selectedListId = id);
                              await _reloadSelectedTasks();
                              await _reloadCalendarEvents();
                            },
                          ),
                          ScheduleMapView(
                            events: _calendarEvents,
                            tasks: _tasksForScheduleMap(),
                            calendarError: _calendarError,
                            commuteRoundTripMinutes: _commuteRoundTripMinutes,
                            applyCommuteToday: applyCommuteForDate(
                              DayPacingSettings(
                                commuteRoundTripMinutes: _commuteRoundTripMinutes,
                                commuteWeekdaysOnly: _commuteWeekdaysOnly,
                              ),
                              DateTime.now(),
                            ),
                            onAddEventAtTime:
                                _repo.calendarApi != null && _calendarError == null
                                    ? _handleAddCalendarEventAtTime
                                    : null,
                          ),
                          AdhdToolsTab(
                            geminiController: _geminiController,
                            onAddWithGemini: _addTasksWithGemini,
                            geminiBusy: _geminiBusy,
                            geminiError: _geminiError,
                            habitGeminiController: _habitGeminiController,
                            onCreateHabitsWithGemini: _createHabitBlocksWithGemini,
                            habitBusy: _habitBusy,
                            onReadAloud: _readAloudSelectedList,
                            readAloudBusy: _readAloudBusy,
                            triageTasks: _triageTasks(),
                            triageListId:
                                GoogleTasksRepository.pickPrimaryList(_lists)?.id,
                            onSnooze: _snoozeTriage,
                            onDelete: _deleteTriage,
                            triageBusy: _triageBusy,
                            commuteRoundTripMinutes: _commuteRoundTripMinutes,
                            commuteWeekdaysOnly: _commuteWeekdaysOnly,
                            onCommutePacingChanged: _saveCommutePacing,
                            calendarEvents: _calendarEvents,
                            calendarError: _calendarError,
                            dayPacing: DayPacingSettings(
                              commuteRoundTripMinutes: _commuteRoundTripMinutes,
                              commuteWeekdaysOnly: _commuteWeekdaysOnly,
                            ),
                            nowTask: _nowTask,
                            onApplySuggestedDue:
                                _nowTask?.id != null &&
                                        GoogleTasksRepository.pickPrimaryList(_lists)?.id !=
                                            null
                                    ? _applySuggestedDueToNowTask
                                    : null,
                            primaryTasksForFreeTime: _primaryTasks,
                            freeTimeBlockBusy: _budgetBusy,
                            onFreeTimeBlockNow: _freeTimeBlockNow,
                          ),
                          const HealthTab(),
                        ],
                      ),
                    ),
                  ],
                ),
          bottomNavigationBar: _user == null
              ? null
              : NavigationBar(
                  selectedIndex: _navIndex,
                  onDestinationSelected: (int i) => setState(() => _navIndex = i),
                  destinations: const <NavigationDestination>[
                    NavigationDestination(
                      icon: Icon(Icons.center_focus_strong_outlined),
                      selectedIcon: Icon(Icons.center_focus_strong),
                      label: kNavLabelNow,
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.folder_open_outlined),
                      selectedIcon: Icon(Icons.folder_open),
                      label: kNavLabelProjects,
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.calendar_view_week_outlined),
                      selectedIcon: Icon(Icons.calendar_view_week),
                      label: kNavLabelSchedule,
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.construction_outlined),
                      selectedIcon: Icon(Icons.construction),
                      label: kNavLabelTools,
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.monitor_heart_outlined),
                      selectedIcon: Icon(Icons.monitor_heart),
                      label: kNavLabelHealth,
                    ),
                  ],
                ),
        );
      },
    );
  }
}

class _SignedOutBody extends StatelessWidget {
  const _SignedOutBody({
    required this.onSignIn,
    this.error,
    this.showAndroidOAuthHint = false,
  });

  final Future<void> Function() onSignIn;
  final String? error;
  final bool showAndroidOAuthHint;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            if (showAndroidOAuthHint) ...<Widget>[
              Card(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(
                        'OAuth setup required',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Put your Web OAuth client ID in either:\n\n'
                        '• android/app/src/main/res/values/strings.xml → '
                        'default_web_client_id (easiest), then flutter run\n'
                        '• or: flutter run --dart-define=GOOGLE_SERVER_CLIENT_ID=...\n\n'
                        'Cloud Console: Web client + Android client (package '
                        'com.adhd.optimizer.adhd_optimizer + debug SHA-1), '
                        'same project; enable Google Tasks API and Google Calendar API. '
                        'See GEMINI_VOICE_PHRASES.md.',
                        style: TextStyle(height: 1.35),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ],
            const Text(
              'Sign in with Google to load your task lists.\n'
              'Add tasks via Gemini voice; tap Refresh to pull them here.',
              textAlign: TextAlign.center,
            ),
            if (error != null) ...<Widget>[
              const SizedBox(height: 16),
              SelectableText(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              onPressed: onSignIn,
              child: const Text('Sign in with Google'),
            ),
            if (kDebugMode) ...<Widget>[
              const SizedBox(height: 20),
              Text(
                _debugOAuthStatusLine(),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.outline,
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _debugOAuthStatusLine() {
  if (OAuthConfig.hasServerClientId) {
    final String id = OAuthConfig.serverClientId;
    final bool suffixOk = id.endsWith('.apps.googleusercontent.com');
    return 'Debug: dart-define set (${id.length} chars). '
        '${suffixOk ? 'Suffix OK.' : 'BAD suffix — use full …apps.googleusercontent.com'}';
  }
  return 'Debug: no dart-define — native layer uses '
      'res/values/strings.xml → default_web_client_id (see plugin README). '
      'Rebuild after editing strings.xml.';
}

class _NowTab extends StatelessWidget {
  const _NowTab({
    required this.task,
    required this.loading,
    required this.onRetry,
    this.calendarError,
    this.freeTime,
    this.budgetBusy = false,
    this.onBudgetOnCalendar,
    this.motivationBusy = false,
    this.onMotivationReflection,
  });

  final tasks_api.Task? task;
  final bool loading;
  final Future<void> Function() onRetry;
  final String? calendarError;
  final FreeTimeResult? freeTime;
  final bool budgetBusy;
  final Future<void> Function(BudgetTimeChoice choice)? onBudgetOnCalendar;
  final bool motivationBusy;
  final Future<void> Function()? onMotivationReflection;

  @override
  Widget build(BuildContext context) {
    if (loading && task == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (task == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              const Text(
                'No incomplete tasks in your primary list.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: onRetry,
                child: const Text('Reload'),
              ),
            ],
          ),
        ),
      );
    }
    final String title = task!.title ?? 'Untitled';
    final DateTime now = DateTime.now();
    final int? est = readEstimateMinutes(task!.notes);
    final ThemeData theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    height: 1.25,
                  ),
            ),
            const SizedBox(height: 16),
            Text(
              describeDue(task!, now),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
            ),
            if (est != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                'Estimate ~$est min',
                style: theme.textTheme.bodyLarge,
              ),
            ],
            if (onMotivationReflection != null) ...<Widget>[
              const SizedBox(height: 16),
              Text(
                'Stuck or numb? Gemini can sketch why this task matters, a quick visualization, '
                'and how you might feel when it’s behind you.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.tonalIcon(
                onPressed: motivationBusy
                    ? null
                    : () => unawaited(onMotivationReflection!()),
                icon: motivationBusy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.psychology_outlined),
                label: const Text('Remind me why (Gemini)'),
              ),
            ],
            if (calendarError != null) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                'Calendar: $calendarError',
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.colorScheme.error, fontSize: 13),
              ),
            ],
            if (freeTime != null) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                '~${formatHoursOneDecimal(freeTime!.free)} h free before this due '
                '(after calendar blocks)',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
              if (freeTime!.blockingSummaries.isNotEmpty) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  freeTime!.blockingSummaries.take(3).join(' · '),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ],
            ],
            const SizedBox(height: 24),
            SizedBox(
              width: 220,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  minHeight: 10,
                  value: urgencyFill(task!, now),
                ),
              ),
            ),
            if (onBudgetOnCalendar != null) ...<Widget>[
              const SizedBox(height: 20),
              PopupMenuButton<BudgetTimeChoice>(
                enabled: !budgetBusy,
                tooltip: 'Budget time on Google Calendar',
                onSelected: (BudgetTimeChoice c) => onBudgetOnCalendar!(c),
                itemBuilder: (BuildContext context) => <PopupMenuEntry<BudgetTimeChoice>>[
                  const PopupMenuItem<BudgetTimeChoice>(
                    value: BudgetTimeChoice.nextQuarterHour,
                    child: Text('Next 15‑min slot'),
                  ),
                  const PopupMenuItem<BudgetTimeChoice>(
                    value: BudgetTimeChoice.morningOfDueDate,
                    child: Text('Morning of due date'),
                  ),
                ],
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (budgetBusy)
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: theme.colorScheme.primary,
                          ),
                        )
                      else
                        Icon(
                          Icons.event_available_outlined,
                          size: 20,
                          color: theme.colorScheme.primary,
                        ),
                      const SizedBox(width: 8),
                      Text(
                        'Budget on Calendar',
                        style: theme.textTheme.labelLarge,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ProjectsTab extends StatefulWidget {
  const _ProjectsTab({
    required this.lists,
    required this.selectedListId,
    required this.tasks,
    required this.addingTask,
    required this.onAddTask,
    required this.onListChanged,
    this.geminiBreakDownEnabled = false,
    this.breakDownTaskId,
    required this.onBreakDownTask,
  });

  final List<tasks_api.TaskList> lists;
  final String? selectedListId;
  final List<tasks_api.Task> tasks;
  final bool addingTask;
  final Future<void> Function(String title) onAddTask;
  final void Function(String?) onListChanged;

  /// Google Tasks allows one nesting level — break-down only for top-level tasks.
  final bool geminiBreakDownEnabled;
  final String? breakDownTaskId;
  final Future<void> Function(tasks_api.Task task) onBreakDownTask;

  @override
  State<_ProjectsTab> createState() => _ProjectsTabState();
}

class _ProjectsTabState extends State<_ProjectsTab> {
  final TextEditingController _newTaskController = TextEditingController();

  @override
  void dispose() {
    _newTaskController.dispose();
    super.dispose();
  }

  Future<void> _submitNewTask() async {
    final String text = _newTaskController.text;
    if (text.trim().isEmpty || widget.addingTask) {
      return;
    }
    await widget.onAddTask(text);
    if (mounted) {
      _newTaskController.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<tasks_api.TaskList> withIds =
        widget.lists.where((tasks_api.TaskList l) => l.id != null).toList();
    if (withIds.isEmpty) {
      return const Center(child: Text('No task lists.'));
    }
    final String? effectiveListId =
        widget.selectedListId != null &&
                withIds.any((tasks_api.TaskList l) => l.id == widget.selectedListId)
            ? widget.selectedListId
            : withIds.first.id;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: DropdownButtonFormField<String>(
            value: effectiveListId,
            decoration: const InputDecoration(
              labelText: 'Task list',
              border: OutlineInputBorder(),
            ),
            items: withIds
                .map(
                  (tasks_api.TaskList l) => DropdownMenuItem<String>(
                    value: l.id!,
                    child: Text(l.title ?? 'Untitled'),
                  ),
                )
                .toList(),
            onChanged: widget.onListChanged,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _newTaskController,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(
                    labelText: 'New task',
                    hintText: 'Type a title, then Add',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => unawaited(_submitNewTask()),
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: FilledButton(
                  onPressed: widget.addingTask ? null : () => unawaited(_submitNewTask()),
                  child: widget.addingTask
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Add'),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Builder(
            builder: (BuildContext context) {
              final DateTime now = DateTime.now();
              final Map<DueBucket, List<tasks_api.Task>> grouped =
                  groupByBucket(widget.tasks, now);
              const List<DueBucket> order = <DueBucket>[
                DueBucket.overdue,
                DueBucket.today,
                DueBucket.thisWeek,
                DueBucket.later,
                DueBucket.noDate,
              ];
              final List<Widget> children = <Widget>[];
              for (final DueBucket b in order) {
                final List<tasks_api.Task> slice = grouped[b]!;
                if (slice.isEmpty) {
                  continue;
                }
                children.add(
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(
                      _bucketTitle(b),
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            color: Theme.of(context).colorScheme.primary,
                          ),
                    ),
                  ),
                );
                for (final tasks_api.Task t in slice) {
                  final int? est = readEstimateMinutes(t.notes);
                  final String? pid = t.parent;
                  final bool isTopLevel = pid == null || pid.isEmpty;
                  final bool showBreakDownMenu =
                      widget.geminiBreakDownEnabled && isTopLevel;
                  children.add(
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              ListTile(
                                title: Text(t.title ?? 'Untitled'),
                                subtitle: Text(describeDue(t, now)),
                                trailing: showBreakDownMenu
                                    ? (widget.breakDownTaskId == t.id
                                        ? const SizedBox(
                                            width: 36,
                                            height: 36,
                                            child: Padding(
                                              padding: EdgeInsets.all(8),
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            ),
                                          )
                                        : PopupMenuButton<String>(
                                            tooltip: 'Task options',
                                            child: const Icon(Icons.more_vert),
                                            onSelected: (String value) {
                                              if (value == 'breakdown') {
                                                unawaited(
                                                  widget.onBreakDownTask(t),
                                                );
                                              }
                                            },
                                            itemBuilder:
                                                (BuildContext context) =>
                                                    <PopupMenuEntry<String>>[
                                              const PopupMenuItem<String>(
                                                value: 'breakdown',
                                                child: Text(
                                                  'Break down with Gemini',
                                                ),
                                              ),
                                            ],
                                          ))
                                    : null,
                              ),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                                child: LinearProgressIndicator(
                                  value: urgencyFill(t, now),
                                ),
                              ),
                              if (est != null)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 16,
                                    top: 6,
                                  ),
                                  child: Text('~$est min'),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }
              }
              return ListView(
                padding: const EdgeInsets.only(bottom: 16),
                children: children,
              );
            },
          ),
        ),
      ],
    );
  }
}

