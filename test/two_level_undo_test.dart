import 'package:adhd_optimizer/adhd/two_level_undo.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('push keeps at most two entries, drops oldest', () {
    final TwoLevelUndoStack<String> s = TwoLevelUndoStack<String>();
    expect(s.canUndo, false);
    expect(s.depth, 0);

    s.push('a');
    expect(s.depth, 1);
    s.push('b');
    expect(s.depth, 2);
    s.push('c');
    expect(s.depth, 2);
    expect(s.pop(), 'c');
    expect(s.pop(), 'b');
    expect(s.pop(), null);
  });

  test('pop removes newest first', () {
    final TwoLevelUndoStack<int> s = TwoLevelUndoStack<int>();
    s.push(1);
    s.push(2);
    expect(s.pop(), 2);
    expect(s.pop(), 1);
  });

  test('clear empties stack', () {
    final TwoLevelUndoStack<String> s = TwoLevelUndoStack<String>();
    s.push('x');
    s.clear();
    expect(s.canUndo, false);
    expect(s.pop(), null);
  });
}
