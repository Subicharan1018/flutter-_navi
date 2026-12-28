import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/motion.dart';
import '../../../core/theme.dart';
import '../../../models/song.dart';
import '../../../providers/player_provider.dart';
import '../../../providers/settings_provider.dart';
import '../../../widgets/art/navi_icons.dart';
import '../../../widgets/desktop_dialogs.dart';
import '../../../widgets/ui/action_sheet.dart' show showToast;
import '../../../widgets/ui/controls.dart';
import '../../../widgets/ui/media.dart';
import '../../../widgets/ui/states.dart';
import '../data/fetch_models.dart';
import '../data/online_fetch_api.dart';
import '../logic/online_fetch_providers.dart';
import 'fetch_activity.dart';
import '../../../utils/platform_utils.dart';
import '../../../widgets/shell/nav_stack.dart';
import 'fetch_queue_sheet.dart';
import 'online_search_page.dart';
import 'send_playlist_sheet.dart';
import 'widgets/fetch_candidate_row.dart';
import 'widgets/fetch_results_table.dart';
import 'widgets/fetch_type_tabs.dart';
import 'widgets/owned_hint_row.dart';

/// "Search online": find songs, albums, artists or playlists that aren't in
/// the library, confirm it's the right one, and add it (lossless only).
/// Songs already owned are never fetched — the server says so and offers
/// them instead. Several songs can be picked and downloaded together;
/// downloads carry on (and are followed app-wide) after the sheet closes.
Future<void> showOnlineSearch(BuildContext context, String query) async {
  // Windows: a page in the window with a results table, not a phone sheet.
  if (PlatformUtils.isDesktop) {
    navigateInApp(context, OnlineSearchPage(query: query), title: 'Search online');
    return;
  }
  return showPlatformSheet<void>(
    context: context,
    maxHeight: 720,
    builder: (_) => OnlineSearchSheet(query: query),
  );
}

/// Plays a library song found from an online result: a phone's sheet closes, a
/// Windows page stays. Says so when it can't.
Future<void> playOwnedResult(BuildContext context, WidgetRef ref, Future<Song> Function() load) async {
  try {
    final song = await load();
    if (!context.mounted) return;
    final player = ref.read(playerProvider.notifier);
    if (!PlatformUtils.isDesktop) Navigator.of(context).pop();
    await player.setQueue([song], 0, playlistName: 'Search');
  } on Exception catch (e) {
    if (context.mounted) {
      showToast(context, e is OnlineFetchException ? e.message : 'Couldn’t start playback. Try again.');
    }
  }
}

/// The library song an "In your library" result stands for. The exact title +
/// artist is owned; find it through the library search. Navidrome's search
/// matches any word ("naan naan" also finds "Naan Nee"), so only a song with
/// this very title may play.
Future<Song> ownedSongOf(WidgetRef ref, FetchCandidate c) async {
  final songs = (await ref.read(subsonicServiceProvider).search(c.title)).songs;
  final sameTitle = songs.where((s) => s.title.trim().toLowerCase() == c.title.trim().toLowerCase());
  final match = sameTitle.where((s) => s.artist == c.artist).firstOrNull ?? sameTitle.firstOrNull;
  if (match == null) throw const OnlineFetchException('Couldn’t find it in your library.');
  return match;
}

class OnlineSearchSheet extends ConsumerStatefulWidget {
  final String query;
  const OnlineSearchSheet({super.key, required this.query});

  @override
  ConsumerState<OnlineSearchSheet> createState() => _OnlineSearchSheetState();
}

class _OnlineSearchSheetState extends ConsumerState<OnlineSearchSheet> {
  late final _field = TextEditingController(text: widget.query);
  FetchSearchType _type = FetchSearchType.song;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _search(widget.query));
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _search(String query) {
    final q = query.trim();
    if (q.length < 2) return;
    _field.text = q;
    if (looksLikeLink(q)) {
      unawaited(showSendPlaylist(context, link: q)); // a pasted link is not a song's name
      return;
    }
    unawaited(ref.read(onlineSearchProvider.notifier).start(q, type: _type));
  }

  void _searchAnyway(String query) {
    final q = query.trim();
    if (q.length < 2) return;
    unawaited(ref.read(onlineSearchProvider.notifier).start(q, type: _type, force: true));
  }

  /// Every switch is a fresh search for that kind (old results are dropped).
  void _setType(FetchSearchType type) {
    setState(() => _type = type);
    _search(_field.text);
  }

  Future<void> _play(Future<Song> Function() load) => playOwnedResult(context, ref, load);

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final s = ref.watch(onlineSearchProvider);
    final inArtist = s.artist != null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.gutter, Space.sm, Space.sm, Space.xs),
          child: Row(
            children: [
              Expanded(child: Text('Search online', style: t.title3)),
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(44, 44),
                onPressed: () => showFetchQueue(context),
                child: NaviIcon(NaviGlyph.queue, size: 20, color: t.accent, semanticLabel: 'Download queue'),
              ),
              // The other way in: a playlist or video link the user already has.
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                minimumSize: const Size(44, 44),
                onPressed: () => showSendPlaylist(context),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    NaviIcon(NaviGlyph.link, size: 16, color: t.accent),
                    const SizedBox(width: Space.xs),
                    Text('Send a Link', style: t.subheadline.copyWith(color: t.accent)),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.gutter, Space.xs, Space.gutter, 0),
          child: Text('Finds music that isn’t in your library and adds it in lossless quality.', style: t.footnote),
        ),
        if (!inArtist) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.gutter, Space.md, Space.gutter, Space.sm),
            child: NaviSearchField(
              controller: _field,
              placeholder: _type.placeholder,
              onSubmitted: _search,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.gutter, 0, Space.gutter, Space.xs),
            child: FetchTypeTabs(value: _type, onChanged: _setType),
          ),
        ] else
          OnlineArtistHeader(state: s),
        const ActiveFetchDownloads(),
        OnlineSearchBody(state: s, onSearch: _search, onPlay: _play, onSearchAnyway: _searchAnyway, onType: _setType),
        const SizedBox(height: Space.lg),
      ],
    );
  }
}

/// "‹ Artists" back to the artist results, the artist's name, and a button
/// for all of their top songs at once.
class OnlineArtistHeader extends ConsumerWidget {
  final OnlineSearchState state;
  const OnlineArtistHeader({super.key, required this.state});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final artist = state.artist!;
    final batch = ref.watch(fetchJobsProvider.select((d) => d.batchFor(artist.id)));
    final songs = state.search?.candidates ?? const <FetchCandidate>[];
    final busy = batch != null && batch.status != FetchBatchStatus.failed;
    final desk = PlatformUtils.isDesktop;
    return Padding(
      padding: desk ? const EdgeInsets.only(bottom: Space.sm) : const EdgeInsets.fromLTRB(Space.sm, Space.sm, Space.gutter, Space.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: Space.xs),
              minimumSize: const Size(44, 44),
              onPressed: () => ref.read(onlineSearchProvider.notifier).back(),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  NaviIcon(NaviGlyph.chevronLeft, size: 20, color: t.accent),
                  const SizedBox(width: 2),
                  Text(artist.type.title, style: t.body.copyWith(color: t.accent)),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: Space.sm),
            child: Text(artist.title, style: t.title2, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          if (songs.isNotEmpty) ...[
            const SizedBox(height: Space.md),
            Padding(
              padding: const EdgeInsets.only(left: Space.sm),
              child: _left(
                desk,
                TintedButton(
                  glyph: busy ? null : NaviGlyph.download,
                  label: busy ? fetchBatchStatus(batch) : 'Download All ${songs.length} Songs',
                  filled: !busy,
                  height: desk ? 36 : 44,
                  onTap: busy
                      ? null
                      : () async {
                          final ok = await confirmFetchDownload(
                            context,
                            title: artist.type == FetchSearchType.label
                                ? 'Download ${artist.title}?'
                                : 'Download ${artist.title}’s top songs?',
                            count: songs.length,
                          );
                          if (ok) ref.read(fetchJobsProvider.notifier).downloadAll([artist]);
                        },
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Windows: a button at its own width, at the left; a phone keeps it full width.
Widget _left(bool desk, Widget button) => desk ? Align(alignment: Alignment.centerLeft, child: button) : button;

/// "Download Maari 2? Adds 12 songs in lossless quality…" — asked before a
/// whole album, playlist, artist's top songs or a big selection starts, so
/// the count is clear (a playlist can be 200 songs).
Future<bool> confirmFetchDownload(BuildContext context, {required String title, required int count, String? note}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final t = ThemeTokens.of(ctx);
      return AlertDialog(
        title: Text(title, textAlign: TextAlign.center),
        content: Text(
          [
            if (count == 0)
              'Nothing new to download.'
            else
              'Adds up to ${count == 1 ? '1 song' : '$count songs'} in lossless quality, one after another. '
                  'Songs you already have are skipped.',
            ?note,
          ].join(' '),
          textAlign: TextAlign.center,
        ),
        actionsAlignment: MainAxisAlignment.spaceEvenly,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: t.body.copyWith(color: t.accent)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Download', style: t.headline.copyWith(color: t.accent)),
          ),
        ],
      );
    },
  );
  return ok == true;
}

class OnlineSearchBody extends ConsumerWidget {
  final OnlineSearchState state;
  final ValueChanged<String> onSearch;
  final Future<void> Function(Future<Song> Function() load) onPlay;

  /// Searches the bot although the library seems to have the song.
  final ValueChanged<String>? onSearchAnyway;

  /// Switches to another kind of result (the empty state's buttons).
  final ValueChanged<FetchSearchType>? onType;

  const OnlineSearchBody({
    super.key,
    required this.state,
    required this.onSearch,
    required this.onPlay,
    this.onSearchAnyway,
    this.onType,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = state;
    final search = s.search;
    final svc = ref.read(subsonicServiceProvider);

    if (s.error != null) {
      return MessageState.error(title: 'Search didn’t work', message: s.error!, onRetry: () => onSearch(s.query));
    }
    if (s.isLoading || search == null) {
      final what = switch (s.artist) {
        null when s.isLink => 'Searching online…',
        null => 'Searching ${s.type.title.toLowerCase()}…',
        final a when a.type == FetchSearchType.label => 'Getting ${a.title}’s tracks…',
        final a => 'Getting ${a.title}’s songs…',
      };
      // A slow bot or server is "still looking", in the server's words when it has them.
      final why = s.stillLooking;
      return LoadingState(label: why == null ? what : '$what\n$why');
    }
    // The server's owned_hint, above the results and never instead of them.
    Widget? hintRow() {
      final hint = search.ownedHint;
      if (hint == null || s.isLink || s.artist != null) return null;
      return OwnedHintRow(match: hint, onPlay: () => onPlay(() => svc.getSong(hint.songId)));
    }

    switch (search.status) {
      case FetchSearchStatus.superseded:
        // The same user started a newer search: not an error, nothing to show.
        return const SizedBox.shrink();
      case FetchSearchStatus.inLibrary when search.libraryMatches.isNotEmpty:
        // The query named both title and artist and the library has it. Offer
        // the song, but let the user go on to the bot.
        final m = search.libraryMatches.first;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OwnedHintRow(match: m, onPlay: () => onPlay(() => svc.getSong(m.songId))),
            if (onSearchAnyway != null)
              Padding(
                padding: EdgeInsets.fromLTRB(
                    PlatformUtils.isDesktop ? 0 : Space.gutter, Space.sm, PlatformUtils.isDesktop ? 0 : Space.gutter, 0),
                child: Align(
                  alignment: PlatformUtils.isDesktop ? Alignment.centerLeft : Alignment.center,
                  child: TintedButton(
                    glyph: NaviGlyph.globe,
                    label: 'Search online anyway',
                    filled: true,
                    height: PlatformUtils.isDesktop ? 36 : 44,
                    onTap: () => onSearchAnyway!(s.query),
                  ),
                ),
              ),
          ],
        );
      case FetchSearchStatus.failed:
        return MessageState.error(
          title: 'Search didn’t work',
          message: search.error ?? 'Try again in a moment.',
          onRetry: () => onSearch(s.query),
        );
      case FetchSearchStatus.noResults when search.candidates.isEmpty:
        final Widget empty = (s.type == FetchSearchType.song || s.isLink || s.artist != null)
            ? MessageState(
                icon: NaviGlyph.search,
                title: 'No match for “${search.query}”',
                message: 'Check the spelling, or add the film or artist name.',
              )
            : _NoTypeResults(state: s, onType: onType);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [?hintRow(), empty],
        );
      default:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [?hintRow(), _Results(state: s, onSearch: onSearch, onPlay: onPlay)],
        );
    }
  }
}

/// "No albums found for ‘x’" with a button for each of the other kinds, so an
/// empty tab reads as "searched, nothing there" and the next step is one tap.
class _NoTypeResults extends StatelessWidget {
  final OnlineSearchState state;
  final ValueChanged<FetchSearchType>? onType;
  const _NoTypeResults({required this.state, required this.onType});

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final kind = state.type.title.toLowerCase();
    final query = state.search?.query ?? state.query;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.gutter, vertical: Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          NaviIcon(NaviGlyph.search, size: 32, color: t.textMuted),
          const SizedBox(height: Space.md),
          Text('No $kind found for ‘$query’', style: t.headline, textAlign: TextAlign.center),
          const SizedBox(height: Space.xs),
          Text('Try another kind of result.', style: t.footnote, textAlign: TextAlign.center),
          if (onType != null) ...[
            const SizedBox(height: Space.md),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                for (final other in FetchSearchType.values)
                  if (other != state.type)
                    TintedButton(label: other.title, height: 36, onTap: () => onType!(other)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Results extends ConsumerStatefulWidget {
  final OnlineSearchState state;
  final ValueChanged<String> onSearch;
  final Future<void> Function(Future<Song> Function() load) onPlay;

  const _Results({required this.state, required this.onSearch, required this.onPlay});

  @override
  ConsumerState<_Results> createState() => _ResultsState();
}

class _ResultsState extends ConsumerState<_Results> {
  /// Non-null while picking several songs.
  Set<int>? _picked;

  @override
  void didUpdateWidget(_Results old) {
    super.didUpdateWidget(old);
    // A new search (or the artist view) starts out of select mode.
    if (old.state.search?.id != widget.state.search?.id) _picked = null;
  }

  FetchSearch get _search => widget.state.search!;

  void _toggle(FetchCandidate c) {
    HapticFeedback.selectionClick();
    setState(() => _picked!.contains(c.id) ? _picked!.remove(c.id) : _picked!.add(c.id));
  }

  Future<void> _downloadPicked() async {
    final picks = [for (final c in _search.candidates) if (_picked!.contains(c.id)) c];
    if (picks.length >= _confirmFrom &&
        !await confirmFetchDownload(context, title: 'Download ${picks.length} songs?', count: picks.length)) {
      return;
    }
    ref.read(fetchJobsProvider.notifier).downloadAll(picks);
    if (mounted) setState(() => _picked = null);
  }

  /// Picking this many songs at once asks first.
  static const _confirmFrom = 10;

  Future<void> _downloadCollection(FetchCandidate c) async {
    final n = c.trackCount;
    if (n != null && n > 1) {
      final playlist = c.type == FetchSearchType.playlist;
      final ok = await confirmFetchDownload(
        context,
        title: 'Download ${c.title}?',
        count: n,
        note: playlist ? 'It becomes a playlist in your library.' : null,
      );
      if (!ok) return;
    }
    await ref.read(fetchJobsProvider.notifier).downloadAll([c]);
  }

  /// What a click (or Enter) on a result does.
  void _primary(FetchCandidate c) {
    if (_picked != null) {
      _toggle(c);
    } else if (c.isSong) {
      HapticFeedback.lightImpact(); // the row's spinner is easy to miss with a thumb over it
      ref.read(fetchJobsProvider.notifier).download(c.id, coverUrl: c.coverUrl);
    } else if (c.type.opensSongs) {
      ref.read(onlineSearchProvider.notifier).openCollection(c);
    } else {
      _downloadCollection(c);
    }
  }

  Future<void> _playOwned(FetchCandidate c) => widget.onPlay(() => ownedSongOf(ref, c));

  Widget _pair(bool desk, Widget button) => desk ? button : Expanded(child: button);

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final s = widget.state;
    final search = _search;
    final weak = search.status == FetchSearchStatus.noResults;
    final songs = s.listsSongs;
    final picked = _picked;
    // Songs that can still be picked: not owned, not already on their way.
    final downloads = ref.watch(fetchJobsProvider);
    final pickable = [
      for (final c in search.candidates)
        if (c.isSong && !c.inLibrary && !c.blocked && !c.unreadable && (downloads.jobFor(c.id)?.phase ?? FetchJobPhase.failed) == FetchJobPhase.failed) c.id,
    ];
    // The bot refused some of these (blocked by the author): no Retry on them, but the
    // user may search again by hand (the song might be offered in another form).
    final anyBlocked = search.candidates.any((c) => c.isSong && !c.inLibrary && (c.blocked || downloads.jobFor(c.id)?.phase == FetchJobPhase.blocked));
    final dym = search.didYouMean;
    final featuredFirst =
        s.type == FetchSearchType.song && s.artist == null && !weak && search.candidates.length > 1 && search.candidates.first.isSong;
    final heading = switch (s.type) {
      _ when s.artist?.type == FetchSearchType.label => 'Tracks',
      _ when s.artist != null => 'Top songs',
      _ when weak => 'No close match — nearest results',
      FetchSearchType.song => 'Is this the song?',
      FetchSearchType.label => 'Labels',
      FetchSearchType.album => 'Albums',
      FetchSearchType.artist => 'Artists',
      FetchSearchType.playlist => 'Playlists',
    };

    // Windows: the page already has its margins; and the results are a table.
    final desk = PlatformUtils.isDesktop;
    final g = desk ? 0.0 : Space.gutter;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (dym != null && dym.toLowerCase() != search.query.toLowerCase())
          Padding(
            padding: EdgeInsets.fromLTRB(g, 0, g, Space.sm),
            child: Semantics(
              button: true,
              label: 'Did you mean $dym? Search for it',
              excludeSemantics: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => widget.onSearch(dym),
                child: Text.rich(
                  TextSpan(style: t.subheadline, children: [
                    const TextSpan(text: 'Did you mean '),
                    TextSpan(text: dym, style: t.subheadline.copyWith(color: t.accent, fontWeight: FontWeight.w600)),
                    const TextSpan(text: '?'),
                  ]),
                ),
              ),
            ),
          ),
        if (anyBlocked)
          Padding(
            padding: EdgeInsets.fromLTRB(g, 0, g, Space.sm),
            child: Row(
              children: [
                Expanded(child: Text(kBlockedByAuthor, style: t.footnote)),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                  minimumSize: const Size(44, 44),
                  onPressed: () => widget.onSearch(search.query),
                  child: Text('Search again', style: t.subheadline.copyWith(color: t.accent)),
                ),
              ],
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(g, Space.sm, desk ? 0 : Space.sm, Space.xs),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    picked == null ? heading : (picked.isEmpty ? 'Select songs' : '${picked.length} selected'),
                    style: t.headline,
                  ),
                ),
              ),
              if (search.aiPending && picked == null) ...[
                const CupertinoActivityIndicator(radius: 7),
                const SizedBox(width: Space.xs),
                Text('Checking', style: t.footnote),
              ],
              if (songs && pickable.length > 1 && desk)
                TintedButton(
                  label: picked == null ? 'Select songs' : 'Cancel',
                  height: 36,
                  onTap: () => setState(() => _picked = picked == null ? <int>{} : null),
                )
              else if (songs && pickable.length > 1)
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                  minimumSize: const Size(44, 44),
                  onPressed: () => setState(() => _picked = picked == null ? <int>{} : null),
                  child: Text(picked == null ? 'Select' : 'Cancel', style: t.body.copyWith(color: t.accent)),
                ),
            ],
          ),
        ),
        if (picked != null)
          Padding(
            padding: EdgeInsets.fromLTRB(g, Space.xs, g, Space.sm),
            child: Row(
              mainAxisAlignment: desk ? MainAxisAlignment.start : MainAxisAlignment.center,
              children: [
                // Windows: inline buttons at their own width; a phone fills the row.
                _pair(
                  desk,
                  TintedButton(
                    label: picked.length == pickable.length ? 'Select None' : 'Select All',
                    height: desk ? 36 : 44,
                    onTap: () => setState(() => _picked = picked.length == pickable.length ? <int>{} : {...pickable}),
                  ),
                ),
                const SizedBox(width: Space.md),
                _pair(
                  desk,
                  TintedButton(
                    glyph: NaviGlyph.download,
                    label: picked.isEmpty ? 'Download' : 'Download ${picked.length == 1 ? '1 Song' : '${picked.length} Songs'}',
                    filled: true,
                    height: desk ? 36 : 44,
                    onTap: picked.isEmpty ? null : _downloadPicked,
                  ),
                ),
              ],
            ),
          ),
        // Above the results, not under them: a finished download's Play and
        // Add to Playlist must be in view without scrolling past every row.
        FetchDoneActions(listed: [for (final c in search.candidates) c.id]),
        if (desk)
          FetchResultsTable(
            candidates: search.candidates,
            picked: picked,
            onPrimary: _primary,
            onPlayOwned: _playOwned,
          )
        else
        for (final (i, c) in search.candidates.indexed)
          // Rows settle in one behind the other the first time a search shows.
          Entrance(
            group: 'online-fetch-${search.id}',
            index: i,
            rise: 10,
            child: FetchCandidateRow(
              candidate: c,
              // The best match leads, larger; it needs a real choice to lead.
              featured: i == 0 && featuredFirst && picked == null,
              showSeparator: i < search.candidates.length - 1,
              selected: picked == null || !c.isSong ? null : picked.contains(c.id),
              onDownload: () => _primary(c),
              onPlayOwned: () => _playOwned(c),
            ),
          ),
      ],
    );
  }
}

/// Once a picked song or album from these results is in the library: play it
/// now or file it away. (The app-wide pop-up sits behind this sheet.)
class FetchDoneActions extends ConsumerStatefulWidget {
  final List<int> listed;
  const FetchDoneActions({super.key, required this.listed});

  @override
  ConsumerState<FetchDoneActions> createState() => _FetchDoneActionsState();
}

class _FetchDoneActionsState extends ConsumerState<FetchDoneActions> with FetchSongActions {
  @override
  Widget build(BuildContext context) {
    final ids = ref.watch(fetchJobsProvider.select((d) {
      // The newest finished download among the listed results.
      for (final b in d.batches.values.toList().reversed) {
        if (b.status == FetchBatchStatus.done && b.songIds.isNotEmpty && b.candidateIds.any(widget.listed.contains)) {
          return (b.songIds, b.title);
        }
      }
      final job = d.jobs.values
          .where((j) =>
              widget.listed.contains(j.candidateId) &&
              j.songId != null &&
              (j.phase == FetchJobPhase.ready || j.phase == FetchJobPhase.duplicate))
          .lastOrNull;
      return job == null ? null : ([job.songId!], null);
    }));
    if (ids == null) return const SizedBox.shrink();
    final (songIds, name) = ids;
    // Windows: inline buttons at their own width, and Play leaves the page where it is.
    final desk = PlatformUtils.isDesktop;
    final g = desk ? 0.0 : Space.gutter;
    Widget fit(Widget b) => desk ? b : Expanded(child: b);
    return Padding(
      padding: EdgeInsets.fromLTRB(g, Space.xs, g, Space.md),
      child: Row(
        children: [
          fit(TintedButton(
            glyph: NaviGlyph.play,
            label: 'Play',
            filled: true,
            height: desk ? 36 : 44,
            onTap: () async {
              await playSongs(songIds, name: name);
              if (!desk && context.mounted) Navigator.of(context).pop();
            },
          )),
          const SizedBox(width: Space.md),
          fit(TintedButton(
            glyph: NaviGlyph.addToPlaylist,
            label: 'Add to Playlist',
            height: desk ? 36 : 44,
            onTap: () => addSongsToPlaylist(songIds),
          )),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Active-download banner — survives sheet close/reopen
// ─────────────────────────────────────────────────────────────────────────────

/// Downloads started earlier (this sheet or a previous one) that aren't among
/// the results on screen, so closing and reopening the sheet never hides one.
/// A download whose result is listed below shows its progress there instead.
class ActiveFetchDownloads extends ConsumerWidget {
  const ActiveFetchDownloads({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final listed = ref.watch(onlineSearchProvider.select(
        (s) => {for (final c in s.search?.candidates ?? const <FetchCandidate>[]) c.id, ?s.artist?.id}));
    final d = ref.watch(fetchJobsProvider);
    // Failed single songs are retried from their result row; keep them out.
    final shown = FetchDownloads(
      jobs: {
        for (final e in d.jobs.entries)
          if (e.value.phase != FetchJobPhase.failed && e.value.phase != FetchJobPhase.rejected) e.key: e.value,
      },
      batches: d.batches,
    );
    final list = FetchDownloadsList(downloads: shown, hideCandidates: listed);
    final anything = shown.jobs.keys.any((id) => !listed.contains(id)) ||
        shown.batches.values.any((b) => !b.candidateIds.every(listed.contains));
    if (!anything) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        list,
        Container(height: 0.5, color: t.outline, margin: const EdgeInsets.only(bottom: Space.sm)),
      ],
    );
  }
}
