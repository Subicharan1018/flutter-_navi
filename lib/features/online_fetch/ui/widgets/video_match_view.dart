import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme.dart';
import '../../../../providers/settings_provider.dart';
import '../../../../utils/platform_utils.dart';
import '../../../../widgets/art/navi_icons.dart';
import '../../../../widgets/ui/states.dart';
import '../../data/fetch_models.dart';
import '../../logic/online_fetch_providers.dart';
import '../online_search_sheet.dart' show FetchDoneActions, ownedSongOf, playOwnedResult;
import 'fetch_candidate_row.dart';
import 'owned_hint_row.dart';

/// What the server found for one YouTube video: the video's own title, then the
/// recordings that match its name and length. Nothing downloads until the user
/// taps Get, so a wrong match is seen before it is fetched.
class VideoMatchView extends ConsumerWidget {
  final FetchSearch search;
  const VideoMatchView({super.key, required this.search});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final title = search.title ?? '';
    final owned = search.status == FetchSearchStatus.inLibrary ? search.libraryMatches.firstOrNull : null;
    if (owned == null && (search.candidates.isEmpty || search.status != FetchSearchStatus.done)) {
      return MessageState(
        icon: NaviGlyph.search,
        title: 'No match for this video',
        message: '${title.isEmpty ? '' : '“$title” '}isn’t available in lossless quality under that name and length. '
                'Nothing was downloaded. You can still search for the song by its name.'
            .trimLeft(),
      );
    }
    // Shared with the Windows page, which brings its own margins; this sheet has none.
    Widget inset(Widget child) =>
        PlatformUtils.isDesktop ? Padding(padding: const EdgeInsets.symmetric(horizontal: Space.gutter), child: child) : child;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.gutter, Space.sm, Space.gutter, Space.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('From the video', style: t.footnote),
              const SizedBox(height: 2),
              Text(title, style: t.subheadline.copyWith(color: t.textPrimary), maxLines: 3, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
        if (owned != null)
          inset(OwnedHintRow(
            match: owned,
            onPlay: () => playOwnedResult(context, ref, () => ref.read(subsonicServiceProvider).getSong(owned.songId)),
          ))
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.gutter, Space.xs, Space.gutter, Space.xs),
            child: Semantics(header: true, child: Text('Is this the song?', style: t.headline)),
          ),
          inset(FetchDoneActions(listed: [for (final c in search.candidates) c.id])),
          for (final (i, c) in search.candidates.indexed)
            FetchCandidateRow(
              candidate: c,
              forVideo: true,
              featured: i == 0,
              showSeparator: i < search.candidates.length - 1,
              onDownload: () {
                HapticFeedback.lightImpact();
                ref.read(fetchJobsProvider.notifier).download(c.id, coverUrl: c.coverUrl, title: c.title, artist: c.artist);
              },
              onPlayOwned: () => playOwnedResult(context, ref, () => ownedSongOf(ref, c)),
            ),
        ],
      ],
    );
  }
}
