import 'utils/user_activity.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:audio_service/audio_service.dart';
import 'package:audio_service_mpris/audio_service_mpris.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:window_manager/window_manager.dart';
import 'core/hive_boxes.dart';
import 'core/build_flavor.dart';
import 'core/idle_trim.dart';
import 'core/web_session.dart';
import 'utils/web_form_factor.dart';
import 'widgets/shell/web_form_factor_scope.dart';
import 'widgets/shell/web_update_prompt.dart';
import 'features/local_library/logic/local_library_providers.dart' show localLibraryBootstrapProvider;
import 'features/play_outbox/logic/play_outbox_providers.dart' show offlineSyncBootstrapProvider;
import 'core/motion.dart';
import 'core/pointer_anchor.dart';
import 'core/phone_image_cache.dart';
import 'core/smooth_wheel.dart';
import 'core/theme.dart';
import 'utils/platform_utils.dart';
import 'services/app_notifier.dart';
import 'services/desktop_tray.dart';
import 'services/desktop_registration.dart';
import 'services/linux_connectivity.dart';
import 'services/linux_shutdown.dart';
import 'features/queue_bridge/mpris_sync.dart';
import 'features/queue_bridge/queue_bridge.dart';
import 'features/queue_bridge/queue_covers.dart' show kCoverPx;
import 'package:hive_ce/hive.dart' show Hive;
import 'services/media_key_gate.dart';
import 'services/open_intent.dart';
import 'services/windows_smtc.dart';
import 'services/windows_startup.dart';
import 'services/global_hotkey.dart';
import 'services/mini_player.dart';
import 'widgets/shell/desktop/top_bar.dart' show desktopSearchFocus;
import 'widgets/shell/mini_player_view.dart';
import 'services/window_manager_service.dart';
import 'widgets/app_scaffold.dart';
import 'widgets/shell/title_bar.dart';
import 'widgets/shell/tv_frame.dart';
import 'features/pairing/ui/tv_pair_screen.dart';
import 'screens/login_screen.dart';
import 'player/artwork.dart';
import 'player/artwork_field.dart';
import 'dart:async';
import 'package:flutter/services.dart' show MethodChannel;
import 'services/cache_settings_service.dart';
import 'services/play_cache.dart';
import 'providers/settings_provider.dart';
import 'offline_service.dart';
import 'services/navi_audio_handler.dart';
import 'services/android_integration.dart';
import 'features/social/logic/people_providers.dart' show friendAlertSinkProvider, reactionAlertSinkProvider;
import 'services/notification_triggers.dart';
import 'services/auto/browse_tree.dart' show CarStyle;
import 'core/crash_log.dart';
import 'providers/player_provider.dart';
import 'features/everyday/profiles_providers.dart' show profilesBootstrapProvider;
import 'player/queue_persistence.dart';
import 'features/auto_download/logic/auto_download_providers.dart';
import 'features/downloads/logic/background_downloads.dart';

// ---------------------------------------------------------------------------
// globalAudioHandler — the single NaviAudioHandler instance shared across
// the entire app.  Initialised before runApp() so providers can read it.
// ---------------------------------------------------------------------------
late final NaviAudioHandler globalAudioHandler;

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // "Start with Windows" launches with --minimized: open hidden in the tray.
  final startHidden = WindowsStartup.supported && WindowsStartup.startsMinimized(args);
  UserActivity.install();
  CrashLog.install();

  // Android applies its phone budget after low-memory detection below.
  if (!PlatformUtils.isAndroid) {
    PaintingBinding.instance.imageCache
      ..maximumSizeBytes = 25 * 1024 * 1024
      ..maximumSize = 60;
  }
  if (PlatformUtils.isDesktop) {
    // A 1000-row table shows ~25 covers at a time and scrolls back over them;
    // 60 decoded images evicted each other and re-decoded on every pass. 36-250 px
    // thumbnails are 20-250 KB each, so 400 of them fit well inside 160 MB.
    PaintingBinding.instance.imageCache
      ..maximumSizeBytes = 160 * 1024 * 1024
      ..maximumSize = 400;
    // Eased mouse-wheel scrolling instead of a jump per notch (browsers
    // already smooth the wheel themselves).
    if (PlatformUtils.isNativeDesktop) {
      SmoothWheel.install();
      IdleTrim().install();   // empty the cover cache after a minute out of sight
    }
  }

  // MEM-OPT: Configure CachedNetworkImage's separate cache manager.
  // Without this, it uses DefaultCacheManager which has no object count limit
  // and can accumulate hundreds of decoded images during a long listening session.
  // Note: flutter_cache_manager's DefaultCacheManager is already transitive.

  if (kIsWeb) {
    // Phone or desktop UI, from the user agent and the window width. Decided
    // before the first frame; WebFormFactorScope keeps it current on resize.
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    WebFormFactor.refresh(view.physicalSize.width / view.devicePixelRatio);
    // A sign-in from earlier in this tab (or "Stay signed in"): JWT only.
    WebSession.restore();
  }

  await HiveBoxes.init();
  await PlatformUtils.detectTelevision();
  // A TV remote is always "keys": without this the focus ring vanishes whenever
  // the system reports a non-key input (closing the on-screen keyboard, say).
  if (PlatformUtils.isTv) {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  }
  if (PlatformUtils.isAndroid) {
    configurePhoneImageCache(
      PaintingBinding.instance.imageCache,
      constrained: PlatformUtils.isConstrained,
      enabled: true,
    );
  }

  // BUG-FIX-2: Must initialize OfflineService before runApp() so that
  // DownloadStateNotifier.build() finds _prefs non-null on its very first
  // access.  Without this await, _prefs is null on cold start and
  // getDownloadedSongIds() returns [] — making all downloaded badges vanish.
  try {
    await OfflineService().initialize();
  } catch (e, st) {
    // Offline songs just won't show as downloaded; the app must still open.
    // In a browser this is expected: there is no download folder (the
    // pending-scrobble outbox still works, it only needs preferences).
    debugPrint('⚠️  OfflineService.initialize failed ($e)\n$st');
    if (!kIsWeb) CrashLog.record(e, st);
  }

  // ── Media kit: required on Linux / Windows for just_audio playback ─────────
  if (PlatformUtils.isLinux || PlatformUtils.isWindows) {
    try {
      // Linux uses the system's libmpv (package libmpv2).
      JustAudioMediaKit.ensureInitialized();
    } catch (e, st) {
      // Nothing will play, but the app must still open and say why in the log.
      debugPrint('⚠️  Audio engine unavailable ($e)\n$st');
      CrashLog.record(e, st);
    }
  }
  if (PlatformUtils.isLinux) await installLinuxConnectivityFallback();

  // ── Desktop window setup ───────────────────────────────────────────────────
  if (PlatformUtils.supportsWindowManager) {
    await windowManager.ensureInitialized();
    final options = WindowOptions(
      title: kNaviVibeDevProfile ? 'NaviVibe Dev' : 'NaviVibe',
      size: Size(1280, 800),
      minimumSize: WindowManagerService.minimumSize,
      center: true,
      backgroundColor: Colors.transparent,
      // Windows draws its own title bar (NaviTitleBar) so the chrome matches.
      titleBarStyle: NaviTitleBar.enabled ? TitleBarStyle.hidden : TitleBarStyle.normal,
      windowButtonVisibility: !NaviTitleBar.enabled,
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      // Hidden only when the tray can bring it back (the icon is set up below).
      if (startHidden && DesktopTray.keepInTray) return;
      await windowManager.show();
      await windowManager.focus();
    });
  }

  final container = ProviderContainer(overrides: [
    // "Friend started listening" notifications (Android notification / Windows toast).
    friendAlertSinkProvider.overrideWithValue(const AppFriendAlertSink()),
    reactionAlertSinkProvider.overrideWithValue(const AppReactionAlertSink()),
  ]);

  // ── MPRIS registration (Linux only) ──────────────────────────────────────
  if (PlatformUtils.isLinux) {
    AudioServiceMpris.registerWith();
  }

  // Songs heard this session stay on disk (least recently used go first once
  // the size limit in Settings is reached). Ready before the first queue is
  // built, so cached files are named from the start.
  PlayCache.instance.configure(maxBytes: () => CacheSettingsService().getMusicCacheMaxMb() * 1024 * 1024);
  try {
    await PlayCache.instance.initialize();
  } catch (e) {
    debugPrint('PlayCache: $e');
  }

  // ── AudioService init ──────────────────────────────────────────────────────
  try {
    globalAudioHandler = await AudioService.init<NaviAudioHandler>(
      builder: () => NaviAudioHandler(
        container.read(subsonicServiceProvider),
        transcodingService: container.read(transcodingProvider),
      ),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.navivibe.audio',
        androidNotificationChannelName: 'NaviVibe',
        // ongoing=false: while paused the notification can be swiped away, which
        // stops the service and clears the media session. With ongoing=true a
        // paused notification was undismissable, and when vivo / OriginOS
        // killed the idle service it stayed behind as a dead, stuck pill.
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: true,
        // Lets the car lay out folders as grids / lists (see CarStyle).
        androidBrowsableRootExtras: CarStyle.rootExtras,
      ),
    );
  } catch (e, st) {
    debugPrint('⚠️  AudioService.init failed ($e)\n$st');
    CrashLog.record(e, st);
    globalAudioHandler = NaviAudioHandler(
      container.read(subsonicServiceProvider),
      transcodingService: container.read(transcodingProvider),
    );
  }

  // Car / browse-tree playback goes through the same path as the UI.
  _wireCarControls(container, globalAudioHandler);
  AndroidIntegration.init(globalAudioHandler);
  AndroidIntegration.listenForOpenIntents(globalAudioHandler.playOpenIntent);
  if (PlatformUtils.isDesktop) _wireDesktopOpenFiles(args);
  wireNotificationTriggers(container);

  // Songs from Settings > Local music: load the file index, match them to the
  // server library, and rescan quietly a few seconds after launch.
  if (PlatformUtils.supportsOfflineFiles) container.read(localLibraryBootstrapProvider);

  // Plays heard offline reach the servers once they can; covers missing from
  // downloads are fetched again.
  container.read(offlineSyncBootstrapProvider);

  // The queue and position are saved when the app is left, and put back
  // (paused) at the next launch.
  container.read(queuePersistenceBootstrapProvider);
  container.read(profilesBootstrapProvider);
  container.read(autoDownloadBootstrapProvider);
  container.read(backgroundDownloadsBootstrapProvider);

  // Compile the Now Playing artwork-field shader before it's first shown.
  unawaited(ArtworkField.precache());

  // Linux: save, stop the player and exit, without GTK's window teardown.
  if (PlatformUtils.isLinux) {
    startMprisSync(container, globalAudioHandler);
    // The queue for an external sidebar: queue.json and com.navivibe.Control.
    final queueBridge = QueueBridge.start(
      container,
      coverUrl: (id) => container.read(subsonicServiceProvider).getCoverArtUrl(id, size: kCoverPx),
    ).catchError((Object e) {
      debugPrint('[QueueBridge] not started (${e.runtimeType})');
      return null;
    });
    unawaited(LinuxShutdown([
      () async => (await queueBridge)?.close(), // first: remove the queue file
      () async => container.read(playerProvider.notifier).flushPersist(),
      WindowManagerService.instance.flush,
      () async {
        await windowManager.hide(); // gone from the screen while the rest finishes
      },
      () => container.read(playerProvider.notifier).leaveSession(), // the other devices: where it stopped
      globalAudioHandler.player.dispose,
      // Saves started by hiding the window or stopping the player are not
      // awaited: let them finish, or one hits a closed box ("HiveError: Box
      // has already been closed", seen on Arch after repeated closes).
      () => Future<void>.delayed(const Duration(milliseconds: 400)),
      Hive.close,
    ]).install());
  }

  if (DesktopTray.supported && !kNaviVibeDevProfile) {
    final player = container.read(playerProvider.notifier);
    unawaited(DesktopTray.instance
        .init(PlaybackTransport(
      playPause: () {
        UserActivity.mark();
        player.togglePlay();
      },
      next: () {
        UserActivity.mark();
        player.playNext();
      },
      previous: () {
        UserActivity.mark();
        player.playPrev();
      },
      isPlaying: () => container.read(playerProvider).isPlaying,
      onHidden: player.releaseIfPaused,
      onQuit: player.leaveSession,
    ))
        .then((_) async {
      // Started hidden but the tray icon failed: nothing could bring the window back.
      if (startHidden && !DesktopTray.instance.ready) {
        await windowManager.show();
        await windowManager.focus();
      }
    }));
    container.listen(playerProvider.select((s) => s.isPlaying), (_, _) => DesktopTray.instance.refreshMenu());
    globalAudioHandler.mediaItem.listen(
      (m) => DesktopTray.instance.setNowPlaying(title: m?.title, artist: m?.artist),
    );
    unawaited(GlobalHotkey.instance.init(_bringForwardForSearch));
    unawaited(AppNotifier.registerWindowsIdentity().then((_) => _startSmtc(container, globalAudioHandler)));
  }

  runApp(
    UncontrolledProviderScope(
      container: container,
      // Browser: phone UI on phones and narrow windows, desktop UI otherwise,
      // switching live on resize. A pass-through on native builds.
      child: const WebFormFactorScope(child: MyMusicPlayerApp()),
    ),
  );
}

/// Audio files named on the command line play at start; a second launch (the
/// runner forwards its files to the running window) plays them through the
/// "navivibe/open_files" channel. Windows also registers its file types.
void _wireDesktopOpenFiles(List<String> args) {
  Future<void> play(List<String> paths) => globalAudioHandler.playOpenFiles([
    for (final p in paths) ViewIntent(uri: p, name: p.split(RegExp(r'[\\/]')).last),
  ]);
  final initial = audioFilesFromArgs(args);
  if (initial.isNotEmpty) unawaited(play(initial));
  if (PlatformUtils.isWindows || PlatformUtils.isLinux) {
    const MethodChannel('navivibe/open_files').setMethodCallHandler((call) async {
      if (call.method != 'open') return;
      final paths = audioFilesFromArgs(pathsFromForwarded(call.arguments));
      debugPrint('[OpenFiles] forwarded by a second launch: ${paths.length}');
      if (paths.isNotEmpty) await play(paths);
    });
  }
  if (PlatformUtils.isWindows && !kNaviVibeDevProfile) {
    unawaited(registerWindowsFileTypes());
  }
}

/// The global shortcut: leave the mini player, show and focus the window, and
/// put the caret in the search field.
Future<void> _bringForwardForSearch() async {
  try {
    await MiniPlayer.instance.exit();
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.show();
    await windowManager.focus();
    selectAppTab(AppTab.search);
    // The field exists once the Search tab has built; ask after the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => desktopSearchFocus.requestFocus());
    WidgetsBinding.instance.scheduleFrame();
  } catch (e) {
    debugPrint('[Hotkey] could not open search: $e');
  }
}

/// Windows volume flyout / lock screen / hardware media keys. Same path as the
/// tray: through [PlayerNotifier], so they behave like the in-app buttons.
Future<void> _startSmtc(ProviderContainer container, NaviAudioHandler handler) async {
  final sink = await SmtcWindowsSink.create();
  if (sink == null) return;
  PlayerNotifier player() => container.read(playerProvider.notifier);
  // SMTC now owns the hardware media keys; the in-app key bindings step aside.
  MediaKeyGate.instance.smtcActive = true;
  SmtcController(
    gate: MediaKeyGate.instance,
    sink: sink,
    mediaItem: handler.mediaItem,
    playbackState: handler.playbackState,
    transport: SmtcTransport(
      play: () => player().play(),
      pause: () => player().pause(),
      next: () => player().playNext(),
      previous: () => player().playPrev(),
      stop: () => player().stop(),
    ),
  );
}

/// Car and notification controls act through [PlayerNotifier], the same path
/// as the UI, and the handler's icons follow the player's state.
void _wireCarControls(ProviderContainer container, NaviAudioHandler handler) {
  PlayerNotifier player() => container.read(playerProvider.notifier);

  handler.onPlayRequest = (r) => r.shuffle
      ? player().playPlaylist(r.songs, shuffle: true, playlistName: r.name)
      : player().setQueue(r.songs, r.startIndex, playlistName: r.name);

  handler.onCarAction = (action) async {
    final p = player();
    switch (action) {
      case 'like':
        final id = container.read(playerProvider).currentSong?.id;
        if (id != null) await p.toggleStar(id);
      case 'shuffle':
        await p.toggleShuffle();
      case 'repeat':
        await p.cycleRepeat();
    }
  };

  handler.carState = () {
    final s = container.read(playerProvider);
    final song = s.currentSong;
    return (
      liked: song != null && (song.starred || s.starredIds.contains(song.id)),
      shuffle: s.shuffleMode,
      repeat: s.repeatMode,
    );
  };

  // Keep the car's heart / shuffle / repeat icons in step with the app.
  container.listen(
    playerProvider.select((s) => (s.shuffleMode, s.repeatMode, s.starredIds.length, s.currentSong?.id)),
    (_, _) => handler.refreshControls(),
  );
}

class MyMusicPlayerApp extends ConsumerWidget {
  const MyMusicPlayerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // One theme, tinted by the album that's playing.
    final palette = ref.watch(albumPaletteProvider);
    final tokens = AppThemeTokens.fromPalette(palette);
    final motion = ref.watch(settingsProvider.select((s) => s.motionLevel));

    // Reactively toggle image cache boundaries
    final cacheSettings = ref.watch(cacheSettingsNotifierProvider);
    if (PlatformUtils.isAndroid) {
      configurePhoneImageCache(
        PaintingBinding.instance.imageCache,
        constrained: PlatformUtils.isConstrained,
        enabled: cacheSettings.imageCacheEnabled,
      );
    } else if (!cacheSettings.imageCacheEnabled) {
      PaintingBinding.instance.imageCache.maximumSizeBytes = 0;
      PaintingBinding.instance.imageCache.maximumSize = 0;
      PaintingBinding.instance.imageCache.clear();
    } else {
      PaintingBinding.instance.imageCache.maximumSizeBytes = 25 * 1024 * 1024;
      PaintingBinding.instance.imageCache.maximumSize = 60;
    }

    // Route: show LoginScreen on first launch, AppScaffold if already logged in.
    final home = isLoggedIn()
        ? const AppScaffold()
        : PlatformUtils.isTv
            ? const TvPairScreen()
            : const LoginScreen();

    return ThemeTokens(
      tokens: tokens,
      child: MaterialApp(
        title: 'NaviVibe',
        theme: AppTheme.build(tokens),
        scrollBehavior: const NaviScrollBehavior(),
        themeAnimationDuration: const Duration(milliseconds: 450),
        themeAnimationCurve: Curves.easeOutCubic,
        builder: (context, child) => MotionScope.resolve(
          level: motion,
          systemReduced: MediaQuery.disableAnimationsOf(context),
          // TV: overscan margin and larger type. Windows: our own title bar.
          child: PointerAnchor(
            child: TvFrame(
              // Browser: "New version · Reload" when a newer build is live.
              child: WebUpdatePrompt(
                child: MiniPlayerHost(
                  child: NaviTitleBar.enabled
                      ? Column(children: [const NaviTitleBar(), Expanded(child: child!)])
                      : child!,
                ),
              ),
            ),
          ),
        ),
        home: home,
        debugShowCheckedModeBanner: false,
      ),
    );
  }
}
