/// The sidebar's commands: what a D-Bus call asks, and which live queue
/// position it means.
library;

import 'package:dbus/dbus.dart';

enum QueueOp { goTo, remove, move }

class QueueCommand {
  final QueueOp op;
  final int index;

  /// Only for [QueueOp.move].
  final int to;
  const QueueCommand(this.op, this.index, [this.to = 0]);

  @override
  bool operator ==(Object other) => other is QueueCommand && other.op == op && other.index == index && other.to == to;
  @override
  int get hashCode => Object.hash(op, index, to);
  @override
  String toString() => 'QueueCommand($op, $index, $to)';
}

/// Null for an unknown method or the wrong argument types.
QueueCommand? parseQueueCall(String method, List<DBusValue> args) {
  bool ints(int n) => args.length == n && args.every((a) => a is DBusInt32);
  int at(int i) => (args[i] as DBusInt32).value;
  return switch (method) {
    'GoToIndex' when ints(1) => QueueCommand(QueueOp.goTo, at(0)),
    'RemoveAt' when ints(1) => QueueCommand(QueueOp.remove, at(0)),
    'Move' when ints(2) => QueueCommand(QueueOp.move, at(0), at(1)),
    _ => null,
  };
}

/// Indices count into the `tracks` array of the last file written. This finds
/// that track in the live queue: at its own place if the queue has not changed,
/// else the nearest copy of the same song. Null when the index is out of range
/// or the song has left the queue.
int? liveIndexFor(int index, {required List<String> writtenIds, required int offset, required List<String> liveIds}) {
  if (index < 0 || index >= writtenIds.length) return null;
  final id = writtenIds[index];
  final expected = offset + index;
  if (expected < liveIds.length && liveIds[expected] == id) return expected;
  int? best;
  for (var i = 0; i < liveIds.length; i++) {
    if (liveIds[i] == id && (best == null || (i - expected).abs() < (best - expected).abs())) best = i;
  }
  return best;
}
