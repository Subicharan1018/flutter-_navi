import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How many checks per service the latency scope keeps.
const int kLatencySamples = 24;

/// Every status check's reply time, per service, for this run of the app only
/// (nothing is saved): the latency oscilloscope's data. Oldest first; `null` is
/// a check that got no reply. Nothing polls: a sample is only added when the
/// status page checks a service (on opening, refresh or retry).
class LatencyHistory extends Notifier<Map<String, List<int?>>> {
  @override
  Map<String, List<int?>> build() => const {};

  /// Adds one check of [id]: its reply time, or `null` when it got none. A
  /// failure before any reply is not kept, so a service that has never
  /// answered draws no line made only of gaps.
  void record(String id, Duration? latency) {
    final old = state[id] ?? const <int?>[];
    if (latency == null && old.isEmpty) return;
    final next = [...old, latency?.inMilliseconds];
    state = {...state, id: next.length > kLatencySamples ? next.sublist(next.length - kLatencySamples) : next};
  }
}

final latencyHistoryProvider = NotifierProvider<LatencyHistory, Map<String, List<int?>>>(LatencyHistory.new);
