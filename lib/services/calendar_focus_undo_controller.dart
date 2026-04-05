import 'package:googleapis/calendar/v3.dart' as cal_api;

import '../adhd/two_level_undo.dart';
import '../google_tasks_repository.dart';

// -----------------------------------------------------------------------------
// AI / maintainer quick reference
// -----------------------------------------------------------------------------
// Purpose: Two-step undo for focus blocks created via
//   [GoogleTasksRepository.insertBudgetBlockOnPrimary] (Now "Budget on Calendar",
//   Tools "free time starting now").
// Contract:
//   - After each successful insert, call [registerCreatedEvent] with the API
//     [cal_api.Event] (uses [Event.id]).
//   - On sign-out, call [clear].
//   - UI: call [undoLast] from the app bar or SnackBar; show feedback from
//     [CalendarFocusUndoResult] (success snackbar, failure -> surface error).
// Related: [TwoLevelUndoStack], [GoogleTasksRepository.deletePrimaryCalendarEvent].
// -----------------------------------------------------------------------------

/// Fired whenever undo depth, in-progress state, or registration changes so the
/// widget tree can [setState] and refresh tooltips / enabled flags.
typedef CalendarFocusUndoOnChanged = void Function();

/// Result of [CalendarFocusUndoController.undoLast] — use a switch for handling.
sealed class CalendarFocusUndoResult {
  const CalendarFocusUndoResult();
}

/// Calendar event was deleted and [reloadCalendarEvents] ran.
final class CalendarFocusUndoSuccess extends CalendarFocusUndoResult {
  const CalendarFocusUndoSuccess();
}

/// Stack was empty (nothing to pop).
final class CalendarFocusUndoNothingToUndo extends CalendarFocusUndoResult {
  const CalendarFocusUndoNothingToUndo();
}

/// [undoLast] was re-entered while a previous undo was still running.
final class CalendarFocusUndoBusy extends CalendarFocusUndoResult {
  const CalendarFocusUndoBusy();
}

/// [GoogleTasksRepository.calendarApi] was null (signed out or not connected).
final class CalendarFocusUndoNoCalendarApi extends CalendarFocusUndoResult {
  const CalendarFocusUndoNoCalendarApi();
}

/// Delete failed; the event id was pushed back onto the stack for retry.
final class CalendarFocusUndoFailure extends CalendarFocusUndoResult {
  const CalendarFocusUndoFailure(this.error);
  final Object error;
}

/// Owns undo state for the last [TwoLevelUndoStack.maxDepth] focus blocks
/// inserted on the primary Google Calendar.
///
/// **OOP role:** Encapsulates [TwoLevelUndoStack], concurrency guard, and
/// repository calls so [AdhdDashboard] only wires UI and navigation.
class CalendarFocusUndoController {
  CalendarFocusUndoController({CalendarFocusUndoOnChanged? onChanged})
      : _onChanged = onChanged;

  final TwoLevelUndoStack<String> _eventIds = TwoLevelUndoStack<String>();
  final CalendarFocusUndoOnChanged? _onChanged;

  bool _undoInProgress = false;

  /// True if at least one created event id is waiting to be deleted.
  bool get hasUndoableEvents => _eventIds.canUndo;

  /// How many deletions can still be performed (0…[TwoLevelUndoStack.maxDepth]).
  int get undoDepth => _eventIds.depth;

  /// True while [undoLast] is awaiting the network.
  bool get isUndoInProgress => _undoInProgress;

  void _notify() => _onChanged?.call();

  /// Records [event.id] after [GoogleTasksRepository.insertBudgetBlockOnPrimary].
  /// No-op if [event] or its id is null/empty.
  void registerCreatedEvent(cal_api.Event? event) {
    final String? id = event?.id?.trim();
    if (id == null || id.isEmpty) {
      return;
    }
    _eventIds.push(id);
    _notify();
  }

  /// Clears undo history (e.g. on sign-out). Does not delete calendar events.
  void clear() {
    _eventIds.clear();
    _notify();
  }

  /// Pops the newest id, deletes that event on the primary calendar, then
  /// runs [reloadCalendarEvents]. On failure, restores the id to the stack.
  Future<CalendarFocusUndoResult> undoLast({
    required GoogleTasksRepository repository,
    required Future<void> Function() reloadCalendarEvents,
  }) async {
    if (repository.calendarApi == null) {
      return const CalendarFocusUndoNoCalendarApi();
    }
    if (_undoInProgress) {
      return const CalendarFocusUndoBusy();
    }
    final String? eventId = _eventIds.pop();
    if (eventId == null) {
      return const CalendarFocusUndoNothingToUndo();
    }
    _notify();

    _undoInProgress = true;
    _notify();
    try {
      await repository.deletePrimaryCalendarEvent(eventId);
      await reloadCalendarEvents();
      return const CalendarFocusUndoSuccess();
    } catch (e) {
      _eventIds.push(eventId);
      _notify();
      return CalendarFocusUndoFailure(e);
    } finally {
      _undoInProgress = false;
      _notify();
    }
  }
}
