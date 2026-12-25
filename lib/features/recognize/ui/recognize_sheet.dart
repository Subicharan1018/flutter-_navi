import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/physical_instruments.dart';
import '../../../core/theme.dart';
import '../../../models/song.dart';
import '../../../providers/player_provider.dart';
import '../../../providers/settings_provider.dart';
import '../../../utils/platform_utils.dart';
import '../../../utils/queue_actions.dart';
import '../../../widgets/add_to_playlist_dialog.dart';
import '../../../widgets/art/navi_icons.dart';
import '../../../widgets/cover_art.dart';
import '../../../widgets/desktop_dialogs.dart';
import '../../../widgets/instruments/sound_trace.dart';
import '../../../widgets/ui/action_sheet.dart';
import '../../../widgets/ui/media.dart';
import '../../online_fetch/data/fetch_models.dart';
import '../../online_fetch/logic/online_fetch_providers.dart';
import '../../online_fetch/ui/online_search_sheet.dart';
import '../data/recognize_models.dart';
import '../logic/identified_download.dart';
import '../logic/recognize_controller.dart';

const _pad = EdgeInsets.symmetric(horizontal: Space.gutter);

/// Height of the listening state, shared by every state so the sheet keeps
/// its size as it moves between them (a result with actions may grow).
const double _stageHeight = 336;

/// "What's this song?": listens through the microphone for about eleven
/// seconds, asks the server, and offers what to do with the answer — play it
/// or queue it when it's in the library, fetch it when it isn't.
///
/// Actions run on [hostContext] (the screen that opened the sheet), because
/// the sheet itself is gone by the time they do.
Future<void> showRecognizeSheet(BuildContext hostContext) async {
  // The recorder writes a temp file; the browser build has none (yet).
  if (!PlatformUtils.supportsSongRecognition) {
    showToast(
      hostContext,
      'Song recognition is in the Android and Windows apps',
    );
    return;
  }
  await showPlatformSheet<void>(
    context: hostContext,
    maxHeight: 640,
    builder: (_) => RecognizeSheet(hostContext: hostContext),
  );
}

class RecognizeSheet extends ConsumerStatefulWidget {
  final BuildContext hostContext;
  const RecognizeSheet({super.key, required this.hostContext});

  @override
  ConsumerState<RecognizeSheet> createState() => _RecognizeSheetState();
}

class _RecognizeSheetState extends ConsumerState<RecognizeSheet> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(recognizeProvider.notifier).start();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(recognizeProvider);
    final ctl = ref.read(recognizeProvider.notifier);
    // A bottom sheet is as wide as its content, and the listening column is
    // only as wide as its longest line: claim the full width so every state
    // spans the sheet. States also share one minimum height, so listening,
    // identifying and the notices don't make the sheet jump.
    return SizedBox(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, Space.sm, 0, Space.xl),
        child: AnimatedSize(
          duration: Motion.fast,
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: _stageHeight),
            // A result reads from the top, like any list; the other states
            // sit in the middle of the shared height.
            child: Align(
              alignment: state.phase == RecognizePhase.found
                  ? Alignment.topCenter
                  : Alignment.center,
              child: switch (state.phase) {
                RecognizePhase.idle => const SizedBox.shrink(),
                // One widget for both, so the shape of what was heard carries over
                // from listening into identifying.
                RecognizePhase.listening ||
                RecognizePhase.identifying => _Capture(
                  identifying: state.phase == RecognizePhase.identifying,
                  levels: ctl.levels,
                  onCancel: () {
                    ctl.cancel();
                    Navigator.of(context).pop();
                  },
                ),
                RecognizePhase.needsPermission => _Notice(
                  title: 'Allow the microphone',
                  message:
                      'NaviVibe listens for about ten seconds to work out what’s playing. '
                      'The recording is sent to your own server and deleted straight after.',
                  actionLabel: 'Allow Microphone',
                  onAction: ctl.start,
                ),
                RecognizePhase.blocked => _Notice(
                  title: 'Microphone is off',
                  message:
                      'Turn on Microphone for NaviVibe in Settings to identify songs.',
                  actionLabel: 'Open Settings',
                  onAction: ctl.openSettings,
                ),
                RecognizePhase.notFound => _Notice(
                  title: 'Couldn’t identify that',
                  message:
                      'Move closer to the music, turn it up a little and try again. '
                      'Songs with a lot of talking or noise over them are hard to catch.',
                  actionLabel: 'Try Again',
                  onAction: ctl.start,
                ),
                RecognizePhase.failed => _Notice(
                  title: 'Couldn’t identify songs right now',
                  message: state.message ?? 'Try again in a moment.',
                  actionLabel: 'Try Again',
                  onAction: ctl.start,
                ),
                RecognizePhase.found => _Found(
                  result: state.result!,
                  hostContext: widget.hostContext,
                  onAgain: ctl.start,
                ),
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// The microphone is open, then the clip is being matched. The room's
/// loudness is written around the mic disc as it is recorded; one full turn
/// is the whole clip. While identifying, the closed shape stays and a slow
/// light reads it.
class _Capture extends StatefulWidget {
  final bool identifying;
  final Stream<double> Function() levels;
  final VoidCallback onCancel;
  const _Capture({
    required this.identifying,
    required this.levels,
    required this.onCancel,
  });

  @override
  State<_Capture> createState() => _CaptureState();
}

class _CaptureState extends State<_Capture>
    with SingleTickerProviderStateMixin {
  final SoundTraceRecording _recording = SoundTraceRecording();
  late final Stream<double> _levels = widget.levels();
  bool _quiet = false;

  // The low-memory ripple keeps its own small clock.
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    reduce || physicalInstruments ? _c.stop() : _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final identifying = widget.identifying;
    final Widget instrument;
    if (physicalInstruments) {
      instrument = SoundTrace(
        recording: _recording,
        levels: _levels,
        listenFor: RecognizeController.listenFor,
        identifying: identifying,
        size: 184,
        center: _micDisc(t),
        onQuietChanged: (q) {
          if (mounted) setState(() => _quiet = q);
        },
      );
    } else if (identifying) {
      instrument = SizedBox.square(
        dimension: 168,
        child: Center(
          child: SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: t.textSecondary,
            ),
          ),
        ),
      );
    } else {
      instrument = SizedBox(
        width: 168,
        height: 168,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => CustomPaint(
            painter: _RipplePainter(_c.value, t.textPrimary),
            child: Center(child: _micDisc(t)),
          ),
        ),
      );
    }
    final hint = _quiet && !identifying
        ? 'Can’t hear much. Move closer.'
        : 'Hold your phone near the music';
    return Padding(
      padding: _pad,
      child: Semantics(
        liveRegion: true,
        label: identifying ? 'Identifying' : 'Listening',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: Space.md),
            instrument,
            const SizedBox(height: Space.lg),
            Text(identifying ? 'Identifying…' : 'Listening…', style: t.title3),
            const SizedBox(height: Space.xs),
            // Kept in place while identifying so the sheet doesn't jump.
            Visibility(
              visible: !identifying,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: AnimatedSwitcher(
                duration: Motion.fast,
                child: Text(
                  hint,
                  key: ValueKey(hint),
                  style: t.subheadline,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            const SizedBox(height: Space.lg),
            Visibility(
              visible: !identifying,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: TintedButton(label: 'Cancel', onTap: widget.onCancel),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _micDisc(AppThemeTokens t) => Container(
  width: 84,
  height: 84,
  decoration: BoxDecoration(shape: BoxShape.circle, color: t.accent),
  child: Center(
    child: NaviIcon(NaviGlyph.mic, size: 38, color: t.onAccent, filled: true),
  ),
);

class _RipplePainter extends CustomPainter {
  final double t;
  final Color color;
  const _RipplePainter(this.t, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    for (var i = 0; i < 3; i++) {
      final p = (t + i / 3) % 1.0;
      final radius = 42 + 42 * Curves.easeOut.transform(p);
      canvas.drawCircle(
        c,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = color.withValues(alpha: 0.35 * (1 - p)),
      );
    }
  }

  @override
  bool shouldRepaint(_RipplePainter old) => old.t != t || old.color != color;
}

class _Notice extends StatelessWidget {
  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  const _Notice({
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Padding(
      padding: _pad,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: Space.lg),
          NaviIcon(NaviGlyph.mic, size: 36, color: t.textMuted),
          const SizedBox(height: Space.md),
          Text(title, style: t.title3, textAlign: TextAlign.center),
          const SizedBox(height: Space.sm),
          Text(message, style: t.subheadline, textAlign: TextAlign.center),
          const SizedBox(height: Space.xl),
          TintedButton(label: actionLabel, filled: true, onTap: onAction),
        ],
      ),
    );
  }
}

/// The answer: what it is, and what to do about it.
class _Found extends ConsumerWidget {
  final RecognizeResult result;
  final BuildContext hostContext;
  final VoidCallback onAgain;

  const _Found({
    required this.result,
    required this.hostContext,
    required this.onAgain,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final hit = result.library.firstOrNull;
    final song = hit == null
        ? null
        : ref.watch(recognizedSongProvider(hit.songId));
    final svc = ref.read(subsonicServiceProvider);
    final coverUrl = song?.asData?.value.coverArt.isNotEmpty == true
        ? svc.getCoverArtUrl(song!.asData!.value.coverArt)
        : null;
    final subtitle = [
      result.artist,
      result.album,
    ].where((s) => s.isNotEmpty).join(' · ');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: _pad,
          child: Row(
            children: [
              if (hit != null) ...[
                CoverArt(url: coverUrl, size: 64, radius: Radii.cover),
                const SizedBox(width: Space.md),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Song identified', style: t.footnote),
                    const SizedBox(height: 2),
                    Text(
                      result.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: t.title3,
                    ),
                    if (subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.subheadline,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.lg),
        if (hit != null)
          _LibraryActions(song: song!, hostContext: hostContext)
        else
          _NotInLibrary(result: result, hostContext: hostContext),
        const SizedBox(height: Space.xs),
        Center(
          child: TextButton(
            onPressed: onAgain,
            child: Text(
              'Identify another',
              style: t.body.copyWith(color: t.accent),
            ),
          ),
        ),
      ],
    );
  }
}

class _LibraryActions extends ConsumerWidget {
  final AsyncValue<Song> song;
  final BuildContext hostContext;
  const _LibraryActions({required this.song, required this.hostContext});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final s = song.asData?.value;
    if (song.hasError) {
      return Text(
        'It’s in your library, but couldn’t be loaded. Try again.',
        style: t.subheadline,
      );
    }
    Widget glyph(NaviGlyph g) => NaviIcon(g, size: 21, color: t.textPrimary);
    return SheetGroup(
      children: [
        SheetAction(
          label: 'Play Now',
          trailing: glyph(NaviGlyph.play),
          onTap: s == null
              ? null
              : () => ref
                    .read(playerProvider.notifier)
                    .setQueue([s], 0, playlistName: 'Identified song'),
        ),
        SheetAction(
          label: 'Play Next',
          trailing: glyph(NaviGlyph.queue),
          onTap: s == null ? null : () => _queue(ref, s, next: true),
        ),
        SheetAction(
          label: 'Play Last',
          trailing: glyph(NaviGlyph.queue),
          onTap: s == null ? null : () => _queue(ref, s, next: false),
        ),
        SheetAction(
          label: 'Add to Playlist…',
          trailing: glyph(NaviGlyph.addToPlaylist),
          onTap: s == null
              ? null
              : () {
                  if (hostContext.mounted) showAddToPlaylist(hostContext, s);
                },
        ),
      ],
    );
  }

  void _queue(WidgetRef ref, Song s, {required bool next}) {
    if (hostContext.mounted) queueSongs(hostContext, ref, [s], next: next);
  }
}

class _NotInLibrary extends ConsumerWidget {
  final RecognizeResult result;
  final BuildContext hostContext;
  const _NotInLibrary({required this.result, required this.hostContext});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final online = ref.watch(onlineFetchEnabledProvider).asData?.value ?? false;
    final lookup = online && result.canAutoDownload
        ? ref.watch(identifiedDownloadProvider(result))
        : null;
    final id = lookup?.asData?.value;
    final job = id == null
        ? null
        : ref.watch(fetchJobsProvider.select((jobs) => jobs.jobFor(id)));
    if (job?.songId != null &&
        (job!.phase == FetchJobPhase.ready ||
            job.phase == FetchJobPhase.duplicate)) {
      return _LibraryActions(
        song: ref.watch(recognizedSongProvider(job.songId!)),
        hostContext: hostContext,
      );
    }
    final looking = lookup?.isLoading == true;
    final message = switch (job?.phase) {
      FetchJobPhase.preparing => 'Preparing download…',
      FetchJobPhase.downloading => 'Downloading your song…',
      FetchJobPhase.adding => 'Adding to your library…',
      FetchJobPhase.ready => 'Added to your library.',
      FetchJobPhase.duplicate => 'Already in your library.',
      FetchJobPhase.rejected => 'Lossless audio isn’t available.',
      FetchJobPhase.blocked => kBlockedByAuthor,
      FetchJobPhase.failed => job?.error ?? 'Download didn’t finish.',
      null when looking => 'Looking for this recording online…',
      null when lookup != null => 'Check the recording before downloading.',
      null when online => 'It isn’t in your library yet.',
      null => 'It isn’t in your library.',
    };
    return Padding(
      padding: _pad,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(message, style: t.body, textAlign: TextAlign.center),
          if (online &&
              !looking &&
              (job == null || job.phase == FetchJobPhase.failed)) ...[
            const SizedBox(height: Space.md),
            Center(
              child: TintedButton(
                label: lookup == null ? 'Download' : 'Search Online',
                filled: true,
                onTap: () {
                  Navigator.of(context).pop();
                  if (hostContext.mounted) {
                    showOnlineSearch(hostContext, result.searchText);
                  }
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}
