import 'package:shared_preferences/shared_preferences.dart';

/// User-tuned buffers: commute, optional due-date salience, and gentle reminders.
class DayPacingSettings {
  const DayPacingSettings({
    required this.commuteRoundTripMinutes,
    required this.commuteWeekdaysOnly,
    this.showEndOfDayCountdown = false,
    this.gentleDailyReminderHour,
  });

  final int commuteRoundTripMinutes;
  final bool commuteWeekdaysOnly;

  /// Now tab: show “time left today” line for tasks due today (off by default).
  final bool showEndOfDayCountdown;

  /// Local hour (0–23) for a once-daily gentle nudge, or null to disable.
  final int? gentleDailyReminderHour;

  static const DayPacingSettings defaults = DayPacingSettings(
    commuteRoundTripMinutes: 0,
    commuteWeekdaysOnly: true,
    showEndOfDayCountdown: false,
    gentleDailyReminderHour: null,
  );

  DayPacingSettings copyWith({
    int? commuteRoundTripMinutes,
    bool? commuteWeekdaysOnly,
    bool? showEndOfDayCountdown,
    Object? gentleDailyReminderHour = _sentinel,
  }) {
    return DayPacingSettings(
      commuteRoundTripMinutes:
          commuteRoundTripMinutes ?? this.commuteRoundTripMinutes,
      commuteWeekdaysOnly: commuteWeekdaysOnly ?? this.commuteWeekdaysOnly,
      showEndOfDayCountdown:
          showEndOfDayCountdown ?? this.showEndOfDayCountdown,
      gentleDailyReminderHour: identical(gentleDailyReminderHour, _sentinel)
          ? this.gentleDailyReminderHour
          : gentleDailyReminderHour as int?,
    );
  }
}

const Object _sentinel = Object();

const String _kCommuteRt = 'adhd_day_pacing_commute_rt_v1';
const String _kCommuteWd = 'adhd_day_pacing_commute_weekdays_v1';
const String _kShowEod = 'adhd_day_pacing_show_eod_v1';
const String _kGentleHr = 'adhd_day_pacing_gentle_hr_v1';

class DayPacingStore {
  Future<DayPacingSettings> load() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final int? gentle = prefs.getInt(_kGentleHr);
    return DayPacingSettings(
      commuteRoundTripMinutes: (prefs.getInt(_kCommuteRt) ?? 0).clamp(0, 240),
      commuteWeekdaysOnly: prefs.getBool(_kCommuteWd) ?? true,
      showEndOfDayCountdown: prefs.getBool(_kShowEod) ?? false,
      gentleDailyReminderHour:
          gentle != null ? gentle.clamp(0, 23) : null,
    );
  }

  Future<void> save(DayPacingSettings s) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kCommuteRt, s.commuteRoundTripMinutes.clamp(0, 240));
    await prefs.setBool(_kCommuteWd, s.commuteWeekdaysOnly);
    await prefs.setBool(_kShowEod, s.showEndOfDayCountdown);
    final int? gh = s.gentleDailyReminderHour;
    if (gh == null) {
      await prefs.remove(_kGentleHr);
    } else {
      await prefs.setInt(_kGentleHr, gh.clamp(0, 23));
    }
  }
}

/// Whether commute should reduce “usable” minutes for schedule hints [now] (local).
bool applyCommuteForDate(DayPacingSettings s, DateTime now) {
  if (s.commuteRoundTripMinutes <= 0) {
    return false;
  }
  if (!s.commuteWeekdaysOnly) {
    return true;
  }
  return now.weekday >= DateTime.monday && now.weekday <= DateTime.friday;
}
