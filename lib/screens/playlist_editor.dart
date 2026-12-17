import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../features/playlist_cover/mood/cover_style.dart';
import '../features/playlist_cover/mood/mood_cover.dart';
import '../features/playlist_cover/playlist_image_api.dart' show PlaylistImageException;
import '../features/playlist_cover/playlist_image_providers.dart';
import '../models/playlist.dart';
import '../providers/library_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/app_scaffold.dart' show navigateInApp;
import '../widgets/cover_art.dart';
import '../widgets/ui/action_sheet.dart';
import 'playlist_details_screen.dart';

/// Opens the playlist editor as a full-screen sheet. With no [playlist] it
/// creates one (and opens it afterwards); otherwise it edits [playlist].
/// Returns true when something was saved.
Future<bool> showPlaylistEditor(BuildContext context, {Playlist? playlist}) async {
  final saved = await Navigator.of(context, rootNavigator: true).push<bool>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => PlaylistEditor(playlist: playlist)),
  );
  return saved == true;
}

/// Apple Music's New / Edit Playlist: a large artwork button, the title set
/// big and centred, a description, Cancel and Create/Done in the bar.
class PlaylistEditor extends ConsumerStatefulWidget {
  final Playlist? playlist;
  const PlaylistEditor({super.key, this.playlist});

  @override
  ConsumerState<PlaylistEditor> createState() => _PlaylistEditorState();
}

class _PlaylistEditorState extends ConsumerState<PlaylistEditor> {
  late final _title = TextEditingController(text: widget.playlist?.name ?? '');
  late final _description = TextEditingController(text: widget.playlist?.comment ?? '');
  File? _image;
  bool _saving = false;

  /// The cover style picked here; kept only when Done is pressed.
  late PlaylistCoverStyle _style = widget.playlist == null
      ? PlaylistCoverStyle.fallback
      : ref.read(playlistCoverStyleProvider(widget.playlist!.id));

  /// Remove the playlist's own picture on Done.
  bool _removePicture = false;

  bool get _creating => widget.playlist == null;

  @override
  void initState() {
    super.initState();
    _title.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.image);
    final path = picked?.files.single.path;
    if (path != null) setState(() => _image = File(path));
  }

  /// Whether the server holds a picture of this playlist's own that stays.
  bool get _ownPicture =>
      !_creating && !_removePicture && ref.watch(playlistHasOwnImageProvider(widget.playlist!.id));

  void _removeArtwork() => setState(() {
        if (_image != null) {
          _image = null;
        } else {
          _removePicture = true;
        }
      });

  Future<void> _save() async {
    final name = _title.text.trim();
    if (name.isEmpty || _saving) return;
    setState(() => _saving = true);
    final svc = ref.read(subsonicServiceProvider);
    try {
      final playlist = _creating ? await ref.read(playlistControllerProvider).create(name) : widget.playlist!;
      await svc.updatePlaylist(
        playlist.id,
        name: _creating ? null : name,
        comment: _description.text.trim(),
      );
      final images = ref.read(playlistOwnImagesProvider.notifier);
      if (_image != null) {
        await ref.read(playlistImageApiProvider).upload(playlist.id, await _image!.readAsBytes(), _image!.path.split(RegExp(r'[\/]')).last);
        images.mark(playlist.id, true);
      } else if (_removePicture) {
        await ref.read(playlistImageApiProvider).remove(playlist.id);
        images.mark(playlist.id, false);
      }
      // On this device only; written in the background so Done never waits.
      ref.read(playlistCoverStylesProvider.notifier).set(playlist.id, _style);
      await svc.invalidatePlaylist(playlist.id);
      ref.invalidate(playlistsProvider);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      final page = Navigator.of(context, rootNavigator: true).context;
      Navigator.of(context).pop(true);
      if (_creating && page.mounted) {
        showToast(page, 'Created “$name”');
        navigateInApp(page, PlaylistDetailsScreen(playlist: playlist));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showToast(
        context,
        e is PlaylistImageException
            ? e.message
            : _creating
                ? 'Couldn’t create the playlist. Try again.'
                : 'Couldn’t save changes. Try again.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final own = _ownPicture;
    final existingArt = own
        ? ref.read(subsonicServiceProvider).getCoverArtUrl(
            (widget.playlist!.coverArt ?? '').isNotEmpty ? widget.playlist!.coverArt : 'pl-${widget.playlist!.id}')
        : null;
    // What the cover will look like: the playlist as edited (the title shows
    // on the big preview), or a new one not saved yet.
    final preview = Playlist(
      id: widget.playlist?.id ?? 'new',
      name: _title.text.trim(),
      comment: '',
      songCount: widget.playlist?.songCount ?? 0,
      duration: widget.playlist?.duration ?? 0,
    );
    final canSave = _title.text.trim().isNotEmpty && !_saving;

    return Scaffold(
      backgroundColor: t.bgSurface,
      appBar: AppBar(
        backgroundColor: t.bgSurface,
        automaticallyImplyLeading: false,
        leadingWidth: 96,
        leading: CupertinoButton(
          padding: const EdgeInsets.only(left: Space.lg),
          onPressed: () => Navigator.of(context).pop(false),
          child: Align(alignment: Alignment.centerLeft, child: Text('Cancel', style: t.body.copyWith(color: t.accent))),
        ),
        title: Text(_creating ? 'New Playlist' : 'Edit Playlist', style: t.headline),
        actions: [
          _saving
              ? const Padding(padding: EdgeInsets.symmetric(horizontal: Space.xl), child: CupertinoActivityIndicator())
              : CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: Space.lg),
                  onPressed: canSave ? _save : null,
                  child: Text(
                    _creating ? 'Create' : 'Done',
                    style: t.headline.copyWith(color: canSave ? t.accent : t.textMuted),
                  ),
                ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Space.xxl, Space.xxl, Space.xxl, Space.huge),
        children: [
          Center(
            child: CupertinoClickable(
              onTap: _pickImage,
              scaleFactor: 0.97,
              semanticLabel: 'Choose artwork',
              child: Container(
                width: 220,
                height: 220,
                decoration: BoxDecoration(
                  color: t.bgElevated,
                  borderRadius: BorderRadius.circular(Radii.hero),
                  boxShadow: const [BoxShadow(color: AppThemeTokens.liftShadow, blurRadius: 24, offset: Offset(0, 10))],
                ),
                clipBehavior: Clip.antiAlias,
                child: _image != null
                    ? Image.file(_image!, fit: BoxFit.cover)
                    : existingArt != null
                        ? CoverArt(url: existingArt, size: 220, radius: 0)
                        : MoodCover(playlist: preview, size: 220, style: _style, showName: true),
              ),
            ),
          ),
          const SizedBox(height: Space.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CupertinoButton(
                onPressed: _pickImage,
                child: Text(
                  _image != null || existingArt != null ? 'Change Artwork' : 'Add Your Picture',
                  style: t.body.copyWith(color: t.accent),
                ),
              ),
              if (_image != null || existingArt != null)
                CupertinoButton(
                  onPressed: _removeArtwork,
                  child: Text('Remove Artwork', style: t.body.copyWith(color: t.accent)),
                ),
            ],
          ),
          const SizedBox(height: Space.md),
          _CoverStylePicker(
            playlist: preview,
            selected: _style,
            onSelect: (s) => setState(() => _style = s),
            note: _image != null || existingArt != null
                ? 'Your picture shows instead of a cover style. Remove it to use one.'
                : null,
          ),
          const SizedBox(height: Space.lg),
          CupertinoTextField(
            controller: _title,
            autofocus: _creating,
            placeholder: 'Playlist Title',
            textAlign: TextAlign.center,
            textCapitalization: TextCapitalization.sentences,
            style: t.title2,
            placeholderStyle: t.title2.copyWith(color: t.textMuted),
            cursorColor: t.accent,
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: t.outline, width: 0.5))),
            padding: const EdgeInsets.symmetric(vertical: Space.md),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: Space.lg),
          CupertinoTextField(
            controller: _description,
            placeholder: 'Description',
            minLines: 2,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            style: t.body,
            placeholderStyle: t.body.copyWith(color: t.textMuted),
            cursorColor: t.accent,
            decoration: BoxDecoration(color: t.bgElevated, borderRadius: BorderRadius.circular(Radii.control)),
            padding: const EdgeInsets.all(Space.md),
          ),
        ],
      ),
    );
  }
}

/// The four cover styles, each a small live preview of this playlist's mood.
class _CoverStylePicker extends StatelessWidget {
  final Playlist playlist;
  final PlaylistCoverStyle selected;
  final ValueChanged<PlaylistCoverStyle> onSelect;
  final String? note;
  const _CoverStylePicker({required this.playlist, required this.selected, required this.onSelect, this.note});

  static const _tile = 68.0;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Cover Style', style: t.headline),
        const SizedBox(height: Space.xs),
        Text(note ?? 'Drawn from the mood of the songs in this playlist.', style: t.footnote.copyWith(color: t.textMuted)),
        const SizedBox(height: Space.md),
        Wrap(
          spacing: Space.md,
          runSpacing: Space.md,
          children: [
            for (final s in PlaylistCoverStyle.values)
              Semantics(
                selected: s == selected,
                button: true,
                child: CupertinoClickable(
                  onTap: () => onSelect(s),
                  semanticLabel: '${s.label} cover style',
                  focusRadius: Radii.control,
                  child: SizedBox(
                    width: _tile + 8,
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(Radii.control + 2),
                            border: Border.all(color: s == selected ? t.accent : Colors.transparent, width: 2.5),
                          ),
                          child: MoodCover(playlist: playlist, size: _tile, radius: Radii.control, style: s),
                        ),
                        const SizedBox(height: Space.xs),
                        Text(
                          s.label,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          style: t.footnote.copyWith(
                            color: s == selected ? t.accent : t.textSecondary,
                            fontWeight: s == selected ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
