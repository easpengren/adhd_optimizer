/// Bounded LIFO undo buffer for "last N operations" patterns.
///
/// ## AI / maintainer contract
/// - **Semantics:** [push] adds to the **newest** end; [pop] removes **newest**
///   first (standard undo order). When length exceeds [maxDepth], the **oldest**
///   entry is dropped — not a full history, only the last [maxDepth] tokens.
/// - **Typical [T]:** opaque ids (`String` event ids), snapshot handles, or
///   command objects. Callers own persistence / side effects.
/// - **Not thread-safe:** use from a single isolate (Flutter UI isolate is fine).
/// - **See also:** [CalendarFocusUndoController] for Google Calendar focus blocks.
library;

/// Fixed-depth stack: keeps at most [maxDepth] values, dropping the oldest
/// when overflowing.
///
/// Used when only the last few reversible operations should remain undoable
/// (e.g. last two calendar blocks created by this app).
class TwoLevelUndoStack<T> {
  TwoLevelUndoStack({this.maxDepth = 2});

  /// Maximum entries retained; defaults to **2** ("two-level undo").
  final int maxDepth;

  final List<T> _newestLast = <T>[];

  /// Whether [pop] would return a value.
  bool get canUndo => _newestLast.isNotEmpty;

  /// Number of values currently stored (0…[maxDepth]).
  int get depth => _newestLast.length;

  /// Adds [value] as the newest entry; evicts the oldest if over [maxDepth].
  void push(T value) {
    _newestLast.add(value);
    while (_newestLast.length > maxDepth) {
      _newestLast.removeAt(0);
    }
  }

  /// Removes and returns the **newest** value, or `null` if empty.
  T? pop() {
    if (_newestLast.isEmpty) {
      return null;
    }
    return _newestLast.removeLast();
  }

  /// Removes all entries (e.g. session end / sign-out).
  void clear() => _newestLast.clear();
}
