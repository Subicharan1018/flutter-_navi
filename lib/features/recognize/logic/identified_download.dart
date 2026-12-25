import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../online_fetch/data/fetch_models.dart';
import '../../online_fetch/logic/online_fetch_providers.dart';
import '../data/recognize_models.dart';

String _key(String? text) =>
    (text ?? '').trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Don't guess between versions, even if only one is downloadable. Keep
/// language, mix and other qualifiers in the title when comparing it.
FetchCandidate? exactRecording(RecognizeResult result, FetchSearch search) {
  if (!result.canAutoDownload ||
      search.status != FetchSearchStatus.done ||
      !search.isSettled ||
      search.error != null ||
      search.ownedHint != null ||
      search.libraryMatches.isNotEmpty) {
    return null;
  }

  final matches = search.candidates.where(
    (c) =>
        c.isSong &&
        _key(c.title) == _key(result.title) &&
        _key(c.artist) == _key(result.artist),
  );
  final candidate = matches.singleOrNull;
  if (candidate == null ||
      candidate.id <= 0 ||
      candidate.kind != FetchKind.original ||
      !candidate.missingFromLibrary ||
      candidate.blocked ||
      candidate.unreadable ||
      candidate.wrongSong) {
    return null;
  }

  final isrc = _key(result.isrc);
  if (isrc.isNotEmpty && _key(candidate.isrc).isNotEmpty) {
    return isrc == _key(candidate.isrc) ? candidate : null;
  }
  if (_key(result.album).isNotEmpty &&
      _key(result.album) != _key(candidate.album)) {
    return null;
  }
  return candidate;
}

// A separate search per recognition keeps the listener's own Search online
// results intact. Closing Identify stops this lookup, not an accepted job.
final _search = NotifierProvider.autoDispose
    .family<OnlineSearchController, OnlineSearchState, RecognizeResult>(
      (_) => OnlineSearchController(retrySuperseded: false),
    );

/// Returns the job's candidate ID, or null to leave the choice to the listener.
final identifiedDownloadProvider = FutureProvider.autoDispose
    .family<int?, RecognizeResult>((ref, result) async {
      if (!result.canAutoDownload) return null;
      final enabled = await ref.watch(onlineFetchEnabledProvider.future);
      if (!enabled || !ref.mounted) return null;

      final search = _search(result);
      final controller = ref.watch(search.notifier);
      await controller.start(result.searchText);
      if (!ref.mounted ||
          ref.read(onlineFetchEnabledProvider).asData?.value != true) {
        return null;
      }
      final response = ref.read(search).search;
      if (response == null) return null;
      final pick = exactRecording(result, response);
      if (pick == null) return null;
      final jobs = ref.read(fetchJobsProvider);
      // Re-identifying a song can return a new candidate ID for the same track.
      for (final job in [
        ...jobs.jobs.values,
        for (final batch in jobs.batches.values) ...batch.items,
      ]) {
        if (_key(job.title) == _key(pick.title) &&
            _key(job.artist) == _key(pick.artist)) {
          return job.candidateId;
        }
      }
      if (jobs.jobFor(pick.id) == null) {
        unawaited(
          ref
              .read(fetchJobsProvider.notifier)
              .download(
                pick.id,
                coverUrl: pick.coverUrl,
                title: pick.title,
                artist: pick.artist,
              ),
        );
      }
      return pick.id;
    }, retry: (_, _) => null);
