import 'dart:async';

import 'package:flutter/material.dart';
import 'package:googleapis/calendar/v3.dart' as cal;
import 'package:googleapis/tasks/v1.dart' as tasks_api;

import '../adhd/calendar_gaps.dart';
import '../adhd/free_hours.dart';
import '../adhd/rest_pacing.dart';
import '../adhd/task_notes.dart';
import '../adhd/task_time_utils.dart';

/// Maps a vertical tap on the “today” timeline to a rounded start time (6am–10pm band).
DateTime suggestedStartFromScheduleTimelineY({
  required double dy,
  required double height,
  required DateTime now,
  int dayStartHour = 6,
  int dayEndHour = 22,
  int roundMinutes = 15,
}) {
  final DateTime day = DateTime(now.year, now.month, now.day);
  final DateTime winStart = DateTime(day.year, day.month, day.day, dayStartHour, 0);
  final DateTime winEnd = DateTime(day.year, day.month, day.day, dayEndHour, 0);
  final double totalMs = winEnd.difference(winStart).inMilliseconds.toDouble();
  if (height <= 0 || totalMs <= 0) {
    return winStart;
  }
  final double t = (dy / height).clamp(0.0, 1.0);
  final DateTime raw = winStart.add(
    Duration(milliseconds: (totalMs * t).round()),
  );
  final int mins = raw.hour * 60 + raw.minute;
  final int rounded =
      ((mins + roundMinutes ~/ 2) ~/ roundMinutes) * roundMinutes;
  final DateTime slot =
      DateTime(day.year, day.month, day.day, rounded ~/ 60, rounded % 60);
  final DateTime lastStart =
      winEnd.subtract(const Duration(minutes: 15));
  if (slot.isBefore(winStart)) {
    return winStart;
  }
  if (slot.isAfter(lastStart)) {
    return lastStart;
  }
  return slot;
}

/// Visual map: week strip (busy vs free) + today’s timeline + due/estimate summary.
class ScheduleMapView extends StatelessWidget {
  const ScheduleMapView({
    super.key,
    required this.events,
    required this.tasks,
    this.calendarError,
    this.commuteRoundTripMinutes = 0,
    this.applyCommuteToday = false,
    this.onAddEventAtTime,
  });

  final List<cal.Event> events;
  final List<tasks_api.Task> tasks;
  final String? calendarError;

  /// When set, the “Today” timeline opens the add-event flow with a suggested start time.
  final Future<void> Function(DateTime suggestedStartLocal)? onAddEventAtTime;

  /// Round-trip commute (both directions), minutes; 0 = not set.
  final int commuteRoundTripMinutes;

  /// When true, [commuteRoundTripMinutes] is subtracted in “usable time” hints for today.
  final bool applyCommuteToday;

  static const int _dayStartHour = 6;
  static const int _dayEndHour = 22;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final DateTime now = DateTime.now();

    if (calendarError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Calendar: $calendarError',
            textAlign: TextAlign.center,
            style: TextStyle(color: cs.error),
          ),
        ),
      );
    }

    final List<DateTime> days = List<DateTime>.generate(7, (int i) {
      final DateTime d = DateTime(now.year, now.month, now.day);
      return d.add(Duration(days: i));
    });

    final FreeTimeResult todayRemainder = computeFreeTime(
      windowStart: now,
      windowEnd: _windowEnd(days.first),
      events: events,
      maxBlockingLabels: 0,
    );
    final _DueSummary due0 = _dueSummaryForDay(tasks, days.first);
    final String insight = _buildInsight(
      todayRemainder: todayRemainder,
      due: due0,
      commuteRoundTripMinutes: commuteRoundTripMinutes,
      applyCommuteToday: applyCommuteToday,
    );

    final List<DateTime> emptyWeekdays =
        upcomingEmptyWeekdays(events, now, lookAheadDays: 14);
    final String? gapPrompt = emptyWeekdays.isEmpty
        ? null
        : _buildCalendarGapPrompt(emptyWeekdays);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: <Widget>[
        Text(
          'Schedule map',
          style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Text(
          '6am–10pm bands: jade ≈ open time, cinnabar ≈ calendar (busy). '
          'Tap the timeline to add a block to Google Calendar. '
          'Open time includes room to rest, not only tasks.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: cs.onSurface.withValues(alpha: 0.65),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.85),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              insight,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.35),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          color: cs.secondaryContainer.withValues(alpha: 0.4),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(Icons.self_improvement_outlined, color: cs.secondary, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'If your brain tires easily, protect downtime. This app will not '
                    'treat every open minute as something you “should” fill—rest is part of a realistic day.',
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (gapPrompt != null) ...<Widget>[
          const SizedBox(height: 12),
          Card(
            color: cs.tertiaryContainer.withValues(alpha: 0.35),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(Icons.calendar_month_outlined, color: cs.tertiary, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      gapPrompt,
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: <Widget>[
            _legendDot(cs.primary.withValues(alpha: 0.5), 'Open'),
            const SizedBox(width: 14),
            _legendDot(cs.error.withValues(alpha: 0.65), 'Calendar'),
            const SizedBox(width: 14),
            Icon(Icons.flag_outlined, size: 16, color: cs.tertiary),
            const SizedBox(width: 4),
            Text('Due', style: theme.textTheme.labelSmall),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 112,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: days.map((DateTime d) {
              final bool isToday = _isSameDate(d, now);
              final FreeTimeResult fr = computeFreeTime(
                windowStart: _stripWindowStart(d, now),
                windowEnd: _windowEnd(d),
                events: events,
                maxBlockingLabels: 0,
              );
              final _DueSummary due = _dueSummaryForDay(tasks, d);
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: _DayStrip(
                    day: d,
                    isToday: isToday,
                    freeFraction: fr.window.inMilliseconds <= 0
                        ? 0
                        : fr.free.inMilliseconds / fr.window.inMilliseconds,
                    busyFraction: fr.window.inMilliseconds <= 0
                        ? 0
                        : fr.busy.inMilliseconds / fr.window.inMilliseconds,
                    dueCount: due.count,
                    estTotal: due.estMinutes,
                    colorScheme: cs,
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Today',
          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 300,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SizedBox(
                width: 38,
                child: _HourLabels(
                  startHour: _dayStartHour,
                  endHour: _dayEndHour,
                  color: cs.onSurface.withValues(alpha: 0.45),
                ),
              ),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: LayoutBuilder(
                    builder: (BuildContext context, BoxConstraints constraints) {
                      final Widget painted = CustomPaint(
                        painter: _TodayTimelinePainter(
                          events: events,
                          now: now,
                          colorScheme: cs,
                          dayStartHour: _dayStartHour,
                          dayEndHour: _dayEndHour,
                        ),
                        child: const SizedBox.expand(),
                      );
                      if (onAddEventAtTime == null) {
                        return painted;
                      }
                      return Tooltip(
                        message: 'Tap to add a calendar event',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (TapUpDetails d) {
                            final DateTime suggested =
                                suggestedStartFromScheduleTimelineY(
                              dy: d.localPosition.dy,
                              height: constraints.maxHeight,
                              now: now,
                              dayStartHour: _dayStartHour,
                              dayEndHour: _dayEndHour,
                            );
                            unawaited(onAddEventAtTime!(suggested));
                          },
                          child: painted,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        if (due0.titles.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          Text(
            'Due today',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: due0.titles.map((String title) {
              return Chip(
                label: Text(
                  title,
                  style: theme.textTheme.labelMedium,
                ),
                visualDensity: VisualDensity.compact,
                side: BorderSide(color: cs.outline.withValues(alpha: 0.35)),
                avatar: Icon(Icons.flag_outlined, size: 16, color: cs.tertiary),
              );
            }).toList(),
          ),
        ],
      ],
    );
  }

  static DateTime _windowEnd(DateTime day) {
    return DateTime(day.year, day.month, day.day, _dayEndHour, 0);
  }

  static DateTime _windowStartPlain(DateTime day) {
    return DateTime(day.year, day.month, day.day, _dayStartHour, 0);
  }

  /// For the week strip, “remaining” day for today; full band for future days.
  static DateTime _stripWindowStart(DateTime day, DateTime now) {
    final DateTime w0 = _windowStartPlain(day);
    final DateTime startOfDay = DateTime(day.year, day.month, day.day);
    if (startOfDay.isAfter(DateTime(now.year, now.month, now.day))) {
      return w0;
    }
    if (startOfDay.isBefore(DateTime(now.year, now.month, now.day))) {
      return w0;
    }
    final DateTime n = now.isAfter(w0) ? now : w0;
    return n;
  }

  static bool _isSameDate(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  static Widget _legendDot(Color c, String label) {
    return Builder(
      builder: (BuildContext context) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: c,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 6),
            Text(label, style: Theme.of(context).textTheme.labelSmall),
          ],
        );
      },
    );
  }

  static String _buildCalendarGapPrompt(List<DateTime> emptyWeekdays) {
    if (emptyWeekdays.isEmpty) {
      return '';
    }
    final String tail =
        'If you use Google Calendar for work, school, or other fixed blocks, '
        'adding them keeps free-time and habit planning realistic.';
    if (emptyWeekdays.length <= 3) {
      final String names =
          emptyWeekdays.map(formatGapDayLabel).join(', ');
      return 'These upcoming weekdays have nothing between 6am and 10pm: $names. '
          '$tail';
    }
    return '${emptyWeekdays.length} upcoming weekdays look empty between 6am and 10pm '
        '(starting ${formatGapDayLabel(emptyWeekdays.first)}). $tail';
  }

  static String _buildInsight({
    required FreeTimeResult todayRemainder,
    required _DueSummary due,
    required int commuteRoundTripMinutes,
    required bool applyCommuteToday,
  }) {
    final int freeMin = todayRemainder.free.inMinutes;
    final int busyMin = todayRemainder.busy.inMinutes;
    final String freeH = formatHoursOneDecimal(todayRemainder.free);
    final int usableMin = usableMinutesAfterRestCommute(
      freeMin,
      commuteRoundTripMinutes: commuteRoundTripMinutes,
      applyCommute: applyCommuteToday,
    );
    final String usableH = formatHoursOneDecimal(Duration(minutes: usableMin));
    final String bufferHint = _bufferHintSentence(
      applyCommuteToday: applyCommuteToday,
      commuteRoundTripMinutes: commuteRoundTripMinutes,
    );

    if (due.count == 0) {
      String tail =
          'None of that has to be “productive”—rest is fine.';
      if (applyCommuteToday && commuteRoundTripMinutes > 0) {
        tail +=
            ' Commute (~$commuteRoundTripMinutes min round trip) is counted in pacing below.';
      }
      return 'About $freeH h open on your calendar between now and 10pm '
          '(~$busyMin min already booked). $tail';
    }
    final String estLine = due.estMinutes > 0
        ? ' Estimates on those tasks: ~${due.estMinutes} min.'
        : '';
    if (usableMin < 45 && due.estMinutes > usableMin && due.estMinutes > 0) {
      return 'Heads up: about $freeH h looks open before 10pm, but $bufferHint '
          'only ~$usableH h may feel available for tasks—while ~${due.estMinutes} min is '
          'estimated for ${due.count} due task(s). It is okay to trim, delegate, or move something.';
    }
    final String usablePhrase = applyCommuteToday && commuteRoundTripMinutes > 0
        ? '(~$usableH h after ~${kDefaultReservedRestMinutesPerDay} min rest and '
            '~$commuteRoundTripMinutes min commute)'
        : '(~$usableH h if you reserve rest)';
    return 'About $freeH h open before 10pm with ~$busyMin min on the calendar '
        '$usablePhrase. ${due.count} task(s) due today.$estLine';
  }

  static String _bufferHintSentence({
    required bool applyCommuteToday,
    required int commuteRoundTripMinutes,
  }) {
    final bool c = applyCommuteToday && commuteRoundTripMinutes > 0;
    if (c) {
      return 'after a rough ${kDefaultReservedRestMinutesPerDay} min rest buffer and '
          '~$commuteRoundTripMinutes min commute';
    }
    return 'after a rough ${kDefaultReservedRestMinutesPerDay} min rest buffer';
  }
}

class _DueSummary {
  _DueSummary({
    required this.count,
    required this.estMinutes,
    required this.titles,
  });

  final int count;
  final int estMinutes;
  final List<String> titles;
}

_DueSummary _dueSummaryForDay(List<tasks_api.Task> tasks, DateTime day) {
  final List<String> titles = <String>[];
  int est = 0;
  for (final tasks_api.Task t in tasks) {
    final DateTime? dueUtc = parseTaskDueUtc(t.due);
    if (dueUtc == null) {
      continue;
    }
    final DateTime l = dueUtc.toLocal();
    if (l.year != day.year || l.month != day.month || l.day != day.day) {
      continue;
    }
    titles.add(t.title ?? 'Untitled');
    est += readEstimateMinutes(t.notes) ?? 0;
  }
  return _DueSummary(count: titles.length, estMinutes: est, titles: titles);
}

class _DayStrip extends StatelessWidget {
  const _DayStrip({
    required this.day,
    required this.isToday,
    required this.freeFraction,
    required this.busyFraction,
    required this.dueCount,
    required this.estTotal,
    required this.colorScheme,
  });

  final DateTime day;
  final bool isToday;
  final double freeFraction;
  final double busyFraction;
  final int dueCount;
  final int estTotal;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    const List<String> wdNames = <String>[
      'Mon',
      'Tue',
      'Wed',
      'Thu',
      'Fri',
      'Sat',
      'Sun',
    ];
    final String wd = wdNames[day.weekday - 1];
    final double f = freeFraction.clamp(0.0, 1.0);
    final double b = busyFraction.clamp(0.0, 1.0);
    double freeVis = f;
    double busyVis = b;
    if (freeVis + busyVis > 1) {
      busyVis = busyVis / (freeVis + busyVis);
      freeVis = 1 - busyVis;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          wd,
          textAlign: TextAlign.center,
          style: theme.textTheme.labelSmall?.copyWith(
            color: isToday ? colorScheme.primary : null,
            fontWeight: isToday ? FontWeight.bold : null,
          ),
        ),
        Text(
          '${day.month}/${day.day}',
          textAlign: TextAlign.center,
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 10,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: isToday
                    ? colorScheme.primary.withValues(alpha: 0.6)
                    : colorScheme.outline.withValues(alpha: 0.25),
                width: isToday ? 1.5 : 1,
              ),
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
            ),
            child: Column(
              children: <Widget>[
                Expanded(
                  flex: (freeVis * 1000).round().clamp(1, 1000),
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
                      color: colorScheme.primary.withValues(alpha: 0.42),
                    ),
                  ),
                ),
                Expanded(
                  flex: (busyVis * 1000).round().clamp(1, 1000),
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius:
                          const BorderRadius.vertical(bottom: Radius.circular(5)),
                      color: colorScheme.error.withValues(alpha: 0.55),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          dueCount > 0 ? '$dueCount due' : '—',
          textAlign: TextAlign.center,
          style: theme.textTheme.labelSmall?.copyWith(fontSize: 9),
        ),
        if (estTotal > 0)
          Text(
            '~${estTotal}m',
            textAlign: TextAlign.center,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 8,
              color: colorScheme.tertiary,
            ),
          ),
      ],
    );
  }
}

class _HourLabels extends StatelessWidget {
  const _HourLabels({
    required this.startHour,
    required this.endHour,
    required this.color,
  });

  final int startHour;
  final int endHour;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final int span = endHour - startHour;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: List<Widget>.generate(span + 1, (int i) {
        final int h = startHour + i;
        final bool isPm = h >= 12;
        final int h12 = h > 12 ? h - 12 : (h == 0 ? 12 : h);
        return Expanded(
          child: Align(
            alignment: Alignment.topRight,
            child: Text(
              '$h12 ${isPm ? 'p' : 'a'}',
              style: TextStyle(fontSize: 10, color: color, height: 0.9),
            ),
          ),
        );
      }),
    );
  }
}

class _TodayTimelinePainter extends CustomPainter {
  _TodayTimelinePainter({
    required this.events,
    required this.now,
    required this.colorScheme,
    required this.dayStartHour,
    required this.dayEndHour,
  });

  final List<cal.Event> events;
  final DateTime now;
  final ColorScheme colorScheme;
  final int dayStartHour;
  final int dayEndHour;

  @override
  void paint(Canvas canvas, Size size) {
    final DateTime day = DateTime(now.year, now.month, now.day);
    final DateTime start = DateTime(day.year, day.month, day.day, dayStartHour, 0);
    final DateTime end = DateTime(day.year, day.month, day.day, dayEndHour, 0);
    final double totalMs = end.difference(start).inMilliseconds.toDouble();
    if (totalMs <= 0) {
      return;
    }

    final Paint grid = Paint()
      ..color = colorScheme.outline.withValues(alpha: 0.12)
      ..strokeWidth = 1;
    for (int h = dayStartHour + 1; h < dayEndHour; h++) {
      final DateTime tick = DateTime(day.year, day.month, day.day, h, 0);
      final double y =
          tick.difference(start).inMilliseconds / totalMs * size.height;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    final List<cal.Event> todayEvents = <cal.Event>[];
    for (final cal.Event e in events) {
      final ({DateTime start, DateTime endExclusive})? iv =
          parseCalendarEventInterval(e);
      if (iv == null) {
        continue;
      }
      if (iv.endExclusive.isBefore(start) || !iv.start.isBefore(end)) {
        continue;
      }
      todayEvents.add(e);
    }

    final Paint busyPaint = Paint()
      ..color = colorScheme.error.withValues(alpha: 0.62)
      ..style = PaintingStyle.fill;

    for (final cal.Event e in todayEvents) {
      final ({DateTime start, DateTime endExclusive})? iv =
          parseCalendarEventInterval(e);
      if (iv == null) {
        continue;
      }
      final DateTime a = iv.start.isBefore(start) ? start : iv.start;
      final DateTime b = iv.endExclusive.isAfter(end) ? end : iv.endExclusive;
      if (!b.isAfter(a)) {
        continue;
      }
      final double y0 = a.difference(start).inMilliseconds / totalMs * size.height;
      final double y1 = b.difference(start).inMilliseconds / totalMs * size.height;
      final RRect r = RRect.fromRectAndRadius(
        Rect.fromLTRB(4, y0, size.width - 4, y1),
        const Radius.circular(4),
      );
      canvas.drawRRect(r, busyPaint);

      final String? title = e.summary;
      if (title != null && title.isNotEmpty && y1 - y0 > 14) {
        final TextPainter tp = TextPainter(
          text: TextSpan(
            text: title.length > 42 ? '${title.substring(0, 40)}…' : title,
            style: TextStyle(
              color: colorScheme.onError.withValues(alpha: 0.95),
              fontSize: 11,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 2,
          ellipsis: '…',
        )..layout(maxWidth: size.width - 16);
        tp.paint(canvas, Offset(8, y0 + 3));
      }
    }

    final double nowY =
        now.difference(start).inMilliseconds / totalMs * size.height;
    if (nowY >= 0 && nowY <= size.height) {
      final Paint line = Paint()
        ..color = colorScheme.primary
        ..strokeWidth = 2;
      canvas.drawLine(Offset(0, nowY), Offset(size.width, nowY), line);
      canvas.drawCircle(Offset(4, nowY), 4, Paint()..color = colorScheme.primary);
    }
  }

  @override
  bool shouldRepaint(covariant _TodayTimelinePainter oldDelegate) {
    return oldDelegate.now.millisecondsSinceEpoch !=
            now.millisecondsSinceEpoch ||
        oldDelegate.events.length != events.length;
  }
}
