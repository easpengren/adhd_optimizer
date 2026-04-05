import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:googleapis/calendar/v3.dart' as cal;
import 'package:googleapis/tasks/v1.dart' as tasks_api;

import 'adhd/deadline_capacity.dart';
import 'adhd/task_notes.dart';
import 'adhd/task_time_utils.dart';
import 'adhd/habit_science.dart';
import 'config/gemini_config.dart';
import 'services/day_pacing_store.dart';

const List<int> _kCommuteChoices = <int>[0, 15, 30, 45, 60, 75, 90, 120];

List<DropdownMenuItem<int>> _commuteMenuItems(int currentMinutes) {
  final Set<int> set = Set<int>.from(_kCommuteChoices);
  if (currentMinutes > 0 && !set.contains(currentMinutes)) {
    set.add(currentMinutes.clamp(0, 240));
  }
  final List<int> sorted = set.toList()..sort();
  return sorted
      .map(
        (int m) => DropdownMenuItem<int>(
          value: m,
          child: Text(m == 0 ? 'None' : '$m min'),
        ),
      )
      .toList();
}

int _commuteDropdownValueFor(
  int minutes,
  List<DropdownMenuItem<int>> items,
) {
  final List<int> values =
      items.map((DropdownMenuItem<int> e) => e.value!).toList();
  if (values.contains(minutes)) {
    return minutes;
  }
  return values.contains(0) ? 0 : values.first;
}

String _deadlineSliceSummary(List<DeadlineDaySlice> slices) {
  final List<DeadlineDaySlice> nz =
      slices.where((DeadlineDaySlice s) => s.appliedMinutes > 0).toList();
  if (nz.isEmpty) {
    return '';
  }
  final StringBuffer buf = StringBuffer('Day-by-day (first stretch):\n');
  for (int i = 0; i < nz.length && i < 8; i++) {
    final DeadlineDaySlice s = nz[i];
    buf.writeln(
      '· ${formatDeadlineDueLabel(s.date)}: ${s.appliedMinutes} min '
      'of ~${s.availableAfterPacingMinutes} min available',
    );
  }
  if (nz.length > 8) {
    buf.writeln('…');
  }
  return buf.toString().trim();
}

/// Gemini input, read-aloud, focus timer, and triage for overdue/today tasks.
class AdhdToolsTab extends StatefulWidget {
  const AdhdToolsTab({
    super.key,
    required this.geminiController,
    required this.onAddWithGemini,
    required this.geminiBusy,
    required this.geminiError,
    required this.habitGeminiController,
    required this.onCreateHabitsWithGemini,
    required this.habitBusy,
    required this.onReadAloud,
    required this.readAloudBusy,
    required this.triageTasks,
    required this.triageListId,
    required this.onSnooze,
    required this.onDelete,
    required this.triageBusy,
    required this.commuteRoundTripMinutes,
    required this.commuteWeekdaysOnly,
    required this.onCommutePacingChanged,
    required this.calendarEvents,
    this.calendarError,
    required this.dayPacing,
    this.nowTask,
    this.onApplySuggestedDue,
    required this.primaryTasksForFreeTime,
    required this.freeTimeBlockBusy,
    required this.onFreeTimeBlockNow,
  });

  final TextEditingController geminiController;
  final Future<void> Function() onAddWithGemini;
  final bool geminiBusy;
  final String? geminiError;

  final TextEditingController habitGeminiController;
  final Future<void> Function() onCreateHabitsWithGemini;
  final bool habitBusy;

  final Future<void> Function() onReadAloud;
  final bool readAloudBusy;

  final List<tasks_api.Task> triageTasks;
  final String? triageListId;
  final Future<void> Function(tasks_api.Task task) onSnooze;
  final Future<void> Function(tasks_api.Task task) onDelete;
  final bool triageBusy;

  final int commuteRoundTripMinutes;
  final bool commuteWeekdaysOnly;
  final Future<void> Function(DayPacingSettings settings) onCommutePacingChanged;

  final List<cal.Event> calendarEvents;
  final String? calendarError;
  final DayPacingSettings dayPacing;
  final tasks_api.Task? nowTask;
  final Future<void> Function(DateTime localDueDate)? onApplySuggestedDue;

  /// Incomplete tasks on the primary list — pick one for an ad-hoc “free time now” block.
  final List<tasks_api.Task> primaryTasksForFreeTime;
  final bool freeTimeBlockBusy;
  final Future<void> Function(tasks_api.Task task, int minutes) onFreeTimeBlockNow;

  @override
  State<AdhdToolsTab> createState() => _AdhdToolsTabState();
}

class _AdhdToolsTabState extends State<AdhdToolsTab> {
  static const List<int> _focusChoices = <int>[5, 15, 25, 45];
  static const List<int> _freeTimeMinuteChoices = <int>[15, 25, 30, 45, 60, 90, 120];
  static const Duration _checkInAfterStart = Duration(minutes: 2);

  String? _freeTimeTaskId;
  int _freeTimeMinutes = 25;

  int _focusMinutes = 25;
  Timer? _focusTimer;
  Timer? _midSessionCheckInTimer;
  int _focusSecondsLeft = 0;
  final TextEditingController _focusLabelController = TextEditingController();
  final TextEditingController _deadlineHoursController = TextEditingController();
  final TextEditingController _deadlineCapHoursController = TextEditingController();

  @override
  void dispose() {
    _focusTimer?.cancel();
    _midSessionCheckInTimer?.cancel();
    _focusLabelController.dispose();
    _deadlineHoursController.dispose();
    _deadlineCapHoursController.dispose();
    super.dispose();
  }

  void _fillDeadlineHoursFromNowEstimate() {
    final int? m = readEstimateMinutes(widget.nowTask?.notes);
    if (m == null || m <= 0) {
      return;
    }
    setState(() {
      _deadlineHoursController.text = (m / 60.0).toStringAsFixed(1);
    });
  }

  Future<void> _runDeadlineSuggestion() async {
    final double? totalH = double.tryParse(
      _deadlineHoursController.text.trim().replaceAll(',', '.'),
    );
    if (totalH == null || totalH <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter total hours (e.g. 8 or 12.5).')),
      );
      return;
    }
    final int totalMin = (totalH * 60.0).round();
    int? capMin;
    final String capText = _deadlineCapHoursController.text.trim();
    if (capText.isNotEmpty) {
      final double? capH = double.tryParse(capText.replaceAll(',', '.'));
      if (capH != null && capH > 0) {
        capMin = (capH * 60.0).round();
      }
    }
    if (widget.calendarError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Calendar: ${widget.calendarError}')),
      );
      return;
    }
    final DeadlineCapacityResult r = computeDeadlineFromCapacity(
      totalWorkMinutes: totalMin,
      events: widget.calendarEvents,
      now: DateTime.now(),
      pacing: widget.dayPacing,
      maxUsableMinutesPerDay: capMin,
    );
    if (!mounted) {
      return;
    }
    if (!r.ok || r.suggestedDueDate == null) {
      await showDialog<void>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: const Text('Deadline from capacity'),
          content: SingleChildScrollView(
            child: Text(r.message ?? 'Could not compute a deadline.'),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    final DateTime d = r.suggestedDueDate!;
    await showDialog<void>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Suggested due date'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  'Spreading ~${(totalMin / 60).toStringAsFixed(1)} h across your '
                  'open calendar (6am–10pm bands, minus busy events), then applying '
                  'rest + commute pacing from Tools, suggests finishing by:',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.35),
                ),
                const SizedBox(height: 12),
                Text(
                  formatDeadlineDueLabel(d),
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                if (_deadlineSliceSummary(r.slices).isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  Text(
                    _deadlineSliceSummary(r.slices),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.35),
                  ),
                ],
              ],
            ),
          ),
          actions: <Widget>[
            if (widget.onApplySuggestedDue != null &&
                widget.nowTask != null &&
                widget.nowTask!.id != null)
              FilledButton(
                onPressed: () async {
                  Navigator.of(context).pop();
                  await widget.onApplySuggestedDue!(d);
                },
                child: const Text('Set due on Now task'),
              ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  void _startFocus() {
    _focusTimer?.cancel();
    _midSessionCheckInTimer?.cancel();
    setState(() {
      _focusSecondsLeft = _focusMinutes * 60;
    });
    if (_focusMinutes >= 2) {
      _midSessionCheckInTimer = Timer(_checkInAfterStart, () {
        if (!mounted || _focusSecondsLeft <= 0) {
          return;
        }
        _showStartCheckIn();
      });
    }
    _focusTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        if (_focusSecondsLeft <= 1) {
          _focusTimer?.cancel();
          _focusTimer = null;
          _midSessionCheckInTimer?.cancel();
          _midSessionCheckInTimer = null;
          final bool wasRunning = _focusSecondsLeft > 0;
          _focusSecondsLeft = 0;
          if (wasRunning) {
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              if (!mounted) {
                return;
              }
              final String? choice =
                  await _showEndCheckIn(completedNaturally: true);
              if (mounted) {
                await _maybeOfferSkipFollowUp(choice);
              }
            });
          }
        } else {
          _focusSecondsLeft--;
        }
      });
    });
  }

  void _stopFocus() {
    _focusTimer?.cancel();
    _focusTimer = null;
    _midSessionCheckInTimer?.cancel();
    _midSessionCheckInTimer = null;
    final bool hadSession = _focusSecondsLeft > 0;
    setState(() => _focusSecondsLeft = 0);
    if (hadSession) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) {
          return;
        }
        final String? choice = await _showEndCheckIn(completedNaturally: false);
        if (mounted) {
          await _maybeOfferSkipFollowUp(choice);
        }
      });
    }
  }

  String get _focusSubject {
    final String t = _focusLabelController.text.trim();
    return t.isEmpty ? 'this session' : '“$t”';
  }

  String? _effectiveFreeTimeTaskId() {
    final List<tasks_api.Task> list = widget.primaryTasksForFreeTime;
    if (list.isEmpty) {
      return null;
    }
    if (_freeTimeTaskId != null) {
      final bool ok = list.any((tasks_api.Task t) => t.id == _freeTimeTaskId);
      if (ok) {
        return _freeTimeTaskId;
      }
    }
    final String? nowId = widget.nowTask?.id;
    if (nowId != null && list.any((tasks_api.Task t) => t.id == nowId)) {
      return nowId;
    }
    return list.first.id;
  }

  tasks_api.Task? _taskForFreeTimeOrNull() {
    final String? id = _effectiveFreeTimeTaskId();
    if (id == null) {
      return null;
    }
    for (final tasks_api.Task t in widget.primaryTasksForFreeTime) {
      if (t.id == id) {
        return t;
      }
    }
    return null;
  }

  Future<void> _showStartCheckIn() async {
    await showDialog<void>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Time box check-in'),
          content: Text(
            'Are you working on $_focusSubject?',
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.35),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Yes'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Not yet'),
            ),
          ],
        );
      },
    );
  }

  Future<String?> _showEndCheckIn({required bool completedNaturally}) async {
    return showDialog<String>(
      context: context,
      builder: (BuildContext context) {
        final String body = completedNaturally
            ? 'Did you work on $_focusSubject?'
            : 'You ended the timer early. Any progress on $_focusSubject?';
        return AlertDialog(
          title: const Text('Time box check-in'),
          content: Text(
            body,
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.35),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop('yes'),
              child: const Text('Yes'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop('partly'),
              child: const Text('Partly'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop('not_really'),
              child: const Text('Not really'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop('skip'),
              child: const Text('Skip'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _maybeOfferSkipFollowUp(String? choice) async {
    if (choice == null || choice == 'yes') {
      return;
    }
    final tasks_api.Task? t = widget.nowTask;
    if (t == null) {
      if (!mounted) {
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: const Text('Skipped this block'),
          content: const Text(
            'Try to cram the work into another session soon, or pick a task on the Now tab '
            'to extend a soft deadline.',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    if (effectiveDeadlineKind(t.notes) == DeadlineKind.hard) {
      if (!mounted) {
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: const Text('Hard deadline'),
          content: const Text(
            'This task has a hard due date—it won’t move here. Cram the work into another '
            'time box, or change to a soft deadline on the Now tab if the date can change.',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    if (widget.onApplySuggestedDue == null) {
      return;
    }
    if (!mounted) {
      return;
    }
    final String? action = await showDialog<String>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Skipped this time block'),
          content: const Text(
            'Do you want to cram the rest into another session, or move the due date?',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop('cram'),
              child: const Text('Cram into another time box'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop('extend'),
              child: const Text('Extend the deadline'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Not now'),
            ),
          ],
        );
      },
    );
    if (!mounted) {
      return;
    }
    if (action == 'cram') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'When you can, start another focus block—smaller steps still count.',
          ),
        ),
      );
    } else if (action == 'extend') {
      final DateTime now = DateTime.now();
      final DateTime today = DateTime(now.year, now.month, now.day);
      final DateTime? dueUtc = parseTaskDueUtc(t.due);
      DateTime initial = today.add(const Duration(days: 1));
      if (dueUtc != null) {
        final DateTime dl = dueUtc.toLocal();
        final DateTime d = DateTime(dl.year, dl.month, dl.day);
        if (!d.isBefore(today)) {
          initial = d;
        }
      }
      final DateTime? picked = await showDatePicker(
        context: context,
        initialDate: initial,
        firstDate: today,
        lastDate: today.add(const Duration(days: 730)),
      );
      if (picked != null && mounted) {
        await widget.onApplySuggestedDue!(picked);
      }
    }
  }

  String _formatFocus(int totalSeconds) {
    final int m = totalSeconds ~/ 60;
    final int s = totalSeconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DateTime now = DateTime.now();
    final int? nowEstimateMin = readEstimateMinutes(widget.nowTask?.notes);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Text('Gemini', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        TextField(
          controller: widget.geminiController,
          minLines: 3,
          maxLines: 8,
          decoration: InputDecoration(
            labelText: 'Describe tasks in plain language',
            hintText:
                'e.g. Finish report by Friday; subtasks: outline, draft; buy milk',
            border: const OutlineInputBorder(),
            helperText: GeminiConfig.hasApiKey
                ? 'Goes to the list on Projects. Gemini fills time estimates (minutes) when you do not.'
                : 'Set GEMINI_API_KEY to enable smart parsing.',
          ),
        ),
        if (widget.geminiError != null) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            widget.geminiError!,
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ],
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: (!GeminiConfig.hasApiKey || widget.geminiBusy)
              ? null
              : () => unawaited(widget.onAddWithGemini()),
          icon: widget.geminiBusy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.auto_awesome),
          label: const Text('Add with Gemini'),
        ),
        const SizedBox(height: 24),
        Text('Habit blocks (calendar)', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        ExpansionTile(
          initiallyExpanded: false,
          title: Text(
            'What research suggests',
            style: theme.textTheme.titleSmall,
          ),
          subtitle: Text(
            'Spacing, cues, small sessions — from habit and learning research',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
            ),
          ),
          children: <Widget>[
            for (
              final ({String title, String detail}) item in habitScienceSummaryItems()
            )
              ListTile(
                dense: true,
                title: Text(item.title),
                subtitle: Text(
                  item.detail,
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.35),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Describe habits to protect on your calendar — music, cleaning, exercise. '
          'Gemini uses the ideas above when it picks duration, time of day, and repeat pattern.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: widget.habitGeminiController,
          minLines: 2,
          maxLines: 6,
          decoration: InputDecoration(
            labelText: 'Habits to schedule',
            hintText:
                'e.g. Piano Sat & Sun mornings 45m; clean kitchen every Sunday evening',
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: (!GeminiConfig.hasApiKey || widget.habitBusy)
              ? null
              : () => unawaited(widget.onCreateHabitsWithGemini()),
          icon: widget.habitBusy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.repeat_outlined),
          label: const Text('Create habit blocks on Calendar'),
        ),
        const SizedBox(height: 24),
        Text('Read aloud', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(
          'Uses Gemini to phrase your current Projects list nicely, then speaks it.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: widget.readAloudBusy ? null : () => unawaited(widget.onReadAloud()),
          icon: widget.readAloudBusy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.record_voice_over_outlined),
          label: const Text('Read this list aloud'),
        ),
        const SizedBox(height: 24),
        Text('Free time now', style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(
          'Unexpected open time? Say how long you’ll spend on a project even if it was '
          'budgeted for later—we’ll put a block on your calendar starting now so your day stays honest.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(height: 8),
        if (widget.primaryTasksForFreeTime.isEmpty)
          Text(
            'No tasks on your primary list.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
            ),
          )
        else ...<Widget>[
          DropdownButtonFormField<String>(
            value: _effectiveFreeTimeTaskId(),
            decoration: const InputDecoration(
              labelText: 'Project / task',
              border: OutlineInputBorder(),
            ),
            items: widget.primaryTasksForFreeTime
                .where((tasks_api.Task t) => t.id != null)
                .map(
                  (tasks_api.Task t) => DropdownMenuItem<String>(
                    value: t.id,
                    child: Text(
                      t.title ?? 'Untitled',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: widget.calendarError != null
                ? null
                : (String? id) => setState(() => _freeTimeTaskId = id),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              const Text('Minutes'),
              const SizedBox(width: 12),
              DropdownButton<int>(
                value: _freeTimeMinutes,
                items: _freeTimeMinuteChoices
                    .map(
                      (int m) => DropdownMenuItem<int>(
                        value: m,
                        child: Text('$m min'),
                      ),
                    )
                    .toList(),
                onChanged: widget.calendarError != null
                    ? null
                    : (int? m) {
                        if (m != null) {
                          setState(() => _freeTimeMinutes = m);
                        }
                      },
              ),
            ],
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: widget.calendarError != null ||
                    widget.freeTimeBlockBusy ||
                    _taskForFreeTimeOrNull() == null
                ? null
                : () {
                    final tasks_api.Task? t = _taskForFreeTimeOrNull();
                    if (t != null) {
                      unawaited(widget.onFreeTimeBlockNow(t, _freeTimeMinutes));
                    }
                  },
            icon: widget.freeTimeBlockBusy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.event_available_outlined),
            label: const Text('Block this on Calendar now'),
          ),
        ],
        const SizedBox(height: 24),
        Text('Deadline from capacity', style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(
          'For consulting-style work: enter total hours for the engagement. Each day we use '
          'your calendar’s free time (same 6am–10pm band as Schedule), then the rest and '
          'commute buffers from below. Optionally cap hours per day on this project.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _deadlineHoursController,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Total work (hours)',
            hintText: 'e.g. 12',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _deadlineCapHoursController,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Max hours per day on this project (optional)',
            hintText: 'Leave empty = use full availability each day',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            FilledButton.tonalIcon(
              onPressed: nowEstimateMin != null && nowEstimateMin > 0
                  ? _fillDeadlineHoursFromNowEstimate
                  : null,
              icon: const Icon(Icons.download_outlined, size: 18),
              label: const Text('Use Now task estimate'),
            ),
            FilledButton.icon(
              onPressed: widget.calendarError != null ? null : _runDeadlineSuggestion,
              icon: const Icon(Icons.event_note_outlined),
              label: const Text('Suggest deadline'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Text('Travel & pacing', style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(
          'Rough round-trip commute to work. Schedule hints subtract it (with rest) on days you choose.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            const Text('Commute (round trip)'),
            const SizedBox(width: 12),
            DropdownButton<int>(
              value: _commuteDropdownValueFor(
                widget.commuteRoundTripMinutes,
                _commuteMenuItems(widget.commuteRoundTripMinutes),
              ),
              items: _commuteMenuItems(widget.commuteRoundTripMinutes),
              onChanged: (int? m) async {
                if (m == null) {
                  return;
                }
                await widget.onCommutePacingChanged(
                  DayPacingSettings(
                    commuteRoundTripMinutes: m,
                    commuteWeekdaysOnly: widget.commuteWeekdaysOnly,
                  ),
                );
              },
            ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Apply commute Mon–Fri only'),
          value: widget.commuteWeekdaysOnly,
          onChanged: (bool b) async {
            await widget.onCommutePacingChanged(
              DayPacingSettings(
                commuteRoundTripMinutes: widget.commuteRoundTripMinutes,
                commuteWeekdaysOnly: b,
              ),
            );
          },
        ),
        const SizedBox(height: 24),
        Text('Focus timer', style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(
          'Optional label below. About two minutes after you start, we’ll ask if you’re on task; '
          'when time is up (or you tap Stop), we’ll ask how it went.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _focusLabelController,
          enabled: _focusSecondsLeft <= 0,
          decoration: const InputDecoration(
            labelText: 'What are you focusing on? (optional)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            DropdownButton<int>(
              value: _focusMinutes,
              items: _focusChoices
                  .map(
                    (int m) => DropdownMenuItem<int>(
                      value: m,
                      child: Text('$m min'),
                    ),
                  )
                  .toList(),
              onChanged: _focusSecondsLeft > 0
                  ? null
                  : (int? v) {
                      if (v != null) {
                        setState(() => _focusMinutes = v);
                      }
                    },
            ),
            const SizedBox(width: 12),
            FilledButton(
              onPressed: _focusSecondsLeft > 0 ? null : _startFocus,
              child: const Text('Start'),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: _focusSecondsLeft > 0 ? _stopFocus : null,
              child: const Text('Stop'),
            ),
          ],
        ),
        if (_focusSecondsLeft > 0) ...<Widget>[
          const SizedBox(height: 12),
          Text(
            _formatFocus(_focusSecondsLeft),
            style: theme.textTheme.headlineSmall?.copyWith(
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ],
        const SizedBox(height: 24),
        Text('Triage', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          'Overdue and due today (primary list). Snooze pushes due +7 days.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(height: 8),
        if (widget.triageListId == null)
          const Text('No primary list.')
        else if (widget.triageTasks.isEmpty)
          const Text('Nothing urgent — you are clear.')
        else
          ...widget.triageTasks.map((tasks_api.Task t) {
            final int? est = readEstimateMinutes(t.notes);
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                title: Text(t.title ?? 'Untitled'),
                subtitle: Text(
                  '${describeDue(t, now)}${est != null ? ' · ~$est min' : ''}',
                ),
                trailing: widget.triageBusy
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          IconButton(
                            tooltip: 'Snooze 7 days',
                            icon: const Icon(Icons.snooze),
                            onPressed: () => unawaited(widget.onSnooze(t)),
                          ),
                          IconButton(
                            tooltip: 'Delete',
                            icon: Icon(
                              Icons.delete_outline,
                              color: theme.colorScheme.error,
                            ),
                            onPressed: () => unawaited(widget.onDelete(t)),
                          ),
                        ],
                      ),
              ),
            );
          }),
      ],
    );
  }
}
