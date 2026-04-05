import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:googleapis/tasks/v1.dart' as tasks_api;
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../adhd/task_time_utils.dart';

/// Local notifications: per-task morning-of due (9:00), optional daily gentle ping.
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;
  final List<int> _scheduledIds = <int>[];

  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'adhd_due',
    'Due reminders',
    description: 'Nudges on the morning a task is due',
    importance: Importance.defaultImportance,
  );

  static const AndroidNotificationChannel _gentleChannel =
      AndroidNotificationChannel(
    'adhd_gentle',
    'Gentle check-ins',
    description: 'Optional daily reminder to glance at deadlines',
    importance: Importance.defaultImportance,
  );

  /// Fixed id — not mixed with per-task [hash] ids.
  static const int _gentleDailyNotificationId = 1998123456;

  Future<void> init() async {
    if (_initialized || kIsWeb) {
      return;
    }
    try {
      tzdata.initializeTimeZones();
      try {
        final TimezoneInfo info = await FlutterTimezone.getLocalTimezone();
        tz.setLocalLocation(tz.getLocation(info.identifier));
      } catch (_) {
        tz.setLocalLocation(tz.UTC);
      }

      const AndroidInitializationSettings android =
          AndroidInitializationSettings('@mipmap/ic_launcher');
      const DarwinInitializationSettings ios = DarwinInitializationSettings();
      const LinuxInitializationSettings linux = LinuxInitializationSettings(
        defaultActionName: 'Open',
      );
      const InitializationSettings settings = InitializationSettings(
        android: android,
        iOS: ios,
        linux: linux,
      );
      await _plugin.initialize(settings: settings);

      final AndroidFlutterLocalNotificationsPlugin? androidImpl =
          _plugin.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await androidImpl?.createNotificationChannel(_channel);
      await androidImpl?.createNotificationChannel(_gentleChannel);
      await androidImpl?.requestNotificationsPermission();

      final IOSFlutterLocalNotificationsPlugin? iosImpl =
          _plugin.resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin>();
      await iosImpl?.requestPermissions(alert: true, badge: true, sound: true);

      _initialized = true;
    } catch (_) {
      // Local notifications unavailable on some desktop targets.
    }
  }

  /// Reschedules reminders for [tasks] on [taskListId] (primary list).
  /// Only tasks with a due date in the next [horizonDays] are scheduled.
  Future<void> syncDueReminders({
    required String taskListId,
    required List<tasks_api.Task> tasks,
    int horizonDays = 21,
  }) async {
    if (kIsWeb || !_initialized) {
      return;
    }
    try {
      await _syncDueRemindersImpl(
        taskListId: taskListId,
        tasks: tasks,
        horizonDays: horizonDays,
      );
    } catch (_) {
      // Ignore scheduling failures (permissions, OEM limits).
    }
  }

  Future<void> _syncDueRemindersImpl({
    required String taskListId,
    required List<tasks_api.Task> tasks,
    required int horizonDays,
  }) async {
    for (final int id in _scheduledIds) {
      await _plugin.cancel(id: id);
    }
    _scheduledIds.clear();

    final tz.TZDateTime nowTz = tz.TZDateTime.now(tz.local);
    final DateTime now = DateTime.now();
    final DateTime horizon = now.add(Duration(days: horizonDays));

    final NotificationDetails details = NotificationDetails(
      android: AndroidNotificationDetails(
        _channel.id,
        _channel.name,
        channelDescription: _channel.description,
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      ),
      iOS: const DarwinNotificationDetails(),
    );

    for (final tasks_api.Task t in tasks) {
      final String? tid = t.id;
      final String? dueRfc = t.due;
      if (tid == null || dueRfc == null || dueRfc.isEmpty) {
        continue;
      }
      final DateTime? dueUtc = parseTaskDueUtc(dueRfc);
      if (dueUtc == null) {
        continue;
      }
      final DateTime dueLocal = dueUtc.toLocal();
      if (dueLocal.isAfter(horizon)) {
        continue;
      }
      final tz.TZDateTime atNine = tz.TZDateTime(
        tz.local,
        dueLocal.year,
        dueLocal.month,
        dueLocal.day,
        9,
        0,
      );
      if (!atNine.isAfter(nowTz)) {
        continue;
      }
      final int nid = _notificationId(taskListId, tid);
      _scheduledIds.add(nid);
      await _plugin.zonedSchedule(
        id: nid,
        scheduledDate: atNine,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: 'Due: ${t.title ?? 'Task'}',
        body: describeDue(t, now),
        payload: tid,
      );
    }
  }

  int _notificationId(String listId, String taskId) {
    return (listId.hashCode ^ taskId.hashCode).abs() % 2000000000;
  }
}
