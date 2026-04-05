import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// ISO date (Monday) key for the current calendar week in local time.
String currentWeekKey() {
  final DateTime now = DateTime.now();
  final DateTime day =
      DateTime(now.year, now.month, now.day);
  final DateTime monday = day.subtract(Duration(days: day.weekday - 1));
  return monday.toIso8601String().split('T').first;
}

class WeeklyTargetEntry {
  WeeklyTargetEntry({
    required this.id,
    required this.label,
    required this.target,
    required this.logged,
  });

  final String id;
  final String label;
  /// Sessions to aim for this week (1–14).
  final int target;
  final int logged;

  WeeklyTargetEntry copyWith({
    String? id,
    String? label,
    int? target,
    int? logged,
  }) {
    return WeeklyTargetEntry(
      id: id ?? this.id,
      label: label ?? this.label,
      target: target ?? this.target,
      logged: logged ?? this.logged,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'label': label,
        'target': target,
        'logged': logged,
      };

  static WeeklyTargetEntry fromJson(Map<String, dynamic> j) {
    return WeeklyTargetEntry(
      id: j['id'] as String,
      label: j['label'] as String,
      target: (j['target'] as num?)?.toInt() ?? 3,
      logged: (j['logged'] as num?)?.toInt() ?? 0,
    );
  }
}

class WeeklyTargetsState {
  WeeklyTargetsState({
    required this.weekKey,
    required this.entries,
  });

  final String weekKey;
  final List<WeeklyTargetEntry> entries;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'weekKey': weekKey,
        'entries': entries.map((WeeklyTargetEntry e) => e.toJson()).toList(),
      };

  static WeeklyTargetsState empty() =>
      WeeklyTargetsState(weekKey: currentWeekKey(), entries: <WeeklyTargetEntry>[]);

  static WeeklyTargetsState fromJson(Map<String, dynamic> j) {
    final List<dynamic> raw = j['entries'] as List<dynamic>? ?? <dynamic>[];
    return WeeklyTargetsState(
      weekKey: j['weekKey'] as String? ?? currentWeekKey(),
      entries: raw
          .map((dynamic x) =>
              WeeklyTargetEntry.fromJson(x as Map<String, dynamic>))
          .toList(),
    );
  }
}

const String _prefsKey = 'adhd_weekly_targets_v1';

class WeeklyTargetsStore {
  WeeklyTargetsStore();

  Future<WeeklyTargetsState> load() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) {
      return WeeklyTargetsState.empty();
    }
    try {
      final Map<String, dynamic> j =
          json.decode(raw) as Map<String, dynamic>;
      WeeklyTargetsState s = WeeklyTargetsState.fromJson(j);
      final String wk = currentWeekKey();
      if (s.weekKey != wk) {
        s = WeeklyTargetsState(
          weekKey: wk,
          entries: s.entries
              .map(
                (WeeklyTargetEntry e) => e.copyWith(logged: 0),
              )
              .toList(),
        );
        await save(s);
      }
      return s;
    } catch (_) {
      return WeeklyTargetsState.empty();
    }
  }

  Future<void> save(WeeklyTargetsState state) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, json.encode(state.toJson()));
  }
}
