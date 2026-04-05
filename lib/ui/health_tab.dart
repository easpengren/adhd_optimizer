import 'dart:async';

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../services/health_sync_service.dart';

/// Health Connect / Apple Health: sleep from apps like Sleep as Android; room for exercise later.
class HealthTab extends StatefulWidget {
  const HealthTab({super.key});

  @override
  State<HealthTab> createState() => _HealthTabState();
}

class _HealthTabState extends State<HealthTab> {
  final HealthSyncService _health = HealthSyncService();
  bool _loading = true;
  bool _ready = false;
  bool _hasAccess = false;
  String? _error;
  List<SleepNightSummary> _nights = <SleepNightSummary>[];

  @override
  void initState() {
    super.initState();
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    if (!HealthSyncService.isSupported) {
      setState(() {
        _loading = false;
        _ready = false;
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final bool ready = await _health.platformReady();
      final bool access = await _health.hasSleepReadAccess();
      List<SleepNightSummary> nights = <SleepNightSummary>[];
      if (access) {
        nights = await _health.fetchRecentSleep(days: 7);
      }
      if (mounted) {
        setState(() {
          _ready = ready;
          _hasAccess = access;
          _nights = nights;
          _loading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _requestAccess() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (Platform.isAndroid && !await _health.platformReady()) {
        await _health.installHealthConnectFromStore();
        if (mounted) {
          setState(() => _loading = false);
        }
        return;
      }
      await _health.requestSleepReadAccess();
      await _bootstrap();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    try {
      final List<SleepNightSummary> nights =
          await _health.fetchRecentSleep(days: 7);
      final bool access = await _health.hasSleepReadAccess();
      if (mounted) {
        setState(() {
          _nights = nights;
          _hasAccess = access;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;

    if (kIsWeb || !HealthSyncService.isSupported) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Health sync is available on Android and iOS only.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge?.copyWith(color: cs.outline),
          ),
        ),
      );
    }

    if (_loading && _nights.isEmpty && _error == null) {
      return const Center(child: CircularProgressIndicator());
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: <Widget>[
        Text(
          'Health',
          style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(
          'Sleep is read from Apple Health or Google Health Connect — '
          'including data from Sleep as Android once you enable Health Connect there.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: cs.onSurface.withValues(alpha: 0.7),
            height: 1.35,
          ),
        ),
        const SizedBox(height: 16),
        if (!_ready && Platform.isAndroid)
          Card(
            color: cs.errorContainer.withValues(alpha: 0.35),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Install Health Connect',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Google Health Connect must be installed to read sleep. '
                    'Tap below to open the Play Store, install it, then return here.',
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    onPressed: _loading ? null : _requestAccess,
                    child: const Text('Open Health Connect install'),
                  ),
                ],
              ),
            ),
          ),
        if (_ready || !Platform.isAndroid) ...<Widget>[
          Row(
            children: <Widget>[
              FilledButton(
                onPressed: _loading ? null : _requestAccess,
                child: Text(_hasAccess ? 'Update permissions' : 'Connect sleep'),
              ),
              const SizedBox(width: 12),
              OutlinedButton(
                onPressed: !_hasAccess || _loading ? null : _refresh,
                child: const Text('Refresh'),
              ),
            ],
          ),
        ],
        if (_error != null) ...<Widget>[
          const SizedBox(height: 12),
          Text(
            _error!,
            style: theme.textTheme.bodySmall?.copyWith(color: cs.error),
          ),
        ],
        const SizedBox(height: 20),
        Text(
          'Recent sleep',
          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        if (!_hasAccess)
          Text(
            'Connect to show nights synced from Health Connect or Apple Health.',
            style: theme.textTheme.bodyMedium?.copyWith(color: cs.outline),
          )
        else if (_nights.isEmpty)
          Text(
            'No sleep sessions in the last week. '
            'Check that Sleep as Android (or your tracker) is writing to Health Connect.',
            style: theme.textTheme.bodyMedium?.copyWith(color: cs.outline),
          )
        else
          ..._nights.map(
            (SleepNightSummary n) => Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                title: Text(_formatWakeDay(n.wakeDay)),
                subtitle: n.primarySource != null && n.primarySource!.isNotEmpty
                    ? Text(n.primarySource!)
                    : null,
                trailing: Text(
                  n.durationLabel,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: cs.primary,
                  ),
                ),
              ),
            ),
          ),
        const SizedBox(height: 28),
        Text(
          'Exercise',
          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Card(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.85),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'Workouts and activity can plug into the same Health store later '
              '(steps, runs, etc.).',
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.35),
            ),
          ),
        ),
      ],
    );
  }

  String _formatWakeDay(DateTime d) {
    const List<String> wd = <String>[
      'Mon',
      'Tue',
      'Wed',
      'Thu',
      'Fri',
      'Sat',
      'Sun',
    ];
    final String w = wd[d.weekday - 1];
    return '$w ${d.month}/${d.day}/${d.year}';
  }
}
