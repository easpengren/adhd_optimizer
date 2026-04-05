import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable, kIsWeb;
import 'package:health/health.dart';

/// One night of sleep, keyed by local calendar day you woke up (morning after).
@immutable
class SleepNightSummary {
  const SleepNightSummary({
    required this.wakeDay,
    required this.duration,
    this.primarySource,
  });

  /// Date in local time (year/month/day) — the day you got up.
  final DateTime wakeDay;

  /// Total sleep duration for that night.
  final Duration duration;

  /// e.g. Health Connect source name (Sleep as Android, etc.).
  final String? primarySource;

  String get durationLabel {
    final int h = duration.inHours;
    final int m = duration.inMinutes.remainder(60);
    if (h <= 0) {
      return '${duration.inMinutes} min';
    }
    if (m == 0) {
      return '$h h';
    }
    return '$h h $m min';
  }
}

/// Read-only sleep sync via Apple Health / Google Health Connect (e.g. Sleep as Android).
class HealthSyncService {
  HealthSyncService() : _health = Health();

  final Health _health;
  bool _configured = false;

  static bool get isSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<void> _ensureConfigured() async {
    if (!isSupported) {
      return;
    }
    if (_configured) {
      return;
    }
    await _health.configure();
    _configured = true;
  }

  List<HealthDataType> _sleepTypesToRequest() {
    final List<HealthDataType> types = <HealthDataType>[
      HealthDataType.SLEEP_SESSION,
      HealthDataType.SLEEP_ASLEEP,
      HealthDataType.SLEEP_DEEP,
      HealthDataType.SLEEP_LIGHT,
      HealthDataType.SLEEP_REM,
      HealthDataType.SLEEP_AWAKE,
      HealthDataType.SLEEP_IN_BED,
      HealthDataType.SLEEP_AWAKE_IN_BED,
      HealthDataType.SLEEP_UNKNOWN,
      HealthDataType.SLEEP_OUT_OF_BED,
    ];
    return types.where(_health.isDataTypeAvailable).toList();
  }

  /// Whether Health Connect is installed (Android) / Health available (iOS).
  Future<bool> platformReady() async {
    if (!isSupported) {
      return false;
    }
    await _ensureConfigured();
    if (Platform.isAndroid) {
      return await _health.isHealthConnectAvailable();
    }
    return true;
  }

  Future<void> installHealthConnectFromStore() async {
    if (!Platform.isAndroid) {
      return;
    }
    await _ensureConfigured();
    await _health.installHealthConnect();
  }

  /// Request read access to sleep data. Returns false if user denied or error.
  Future<bool> requestSleepReadAccess() async {
    if (!isSupported) {
      return false;
    }
    await _ensureConfigured();
    final List<HealthDataType> types = _sleepTypesToRequest();
    if (types.isEmpty) {
      return false;
    }
    final List<HealthDataAccess> access =
        List<HealthDataAccess>.filled(types.length, HealthDataAccess.READ);
    final bool authorized =
        await _health.requestAuthorization(types, permissions: access) == true;
    return authorized;
  }

  Future<bool> hasSleepReadAccess() async {
    if (!isSupported) {
      return false;
    }
    await _ensureConfigured();
    final List<HealthDataType> types = _sleepTypesToRequest();
    if (types.isEmpty) {
      return false;
    }
    final List<HealthDataAccess> access =
        List<HealthDataAccess>.filled(types.length, HealthDataAccess.READ);
    final bool? ok = await _health.hasPermissions(types, permissions: access);
    return ok == true;
  }

  /// Recent nights (wake day + duration), newest first. [days] is calendar span to query.
  Future<List<SleepNightSummary>> fetchRecentSleep({int days = 7}) async {
    if (!isSupported) {
      return <SleepNightSummary>[];
    }
    await _ensureConfigured();
    if (!await hasSleepReadAccess()) {
      return <SleepNightSummary>[];
    }
    final List<HealthDataType> types = _sleepTypesToRequest();
    if (types.isEmpty) {
      return <SleepNightSummary>[];
    }
    final DateTime now = DateTime.now();
    final DateTime start = DateTime(now.year, now.month, now.day)
        .subtract(Duration(days: days + 1));
    final List<HealthDataPoint> raw = await _health.getHealthDataFromTypes(
      types: types,
      startTime: start,
      endTime: now,
    );
    final List<HealthDataPoint> points = _health.removeDuplicates(raw);
    return _aggregateSleepByWakeDay(points);
  }

  List<SleepNightSummary> _aggregateSleepByWakeDay(
    List<HealthDataPoint> points,
  ) {
    final List<HealthDataPoint> sessions = points
        .where((HealthDataPoint p) => p.type == HealthDataType.SLEEP_SESSION)
        .toList();
    if (sessions.isNotEmpty) {
      final Map<String, _Agg> byWake = <String, _Agg>{};
      for (final HealthDataPoint p in sessions) {
        final DateTime wakeLocal = p.dateTo.toLocal();
        final DateTime day = DateTime(wakeLocal.year, wakeLocal.month, wakeLocal.day);
        final String key = _dayKey(day);
        final Duration d = p.dateTo.difference(p.dateFrom);
        if (d <= Duration.zero) {
          continue;
        }
        byWake.putIfAbsent(key, () => _Agg(day: day));
        final _Agg a = byWake[key]!;
        a.total += d;
        a.sourceName ??= p.sourceName;
      }
      final List<SleepNightSummary> out = byWake.values
          .map(
            (_Agg a) => SleepNightSummary(
              wakeDay: a.day,
              duration: a.total,
              primarySource: a.sourceName,
            ),
          )
          .toList();
      out.sort((SleepNightSummary a, SleepNightSummary b) =>
          b.wakeDay.compareTo(a.wakeDay));
      return out;
    }

    // iOS / fallback: sum asleep segments per wake day.
    final List<HealthDataPoint> asleep = points
        .where((HealthDataPoint p) => p.type == HealthDataType.SLEEP_ASLEEP)
        .toList();
    final Map<String, _Agg> byWake = <String, _Agg>{};
    for (final HealthDataPoint p in asleep) {
      final DateTime wakeLocal = p.dateTo.toLocal();
      final DateTime day = DateTime(wakeLocal.year, wakeLocal.month, wakeLocal.day);
      final String key = _dayKey(day);
      final Duration d = p.dateTo.difference(p.dateFrom);
      if (d <= Duration.zero) {
        continue;
      }
      byWake.putIfAbsent(key, () => _Agg(day: day));
      final _Agg a = byWake[key]!;
      a.total += d;
      a.sourceName ??= p.sourceName;
    }
    final List<SleepNightSummary> out = byWake.values
        .map(
          (_Agg a) => SleepNightSummary(
            wakeDay: a.day,
            duration: a.total,
            primarySource: a.sourceName,
          ),
        )
        .toList();
    out.sort(
      (SleepNightSummary a, SleepNightSummary b) => b.wakeDay.compareTo(a.wakeDay),
    );
    return out;
  }

  String _dayKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

class _Agg {
  _Agg({required this.day});

  final DateTime day;
  Duration total = Duration.zero;
  String? sourceName;
}
