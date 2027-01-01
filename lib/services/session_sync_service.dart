// =============================================================================
// SessionSyncService — WebSocket & REST playback session synchronization
//
// Communicates with session.subimusic.me to maintain real-time playback state
// across multiple devices.
//
// SCOPE: Websocket lifecycle only. Exposes reactive streams (`stateStream`,
// `reconnectAttemptStream`). Zero audio playback or UI logic in this class —
// consumption and actions belong to PlayerProvider (Step 5).
// =============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../core/net/shared_http.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/hive_boxes.dart';
import '../core/net/ws_connect_stub.dart' if (dart.library.io) '../core/net/ws_connect_io.dart';
import '../utils/device_utils.dart';
import '../core/endpoints.dart';

// ---------------------------------------------------------------------------
// PlaybackState Model
// ---------------------------------------------------------------------------

/// Authoritative snapshot of playback state as tracked by the session server.
@immutable
class PlaybackState {
  final String? activeDevice;
  final String? activeDeviceName;
  final String? trackId;
  final String? trackTitle;
  final String? artist;
  final String? album;
  final String? coverArtId;
  final double durationS;
  final int positionMs;
  final bool isPlaying;
  final List<String> queue;
  final int queueIndex;
  final DateTime? updatedAt;

  /// Protocol 3: bumped by the server on every change / every change of host.
  final int? epoch;
  final int? version;

  /// Server clock (ms since epoch) at which [positionMs] was true.
  final int? positionAtServerMs;

  /// Why the host's queue can't be edited from other devices right now (`jam`:
  /// it follows a Jam), or null when it can. Protocol 4.
  final String? queueLocked;

  /// The queue edit (its cmdId) that produced this state, when one did. Lets the
  /// device that sent it drop its optimistic copy exactly here. Protocol 4.
  final String? causedByCmdId;

  /// Which revision of the queue this is (protocol 5). A server that sends one
  /// also keeps the session once every device is closed, and takes a session
  /// played offline with the time it was played; null from an older server.
  final int? queueRev;

  /// True when connection is offline / disconnected and passive devices
  /// should cease enforcing active device restrictions.
  final bool syncUnknown;

  const PlaybackState({
    this.activeDevice,
    this.activeDeviceName,
    this.trackId,
    this.trackTitle,
    this.artist,
    this.album,
    this.coverArtId,
    this.durationS = 0,
    this.positionMs = 0,
    this.isPlaying = false,
    this.queue = const [],
    this.queueIndex = 0,
    this.updatedAt,
    this.syncUnknown = false,
    this.epoch,
    this.version,
    this.positionAtServerMs,
    this.queueLocked,
    this.causedByCmdId,
    this.queueRev,
  });

  /// Default initial state before any server synchronization has occurred.
  const PlaybackState.initial()
      : activeDevice = null,
        activeDeviceName = null,
        trackId = null,
        trackTitle = null,
        artist = null,
        album = null,
        coverArtId = null,
        durationS = 0,
        positionMs = 0,
        isPlaying = false,
        queue = const [],
        queueIndex = 0,
        updatedAt = null,
        syncUnknown = false,
        epoch = null,
        version = null,
        positionAtServerMs = null,
        queueLocked = null,
        causedByCmdId = null,
        queueRev = null;

  factory PlaybackState.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(dynamic val) {
      if (val == null) return null;
      if (val is String) return DateTime.tryParse(val);
      if (val is num) {
        // The server stamps unix seconds (a float); older callers sent milliseconds.
        final ms = val < 100000000000 ? (val * 1000).round() : val.round();
        return DateTime.fromMillisecondsSinceEpoch(ms);
      }
      return null;
    }

    List<String> parseQueue(dynamic val) {
      if (val is List) {
        return val.map((e) => e.toString()).toList();
      }
      return const [];
    }

    return PlaybackState(
      activeDevice: json['active_device'] as String? ??
          json['activeDevice'] as String?,
      activeDeviceName: json['active_device_name'] as String? ??
          json['activeDeviceName'] as String?,
      trackId: json['track_id'] as String? ?? json['trackId'] as String?,
      trackTitle:
          json['track_title'] as String? ?? json['trackTitle'] as String?,
      artist: json['artist'] as String?,
      album: json['album'] as String?,
      coverArtId: json['cover_art_id'] as String? ?? json['coverArtId'] as String?,
      durationS: (json['duration_s'] as num?)?.toDouble() ?? 0,
      queueIndex: (json['queue_index'] as num?)?.toInt() ?? 0,
      positionMs: (json['position_ms'] as num?)?.toInt() ??
          (json['positionMs'] as num?)?.toInt() ??
          0,
      isPlaying:
          json['is_playing'] as bool? ?? json['isPlaying'] as bool? ?? false,
      queue: parseQueue(json['queue']),
      updatedAt: parseDate(json['updated_at'] ?? json['updatedAt']),
      epoch: (json['epoch'] as num?)?.toInt(),
      version: (json['version'] as num?)?.toInt(),
      positionAtServerMs: (json['position_at_server_ms'] as num?)?.toInt(),
      queueLocked: switch (json['queue_locked']) { null || false => null, final v => v.toString() },
      causedByCmdId: json['caused_by'] is Map ? (json['caused_by'] as Map)['cmdId']?.toString() : null,
      queueRev: (json['queue_rev'] as num?)?.toInt(),
      syncUnknown: json['sync_unknown'] as bool? ??
          json['syncUnknown'] as bool? ??
          false,
    );
  }

  Map<String, dynamic> toJson() => {
        'active_device': activeDevice,
        'active_device_name': activeDeviceName,
        'track_id': trackId,
        'track_title': trackTitle,
        'artist': artist,
        'album': album,
        'cover_art_id': coverArtId,
        'duration_s': durationS,
        'queue_index': queueIndex,
        'position_ms': positionMs,
        'is_playing': isPlaying,
        'queue': queue,
        'updated_at': ?updatedAt?.toIso8601String(),
        'sync_unknown': syncUnknown,
      };

  PlaybackState copyWith({
    String? activeDevice,
    String? activeDeviceName,
    String? trackId,
    String? trackTitle,
    String? artist,
    String? album,
    String? coverArtId,
    double? durationS,
    int? positionMs,
    bool? isPlaying,
    List<String>? queue,
    int? queueIndex,
    DateTime? updatedAt,
    bool? syncUnknown,
    int? epoch,
    int? version,
    int? positionAtServerMs,
  }) {
    return PlaybackState(
      activeDevice: activeDevice ?? this.activeDevice,
      activeDeviceName: activeDeviceName ?? this.activeDeviceName,
      trackId: trackId ?? this.trackId,
      trackTitle: trackTitle ?? this.trackTitle,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      coverArtId: coverArtId ?? this.coverArtId,
      durationS: durationS ?? this.durationS,
      positionMs: positionMs ?? this.positionMs,
      isPlaying: isPlaying ?? this.isPlaying,
      queue: queue ?? this.queue,
      queueIndex: queueIndex ?? this.queueIndex,
      updatedAt: updatedAt ?? this.updatedAt,
      syncUnknown: syncUnknown ?? this.syncUnknown,
      epoch: epoch ?? this.epoch,
      version: version ?? this.version,
      positionAtServerMs: positionAtServerMs ?? this.positionAtServerMs,
      queueLocked: queueLocked,
      causedByCmdId: causedByCmdId,
      queueRev: queueRev,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlaybackState &&
          runtimeType == other.runtimeType &&
          activeDevice == other.activeDevice &&
          activeDeviceName == other.activeDeviceName &&
          trackId == other.trackId &&
          trackTitle == other.trackTitle &&
          artist == other.artist &&
          album == other.album &&
          coverArtId == other.coverArtId &&
          durationS == other.durationS &&
          queueIndex == other.queueIndex &&
          positionMs == other.positionMs &&
          isPlaying == other.isPlaying &&
          const ListEquality<String>().equals(queue, other.queue) &&
          updatedAt == other.updatedAt &&
          epoch == other.epoch &&
          version == other.version &&
          positionAtServerMs == other.positionAtServerMs &&
          queueLocked == other.queueLocked &&
          causedByCmdId == other.causedByCmdId &&
          queueRev == other.queueRev &&
          syncUnknown == other.syncUnknown;

  @override
  int get hashCode => Object.hash(
        activeDevice,
        activeDeviceName,
        trackId,
        trackTitle,
        artist,
        album,
        coverArtId,
        durationS,
        queueIndex,
        positionMs,
        isPlaying,
        Object.hashAll(queue),
        updatedAt,
        syncUnknown,
        epoch,
        version,
        positionAtServerMs,
        queueLocked,
        causedByCmdId,
        queueRev,
      );

  @override
  String toString() =>
      'PlaybackState(activeDevice: $activeDevice, trackId: $trackId, isPlaying: $isPlaying, pos: ${positionMs}ms, syncUnknown: $syncUnknown)';
}

// ---------------------------------------------------------------------------
// Type Definitions for Dependency Injection
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Devices, remote commands, connection status
// ---------------------------------------------------------------------------

enum SyncDeviceType {
  phone,
  tablet,
  desktop,
  web,
  tv,
  speaker,
  unknown;

  static SyncDeviceType parse(Object? raw) =>
      SyncDeviceType.values.firstWhere((t) => t.name == raw, orElse: () => SyncDeviceType.unknown);
}

/// One of this account's devices that is connected right now.
@immutable
class SyncDevice {
  final String id;
  final String name;
  final SyncDeviceType type;

  /// The host: the device that holds playback.
  final bool active;

  /// Seconds since the server last heard from it (null: not reported).
  final double? lastSeenS;

  const SyncDevice({
    required this.id,
    required this.name,
    this.type = SyncDeviceType.unknown,
    this.active = false,
    this.lastSeenS,
  });

  factory SyncDevice.fromJson(Map<String, dynamic> j) => SyncDevice(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ?? 'Unknown device',
        type: SyncDeviceType.parse(j['type']),
        active: j['active'] == true || j['host'] == true,
        lastSeenS: (j['last_seen_s'] as num?)?.toDouble(),
      );

  @override
  bool operator ==(Object other) =>
      other is SyncDevice && other.id == id && other.name == name && other.type == type && other.active == active;

  @override
  int get hashCode => Object.hash(id, name, type, active);
}

/// What a controller asked the active device to do.
@immutable
class RemoteCommand {
  final String action;
  final int? positionMs;
  final double? volume;
  final String? trackId;
  final int? index;
  final List<String> queue;
  final String fromDevice;
  final String fromName;

  /// Queue edits (protocol 4): the songs a `queue_insert` adds, and the
  /// from → to of a `queue_move`. [index] / [trackId] carry the rest.
  final List<String> trackIds;
  final int? from;
  final int? to;

  const RemoteCommand({
    required this.action,
    this.positionMs,
    this.volume,
    this.trackId,
    this.index,
    this.queue = const [],
    this.fromDevice = '',
    this.fromName = '',
    this.trackIds = const [],
    this.from,
    this.to,
  });

  factory RemoteCommand.fromJson(Map<String, dynamic> j) => RemoteCommand(
        action: j['action']?.toString() ?? '',
        positionMs: (j['position_ms'] as num?)?.toInt(),
        volume: (j['volume'] as num?)?.toDouble(),
        trackId: j['track_id']?.toString(),
        index: (j['index'] as num?)?.toInt(),
        queue: [for (final q in (j['queue'] as List? ?? const [])) q.toString()],
        fromDevice: j['from_device']?.toString() ?? '',
        fromName: j['from_name']?.toString() ?? '',
        trackIds: [for (final q in (j['track_ids'] as List? ?? const [])) q.toString()],
        from: (j['from'] as num?)?.toInt(),
        to: (j['to'] as num?)?.toInt(),
      );
}

/// The four small queue edits any device may send (protocol 4). [wire] is the
/// `cmdType` on the socket and the `action` the host receives.
enum QueueEditType {
  insert('queue_insert'),
  remove('queue_remove'),
  move('queue_move'),
  clearUpcoming('queue_clear_upcoming');

  final String wire;
  const QueueEditType(this.wire);
}

/// The server's answer to a command or transfer this device sent.
@immutable
class CommandResult {
  final bool ok;
  final String action;
  final String? reason;

  /// The command's id, for protocol-3 commands (null for older frames).
  final String? cmdId;

  /// The device it was for, when it named one (transfer, playOn).
  final String? target;
  const CommandResult({required this.ok, required this.action, this.reason, this.cmdId, this.target});

  /// A line for the person: what went wrong and what to do.
  String get message => switch (reason) {
        'no_active_device' => 'Nothing is playing on your devices. Start music on one first.',
        'claim_cooldown' => 'Another device just took over. Try again in a moment.',
        'device_offline' => 'That device went offline.',
        'device_too_old' => 'That device needs the latest NaviVibe to be controlled.',
        'queue_locked' => 'That queue follows a Jam. Change it from the Jam.',
        'queue_changed' || 'stale' => 'The queue changed on the other device. Try again.',
        'is_current' => 'That song is playing. Skip it instead.',
        'queue_full' => 'The queue is full.',
        'unknown_type' => 'Your session server can’t do that yet. Update it, then try again.',
        'offline' => 'Can’t reach your other devices. Check your connection.',
        'timeout' => 'That device didn’t answer. Open NaviVibe on it and try again.',
        'target_offline' => 'That device went offline.',
        'busy' => 'Playback is already moving. Try again in a moment.',
        'epoch_changed' => 'Playback moved to another device. Try again.',
        _ => 'That didn’t work. Try again.',
      };
}

enum SyncConnection { connecting, online, offline }

/// The server asks this device to get ready to become the host: load [trackId] at
/// [positionMs] (paused), then answer with `sendReady(transferId)`. Until it does,
/// the current host keeps playing, so there is no gap.
@immutable
class PrepareTransfer {
  final String transferId;
  final int epoch;
  final String? trackId;
  final int positionMs;
  final List<String> queue;
  final int queueIndex;
  final bool play;

  const PrepareTransfer({
    required this.transferId,
    required this.epoch,
    this.trackId,
    this.positionMs = 0,
    this.queue = const [],
    this.queueIndex = 0,
    this.play = true,
  });

  factory PrepareTransfer.fromJson(Map<String, dynamic> j) => PrepareTransfer(
        transferId: j['transfer_id']?.toString() ?? '',
        epoch: (j['epoch'] as num?)?.toInt() ?? 0,
        trackId: j['track_id']?.toString(),
        positionMs: (j['position_ms'] as num?)?.toInt() ?? 0,
        queue: [for (final q in (j['queue'] as List? ?? const [])) q.toString()],
        queueIndex: (j['queue_index'] as num?)?.toInt() ?? 0,
        play: j['play'] != false,
      );
}

/// NTP-style estimate of `serverTime - deviceTime` from ping round trips. It keeps
/// the lowest-RTT of the last eight samples (the least asymmetric one) and eases
/// toward it, so one slow reply never drags the clock.
class ClockEstimator {
  final List<({int rtt, int offset})> _samples = [];
  int? _offset;

  /// [t0]: device ms when the ping left; [t1]: device ms when the pong arrived;
  /// [serverT]: server ms when it answered.
  void add(int t0, int t1, int serverT) {
    final rtt = t1 - t0;
    if (rtt < 0 || serverT <= 0) return;
    // offset = serverT - (t0 + t1) / 2: the server stamped the middle of the trip.
    final offset = serverT - ((t0 + t1) ~/ 2);
    _samples.add((rtt: rtt, offset: offset));
    if (_samples.length > 8) _samples.removeAt(0);
    final best = _samples.reduce((a, b) => a.rtt <= b.rtt ? a : b);
    final prev = _offset;
    _offset = prev == null || (best.offset - prev).abs() > 1000 ? best.offset : ((prev * 7 + best.offset * 3) / 10).round();
  }

  bool get ready => _offset != null;
  int get offsetMs => _offset ?? 0;
  int get rttMs => _samples.isEmpty ? 0 : _samples.map((s) => s.rtt).reduce(min);
  int serverNowMs(int deviceNowMs) => deviceNowMs + offsetMs;
  void reset() {
    _samples.clear();
    _offset = null;
  }
}

/// A `cmd` frame whose final answer has not come yet.
class _Unacked {
  final Map<String, dynamic> frame;
  final DateTime at;
  final String action;
  final Timer expiry;

  /// The server has it and is working on it (a transfer's "pending").
  bool answered = false;

  String? get target => (frame['args'] as Map)['toDeviceId'] as String?;
  _Unacked({required this.frame, required this.at, required this.action, required this.expiry});
}

typedef WebSocketChannelFactory = WebSocketChannel Function(Uri uri);
typedef JwtSupplier = FutureOr<String?> Function({bool forceRefresh});

// ---------------------------------------------------------------------------
// SessionSyncService
// ---------------------------------------------------------------------------

class SessionSyncService {
  // `--dart-define=NAVIVIBE_SESSION_URL=https://...` points a test build at
  // another session server; the websocket URL follows it.
  static const String defaultHttpBaseUrl =
      Endpoints.session;
  static final String defaultWsBaseUrl =
      '${defaultHttpBaseUrl.replaceFirst(RegExp('^http'), 'ws')}/ws/session';

  final _stateController = StreamController<PlaybackState>.broadcast();
  Stream<PlaybackState> get stateStream => _stateController.stream;

  final _devicesController = StreamController<List<SyncDevice>>.broadcast();
  Stream<List<SyncDevice>> get devicesStream => _devicesController.stream;
  List<SyncDevice> _devices = const [];
  List<SyncDevice> get currentDevices => _devices;

  final _commandController = StreamController<RemoteCommand>.broadcast();
  Stream<RemoteCommand> get commandStream => _commandController.stream;

  final _resultController = StreamController<CommandResult>.broadcast();
  Stream<CommandResult> get resultStream => _resultController.stream;

  final _connectionController = StreamController<SyncConnection>.broadcast();
  Stream<SyncConnection> get connectionStream => _connectionController.stream;
  SyncConnection _connection = SyncConnection.connecting;
  SyncConnection get connection => _connection;

  void _setConnection(SyncConnection c) {
    if (_connection == c) return;
    _connection = c;
    if (!_connectionController.isClosed) _connectionController.add(c);
  }

  final _reconnectAttemptController = StreamController<int>.broadcast();
  Stream<int> get reconnectAttemptStream => _reconnectAttemptController.stream;

  final http.Client _httpClient;

  /// Null: the platform's own socket, with the sign-in in a header where it can
  /// carry one. A factory given from outside gets it in the address.
  final WebSocketChannelFactory? _channelFactory;
  final JwtSupplier? _jwtSupplier;
  final String _wsBaseUrl;
  final String _httpBaseUrl;
  final Future<String> Function() _deviceIdProvider;
  final Random _random;
  final DateTime Function() _now;
  String? _deviceName;
  final Future<String> Function()? _deviceNameProvider;
  final SyncDeviceType _deviceType;

  WebSocketChannel? _channel;

  /// The socket is through: what is sent now is sent. Until then frames wait in
  /// [_pending], so a claim can still go out before the updates that need it.
  bool _open = false;
  DateTime? _openingSince;
  String? _deviceId;
  String? _jwt;
  int _reconnectAttempt = 0;
  Timer? _reconnectTimer;
  Timer? _pingTimer;
  Timer? _pongWatch;
  Timer? _stableTimer;
  Timer? _quickPings;
  Timer? _snapshotWait;

  /// Protocol 5 sends the queue only when it changed: the last one received on
  /// this socket, and the revision it carried.
  int? _queueRev;
  List<String> _queue = const [];
  bool _askedForQueue = false;

  /// Offset between this device's clock and the server's.
  final ClockEstimator clock = ClockEstimator();

  /// What the server says is true now, by this device's reckoning.
  int serverNowMs() => clock.serverNowMs(DateTime.now().millisecondsSinceEpoch);

  /// True once the server has shown it speaks protocol 3 (its states carry an epoch).
  bool _server3 = false;
  bool get serverSpeaksV3 => _server3;

  int? _seenEpoch;
  int? _seenVersion;

  final _prepareController = StreamController<PrepareTransfer>.broadcast();
  Stream<PrepareTransfer> get prepareStream => _prepareController.stream;

  /// Commands sent as `cmd` frames and not yet acknowledged: resent with the same
  /// id after a reconnect, so a dropped socket never loses or doubles an action.
  /// One that is not delivered within [_retryWindow] is refused on [resultStream],
  /// once, and never sent afterwards.
  final Map<String, _Unacked> _unacked = {};
  static const _retryWindow = Duration(seconds: 15);

  void _expire(String id) {
    final entry = _unacked.remove(id);
    if (entry == null || _resultController.isClosed) return;
    entry.expiry.cancel();
    if (entry.answered && _open) return; // delivered: the server is still working on it
    _resultController.add(CommandResult(ok: false, action: entry.action, reason: 'offline', cmdId: id, target: entry.target));
  }

  void _forgetUnacked([bool Function(_Unacked)? which]) => _unacked.removeWhere((_, e) {
        if (which != null && !which(e)) return false;
        e.expiry.cancel();
        return true;
      });

  /// Someone is at the screen until then (the app just came to the front, or a
  /// button was pressed): retries come within a second instead of backing off.
  DateTime? _eagerUntil;
  bool get _eager => _eagerUntil != null && _now().isBefore(_eagerUntil!);
  bool _firstEagerTry = false;

  /// 0.5 s · 2^(attempt-1), capped at 30 s, with full jitter (never under 200 ms).
  static int reconnectDelayMs(int attempt, Random random) {
    final ceiling = min(0.5 * pow(2, attempt - 1), 30.0);
    return max(200, (ceiling * 1000 * random.nextDouble()).round());
  }

  int _failedConnects = 0;

  /// Bumped whenever the account or the connection is torn down, so a connect that
  /// was in flight can tell it is stale.
  int _generation = 0;
  bool _manuallyDisconnected = false;
  bool _isConnecting = false;

  /// Bumped by [resetAccount] so an in-flight [connect] from the old account
  /// does not clear [_isConnecting] for a newer one.
  int _connectEpoch = 0;
  PlaybackState _lastState = const PlaybackState.initial();

  SessionSyncService({
    String? jwt,
    JwtSupplier? jwtSupplier,
    http.Client? httpClient,
    WebSocketChannelFactory? channelFactory,
    String? wsBaseUrl,
    String? httpBaseUrl,
    Future<String> Function()? deviceIdProvider,
    Random? random,
    String? deviceName,
    Future<String> Function()? deviceNameProvider,
    SyncDeviceType deviceType = SyncDeviceType.unknown,
    DateTime Function() now = DateTime.now,
  })  : _now = now,
        _deviceName = deviceName,
        _deviceNameProvider = deviceNameProvider,
        _deviceType = deviceType,
        _jwt = jwt,
        _jwtSupplier = jwtSupplier,
        _httpClient = httpClient ?? sharedHttpClient(),
        _channelFactory = channelFactory,
        _wsBaseUrl = wsBaseUrl ?? defaultWsBaseUrl,
        _httpBaseUrl = httpBaseUrl ?? defaultHttpBaseUrl,
        _deviceIdProvider = deviceIdProvider ?? getOrCreateDeviceId,
        _random = random ?? Random();

  /// Current cached state snapshot.
  PlaybackState get currentState => _lastState;

  /// Current reconnect attempt counter.
  int get reconnectAttempt => _reconnectAttempt;

  /// True when the WebSocket is currently open and not manually disconnected.
  bool get isConnected => _channel != null && !_manuallyDisconnected;

  /// Current persistent device ID.
  String? get deviceId => _deviceId;

  /// How this device introduces itself in the "Playing on" list.
  String? get deviceName => _deviceName;

  // ---------------------------------------------------------------------------
  // 1. Connect Flow
  // ---------------------------------------------------------------------------

  /// Initiates connection to the session synchronization server.
  Future<void> connect() async {
    if (_isConnecting || _channel != null) return;
    _isConnecting = true;
    final connectEpoch = _connectEpoch;
    _manuallyDisconnected = false;
    _openingSince = _now();
    WebSocketChannel? opening;

    try {
      _deviceId ??= await _deviceIdProvider();
      _jwt ??= await _resolveJwt(forceRefresh: false);
      if (_deviceName == null && _deviceNameProvider != null) {
        try {
          _deviceName = await _deviceNameProvider();
        } catch (_) {}
      }

      if (_jwt == null || _jwt!.isEmpty) {
        debugPrint('[SessionSync] ⚠️ No JWT token available — cannot connect');
        _scheduleReconnect(isAuthFailure: true);
        return;
      }

      _setConnection(SyncConnection.connecting);
      Uri address({required bool withToken}) => Uri.parse(_wsBaseUrl).replace(queryParameters: {
        if (withToken) 'token': _jwt!,
        'device_id': _deviceId!,
        if (_deviceName != null && _deviceName!.isNotEmpty) 'device_name': _deviceName!,
        if (_deviceType != SyncDeviceType.unknown) 'device_type': _deviceType.name,
        // 4: also takes queue edits from the other devices. 5: the queue comes only
        // when it changed. (An older server clamps it to what it speaks.)
        'proto': '5',
      });

      final generation = _generation;
      final factory = _channelFactory;
      final channel = opening = factory != null
          ? factory(address(withToken: true))
          : connectWithToken(address(withToken: false), _jwt!) ?? WebSocketChannel.connect(address(withToken: true));
      _open = false;
      _channel = channel;
      // The first try after a wake often hangs on a network that isn't up yet.
      final patience = Duration(seconds: _firstEagerTry && _eager ? 5 : 15);
      _firstEagerTry = false;
      await channel.ready.timeout(patience);
      if (generation != _generation) {
        // The account changed (or we were told to disconnect) while this socket was opening:
        // it belongs to someone who is no longer signed in.
        try {
          unawaited(Future.sync(() => channel.sink.close()).catchError((_) {}));
        } catch (_) {}
        if (identical(_channel, channel)) _channel = null;
        return;
      }

      _stableTimer?.cancel();
      _stableTimer = Timer(const Duration(seconds: 30), () {
        _reconnectAttempt = 0;
        if (!_reconnectAttemptController.isClosed) _reconnectAttemptController.add(0);
      });
      _seenEpoch = null;
      _seenVersion = null;
      _queueRev = null;
      _queue = const [];
      _askedForQueue = false;
      _failedConnects = 0;
      _open = true;
      _setConnection(SyncConnection.online);
      debugPrint('[SessionSync] ✅ connected as ${_deviceName ?? 'device'} (${_deviceType.name}) id=${(_deviceId ?? '').length > 6 ? _deviceId!.substring(0, 6) : _deviceId}');
      _sendWaiting();
      _startPingTimer();

      // Each socket reports only for itself: a socket we already replaced must not
      // tear down its successor (that left an orphan connected under the old account).
      channel.stream.listen(
        (m) {
          if (identical(_channel, channel)) _onMessage(m);
        },
        onDone: () {
          if (identical(_channel, channel)) _onDisconnected(channel.closeCode);
        },
        onError: (e) {
          debugPrint('[SessionSync] ❌ WebSocket error: $e');
          if (identical(_channel, channel)) _onDisconnected(channel.closeCode);
        },
      );

      // The server sends its state on every new socket. Only if that doesn't come is
      // it asked for over REST.
      _snapshotWait?.cancel();
      _snapshotWait = Timer(const Duration(seconds: 2), () async {
        try {
          final restState = await fetchCurrentState();
          if (identical(_channel, channel)) _emitState(restState);
        } catch (e) {
          debugPrint('[SessionSync] ℹ️ REST state fallback: $e');
        }
      });
    } catch (e) {
      debugPrint('[SessionSync] ❌ Connection failed (${e.runtimeType})');
      // A socket that never opened must not count as connected: connect()
      // refuses to start while a channel exists, so leaving it here would stop
      // every later retry.
      final broken = opening;
      try {
        unawaited(Future.sync(() => broken?.sink.close()).catchError((_) {}));
      } catch (_) {}
      // Given up in the meantime (another account, another network): what replaced
      // it is none of this one's business.
      if (connectEpoch != _connectEpoch) return;
      final is4001 = e.toString().contains('4001') || broken?.closeCode == 4001;
      _channel = null;
      _pingTimer?.cancel();
      _setConnection(SyncConnection.offline);
      // A server that keeps refusing the upgrade usually means the credentials changed; ask the
      // supplier again instead of retrying a token that no longer works.
      if (++_failedConnects >= 2) _jwt = null;
      _scheduleReconnect(isAuthFailure: is4001);
    } finally {
      // An account reset already cleared the flag; a newer connect() may own it now.
      if (connectEpoch == _connectEpoch) _isConnecting = false;
    }
  }

  // ---------------------------------------------------------------------------
  // 2. Message Handling
  // ---------------------------------------------------------------------------

  void _onMessage(dynamic raw) {
    try {
      final Map<String, dynamic> json = raw is String
          ? (jsonDecode(raw) as Map<String, dynamic>)
          : (raw as Map<String, dynamic>);

      switch (json['type']) {
        case 'pong':
          final t0 = (json['t0'] as num?)?.toInt();
          // An answer to an earlier ping, still in the pipe, proves nothing about now.
          if (t0 == null || t0 >= _askedAtMs) _pongWatch?.cancel();
          final serverT = (json['server_t'] as num?)?.toInt();
          if (t0 != null && serverT != null) {
            clock.add(t0, DateTime.now().millisecondsSinceEpoch, serverT);
          }
          return; // Heartbeat ack, no state change
        case 'ack':
          final id = json['cmdId']?.toString() ?? '';
          final entry = _unacked[id];
          final status = json['status']?.toString() ?? '';
          if (status == 'ok' && json['pending'] == true) {
            entry?.answered = true;
          } else {
            _unacked.remove(id)?.expiry.cancel();
          }
          if (!_resultController.isClosed && entry != null) {
            final good = status == 'ok' || status == 'duplicate';
            _resultController.add(CommandResult(
                ok: good, action: entry.action, reason: good ? null : (json['reason']?.toString() ?? status), cmdId: id));
          }
          return;
        case 'exec':
          if (json['action'] == 'prepare' && !_prepareController.isClosed) {
            _prepareController.add(PrepareTransfer.fromJson(json));
          }
          return;
        case 'devices':
          _devices = [
            for (final d in (json['payload'] as List? ?? const []))
              if (d is Map) SyncDevice.fromJson(Map<String, dynamic>.from(d)),
          ];
          if (!_devicesController.isClosed) _devicesController.add(_devices);
          return;
        case 'command':
          if (!_commandController.isClosed) _commandController.add(RemoteCommand.fromJson(json));
          return;
        case 'command_result':
          if (!_resultController.isClosed) {
            _resultController.add(CommandResult(
              ok: json['ok'] == true,
              action: json['action']?.toString() ?? '',
              reason: json['reason']?.toString(),
            ));
          }
          return;
      }

      // `state` carries its fields flat and again under "payload"; read the
      // payload when there is one.
      final body = json['payload'] is Map ? Map<String, dynamic>.from(json['payload'] as Map) : json;
      // caused_by rides at the top level only.
      if (json['caused_by'] != null) body['caused_by'] ??= json['caused_by'];
      final rev = (body['queue_rev'] as num?)?.toInt();
      if (rev != null) {
        if (body['queue'] is List) {
          _askedForQueue = false;
        } else if (rev == _queueRev) {
          body['queue'] = _queue;
        } else {
          // A queue this device never got: a state without it would show the wrong
          // songs, so ask for the whole of it and wait for that.
          if (!_askedForQueue) _send({'type': 'get_state'});
          _askedForQueue = true;
          return;
        }
      }
      final incoming = PlaybackState.fromJson(body);
      if (incoming.epoch != null) {
        _server3 = true;
        // The server alone orders states. Within one connection an older one is dropped
        // (a delayed frame must never roll the picture back).
        final e = incoming.epoch!;
        final v = incoming.version ?? 0;
        if (_seenEpoch != null && (e < _seenEpoch! || (e == _seenEpoch! && v < (_seenVersion ?? 0)))) return;
        _seenEpoch = e;
        _seenVersion = v;
      }
      if (rev != null) {
        _queueRev = rev;
        _queue = incoming.queue;
      }
      _snapshotWait?.cancel();
      _emitState(incoming);
    } catch (e) {
      debugPrint('[SessionSync] ❌ Error parsing message: $e (raw: $raw)');
    }
  }

  void _emitState(PlaybackState state) {
    _lastState = state;
    if (!_stateController.isClosed) {
      _stateController.add(state);
    }
  }

  // ---------------------------------------------------------------------------
  // 3. Ping / Heartbeat
  // ---------------------------------------------------------------------------

  void _startPingTimer() {
    _pingTimer?.cancel();
    _quickPings?.cancel();
    _ping();
    // A few quick pings at the start so the clock estimate settles; then every 25 s,
    // inside the ~100 s idle limit Cloudflare puts on a quiet socket.
    var quick = 0;
    _quickPings = Timer.periodic(const Duration(seconds: 2), (t) {
      if (++quick >= 3) t.cancel();
      _ping();
    });
    _pingTimer = Timer.periodic(const Duration(seconds: 25), (_) => _ping());
  }

  void _ping({bool now = false}) {
    if (!_open) return;
    final t0 = DateTime.now().millisecondsSinceEpoch;
    _send({'type': 'ping', 't0': t0});
    // The server answers every ping. No answer in 10 s means the socket is half-open
    // (the phone slept, the Wi-Fi changed): start over rather than wait for a close
    // that never comes. Nothing stretches a short wait that is already running: not a
    // routine ping, and not a second tap.
    if (_waking && (_pongWatch?.isActive ?? false)) return;
    _waking = now;
    _askedAtMs = t0;
    _pongWatch?.cancel();
    _pongWatch = Timer(now ? _wakePatience : const Duration(seconds: 10), () {
      debugPrint('[SessionSync] ⚠️ no pong, reconnecting');
      final dead = _channel;
      try {
        unawaited(Future.sync(() => dead?.sink.close()).catchError((_) {}));
      } catch (_) {}
      _onDisconnected();
      if (now) checkNow(); // someone is looking at the screen: no back-off
    });
  }

  /// How long a socket gets to prove it is alive once the device is back, or
  /// once a command was sent on it.
  static const _wakePatience = Duration(seconds: 3);
  bool _waking = false;

  /// When the ping whose answer is awaited left.
  int _askedAtMs = 0;

  /// The device woke up, or its network changed: the socket may have died without
  /// a word. Asks it at once, and replaces it if no answer comes within 3 s;
  /// with no socket, connects now instead of waiting out the back-off.
  void checkNow() {
    if (_manuallyDisconnected) return;
    _eagerUntil = _now().add(_retryWindow);
    _firstEagerTry = true;
    if (_open) return _ping(now: true);
    if (_isConnecting) {
      final since = _openingSince;
      if (since == null || _now().difference(since) < _wakePatience) return;
      // Still knocking on the network it had before.
      final stuck = _channel;
      _channel = null;
      _generation++;
      _connectEpoch++;
      _isConnecting = false;
      try {
        unawaited(Future.sync(() => stuck?.sink.close()).catchError((_) {}));
      } catch (_) {}
    }
    _reconnectTimer?.cancel();
    _reconnectAttempt = 0;
    unawaited(connect());
  }

  // ---------------------------------------------------------------------------
  // 4. Disconnect Handling + Reconnect / Backoff
  // ---------------------------------------------------------------------------

  void _onDisconnected([int? closeCode]) {
    debugPrint('[SessionSync] ⚠️ disconnected (close code ${closeCode ?? 'none'})');
    _pingTimer?.cancel();
    _pongWatch?.cancel();
    _quickPings?.cancel();
    _stableTimer?.cancel();
    _snapshotWait?.cancel();
    _open = false;
    _channel = null;
    _devices = const [];
    if (!_devicesController.isClosed) _devicesController.add(_devices);
    _setConnection(SyncConnection.offline);

    if (_manuallyDisconnected) return;

    final is4001 = closeCode == 4001;
    if (is4001) {
      debugPrint(
        '[SessionSync] 🔒 Server closed socket with 4001 (Unauthorized) — invalidating token',
      );
      _jwt = null;
    }

    // "Sync unknown": nothing here is certain until the link is back. A remote keeps
    // what the other device last played, so its screen survives a short drop; the
    // player decides how long (see OutageHold). A host's own player knows better.
    final host = _lastState.activeDevice;
    final following = host != null && host != _deviceId;
    _emitState((following ? _lastState : const PlaybackState.initial()).copyWith(syncUnknown: true));

    _scheduleReconnect(isAuthFailure: is4001);
  }

  void _scheduleReconnect({bool isAuthFailure = false}) {
    if (_manuallyDisconnected) return;

    _reconnectTimer?.cancel();

    if (isAuthFailure && _reconnectAttempt < 3) {
      _jwt = null;
      _reconnectAttempt++;
      _reconnectAttemptController.add(_reconnectAttempt);

      // Re-fetch the JWT via jwtSupplier before retrying instead of backing off forever
      _reconnectTimer = Timer(const Duration(milliseconds: 500), () async {
        if (!_manuallyDisconnected) {
          String? newToken;
          try {
            newToken = await _resolveJwt(forceRefresh: true);
          } catch (e) {
            debugPrint('[SessionSync] ❌ Re-auth failed: $e');
          }
          if (newToken != null && newToken.isNotEmpty) {
            connect();
          } else {
            debugPrint(
              '[SessionSync] ❌ Re-auth failed — no valid token retrieved',
            );
            // Keep retrying with the normal back-off instead of going quiet.
            _scheduleReconnect();
          }
        }
      });
      return;
    }

    // While someone waits the count stands still too, so what follows starts small.
    if (!_eager || _reconnectAttempt < 2) _reconnectAttempt++;
    if (isAuthFailure) _jwt = null; // ask for the credentials again on the next try
    // 0.5 s · 2^n, capped at 30 s, with full jitter: a crowd of devices that lost the
    // server together does not come back together.
    final wait = reconnectDelayMs(_reconnectAttempt, _random);
    final delay = Duration(milliseconds: _eager ? min(wait, 1000) : wait);

    _reconnectTimer = Timer(delay, () {
      if (!_manuallyDisconnected) {
        connect();
      }
    });

    _reconnectAttemptController.add(_reconnectAttempt);
  }

  // ---------------------------------------------------------------------------
  // 5. REST Authoritative State Fetch
  // ---------------------------------------------------------------------------

  /// Fetches the authoritative playback state from `GET /playback/state`.
  Future<PlaybackState> fetchCurrentState() async {
    _jwt ??= await _resolveJwt(forceRefresh: false);
    final uri = Uri.parse('$_httpBaseUrl/playback/state');

    var resp = await _httpClient.get(
      uri,
      headers: {
        if (_jwt != null && _jwt!.isNotEmpty) 'Authorization': 'Bearer $_jwt',
        'Accept': 'application/json',
      },
    ).timeout(const Duration(seconds: 10));

    if (resp.statusCode == 401) {
      debugPrint(
        '[SessionSync] 🔒 REST /playback/state returned 401 — refreshing token & retrying',
      );
      _jwt = null;
      final refreshedToken = await _resolveJwt(forceRefresh: true);
      if (refreshedToken != null && refreshedToken.isNotEmpty) {
        resp = await _httpClient.get(
          uri,
          headers: {
            'Authorization': 'Bearer $refreshedToken',
            'Accept': 'application/json',
          },
        ).timeout(const Duration(seconds: 10));
      }
    }

    if (resp.statusCode == 200) {
      final dynamic data = jsonDecode(resp.body);
      if (data is Map<String, dynamic>) {
        return PlaybackState.fromJson(data);
      }
    }

    throw HttpException(
      'Failed to fetch playback state: HTTP ${resp.statusCode}',
      uri: uri,
    );
  }

  // ---------------------------------------------------------------------------
  // 6. Outbound Methods
  // ---------------------------------------------------------------------------

  /// Pushes a playback state delta / update frame to the session server.
  ///
  /// [asOfMs] (server clock) is for a session this device played on its own and
  /// reports afterwards: the server takes it only if nothing newer happened.
  void pushStateUpdate({
    int? asOfMs,
    String? trackId,
    int? positionMs,
    bool? isPlaying,
    List<String>? queue,
    String? trackTitle,
    String? artist,
    String? album,
    String? coverArtId,
    double? durationS,
    int? queueIndex,
    bool? queueLocked,
  }) {
    _send({
      'type': 'state_update',
      // Sent as "jam" or null (unlocked); left out when not given.
      if (queueLocked != null) 'queue_locked': queueLocked ? 'jam' : null,
      'track_id': ?trackId,
      'position_ms': ?positionMs,
      'is_playing': ?isPlaying,
      'queue': ?queue,
      'track_title': ?trackTitle,
      'artist': ?artist,
      'album': ?album,
      'cover_art_id': ?coverArtId,
      'duration_s': ?durationS,
      'queue_index': ?queueIndex,
      'as_of_ms': ?asOfMs,
    });
  }

  /// Sends a playback handoff / transfer request to switch active device.
  /// The server hands the playhead over with it.
  ///
  /// [force] says a person asked for it: without it the server ignores a claim
  /// that comes seconds after another device's (two devices fighting over the
  /// host seat).
  void transferPlayback(String deviceId, {String? deviceName, bool force = false}) {
    if (_server3) {
      // Compare-and-swap on the epoch we last saw: if someone moved playback first, the
      // server answers "stale" and we adopt its state instead of fighting it.
      _cmd('transfer', {'toDeviceId': deviceId, 'force': force, 'baseEpoch': ?_seenEpoch}, action: 'transfer');
      return;
    }
    _send({
      'type': 'transfer_playback',
      'device_id': deviceId,
      'device_name': ?deviceName,
      if (force) 'force': true,
    });
  }

  /// Stops being the active device (the server keeps the position).
  void releasePlayback() => _send({'type': 'release_playback'});

  /// This device is closing for good. If it is the host it lets go, so the others
  /// see the song paused where it stopped instead of waiting out a lost
  /// connection. Push the final state first. Never takes longer than [atMost].
  Future<void> leave({Duration atMost = const Duration(milliseconds: 900)}) async {
    if (_open && _deviceId != null && _lastState.activeDevice == _deviceId) {
      final gone = stateStream.firstWhere((s) => s.activeDevice != _deviceId);
      releasePlayback();
      try {
        await gone.timeout(atMost);
      } catch (_) {
        // No answer: the frames are on their way, and the exit doesn't wait.
      }
    }
    disconnect();
  }

  /// Remote control: asks the active device (or [target]) to do [action].
  /// Answered on [resultStream].
  ///
  /// With the link down it is held for a moment and sent on reconnect, or refused
  /// on [resultStream].
  ///
  /// Returns the command id (protocol 3) that the answer on [resultStream]
  /// carries. Null on an older server: answered without an id, or, with no link
  /// ([isConnected] is false), not sent at all.
  String? sendCommand(
    String action, {
    int? positionMs,
    double? volume,
    String? trackId,
    int? index,
    List<String>? queue,
    String? target,
  }) {
    if (_manuallyDisconnected || (_channel == null && !_server3)) return null;
    if (_server3) {
      return _cmd(
        switch (action) { 'set_queue' => 'setQueue', 'play_track' => 'playTrack', _ => action },
        {
          'position_ms': ?positionMs,
          'volume': ?volume,
          'track_id': ?trackId,
          'index': ?index,
          'queue': ?queue,
          'target': ?target,
        },
        action: action,
      );
    }
    _send({
      'type': 'command',
      'action': action,
      'position_ms': ?positionMs,
      'volume': ?volume,
      'track_id': ?trackId,
      'index': ?index,
      'queue': ?queue,
      'target': ?target,
    });
    return null;
  }

  /// Starts [queue] (song ids) at [index] on [deviceId], which need not be the
  /// device that plays now (`cross-device-v1`, protocol 3 servers that have it):
  /// the target loads it, then takes over from the current host, which keeps
  /// playing until then. [meta] names the song for the other devices' screens.
  /// Returns the command id, or null when it cannot be sent (signed out / old server).
  String? playOn(
    String deviceId,
    List<String> queue,
    int index, {
    Map<String, dynamic> meta = const {},
  }) {
    if (!_server3 || _manuallyDisconnected) return null;
    return _cmd(
      'playOn',
      {
        'toDeviceId': deviceId,
        'queue': queue,
        'index': index,
        'force': true,
        ...meta,
      },
      action: 'playOn',
    );
  }

  /// Edits the host's queue from this device (protocol 4): `queue_insert`
  /// {track_ids, position: "next" | "end" | index, after_id?}, `queue_remove`
  /// {index, track_id}, `queue_move` {from, to, track_id}, `queue_clear_upcoming`.
  /// Carries the last state version seen, so the server can rebase or refuse an
  /// edit made on an older queue. Returns the command id the answer on
  /// [resultStream] (and the confirming state's `causedByCmdId`) will carry, or
  /// null when it could not be sent (signed out, or a server older than protocol 3).
  String? sendQueueEdit(QueueEditType type, Map<String, dynamic> args) {
    if (!_server3 || _manuallyDisconnected) return null;
    return _cmd(type.wire, args, action: type.wire);
  }

  /// A protocol-3 command: carries an id, is acknowledged, and is resent after a
  /// reconnect (once, thanks to the id) if the answer never came. A ping goes with
  /// it, so a link that died without a word is replaced within 3 s; with no link,
  /// one is opened now.
  String _cmd(String type, Map<String, dynamic> args, {required String action}) {
    final id = generateUuid();
    final frame = {'type': 'cmd', 'cmdId': id, 'cmdType': type, 'args': args, if (_seenVersion != null) 'baseVersion': _seenVersion};
    _unacked[id] = _Unacked(frame: frame, at: _now(), action: action, expiry: Timer(_retryWindow, () => _expire(id)));
    _send(frame);
    if (_open || !_isConnecting) checkNow(); // one that is opening is left to it
    return id;
  }


  /// The prepared device says it has loaded the song; the server may hand it playback.
  void sendReady(String transferId) => _send({'type': 'ready', 'transfer_id': transferId});

  /// Asks for the device list (it is also pushed whenever it changes).
  void requestDevices() => _send({'type': 'get_devices'});

  /// Frames asked for while there was no open socket (the first play after launch
  /// claims playback before the link is up), one per kind: updates are merged,
  /// of the rest the newest wins. Sent the moment the socket opens.
  final Map<String, ({Map<String, dynamic> frame, DateTime at})> _pending = {};

  /// What an update says about one song only: it goes when the song changes.
  static const _songKeys = {'position_ms', 'track_title', 'artist', 'album', 'cover_art_id', 'duration_s'};

  void _keepForLater(Map<String, dynamic> msg) {
    final type = msg['type']?.toString() ?? '';
    // Heartbeats, answers to a socket that is gone, and `cmd` frames (kept, with
    // their id, in [_unacked]) are not for later.
    if (_manuallyDisconnected || type == 'ping' || type == 'ready' || type == 'cmd' || type == 'get_state') return;
    // A command is for right now; if the link is down it is not "later".
    if (type == 'command' && _channel == null) return;
    var frame = msg;
    if (type == 'state_update') {
      final before = _pending[type]?.frame ?? const <String, dynamic>{};
      final sameSong = msg['track_id'] == null || msg['track_id'] == before['track_id'];
      frame = {
        for (final e in before.entries)
          if (sameSong || !_songKeys.contains(e.key)) e.key: e.value,
        ...msg,
      };
    } else if (type == 'release_playback') {
      _dropWaitingClaim();
    }
    _pending[type] = (frame: frame, at: _now());
  }

  void _dropWaitingClaim() {
    _pending.remove('transfer_playback');
    _forgetUnacked((e) => e.action == 'transfer');
  }

  void _send(Map<String, dynamic> msg) {
    if (!_open || _channel == null) {
      _keepForLater(msg);
      return;
    }
    try {
      _channel!.sink.add(jsonEncode(msg));
    } catch (e) {
      debugPrint('[SessionSync] ❌ Failed to send message: $e');
    }
  }

  /// The socket just opened: what was asked for meanwhile, and the commands whose
  /// answer never came. A claim goes first, so the updates that follow come from
  /// the active device.
  void _sendWaiting() {
    final now = _now();
    bool recent(DateTime at) => now.difference(at) <= _retryWindow;
    final update = _pending.remove('state_update');
    final claim = _pending.remove('transfer_playback');
    // Old news must not overwrite, or an old claim interrupt, what the other devices
    // did since. (A device still playing claims again if it finds nobody playing.)
    // (A phone that was frozen can get here before the timer that refuses these.)
    for (final id in [for (final e in _unacked.entries) if (!recent(e.value.at)) e.key]) {
      _expire(id);
    }
    final frames = [
      if (claim != null && recent(claim.at)) claim.frame,
      for (final e in _unacked.values) if (e.action == 'transfer') _withoutStaleEpoch(e.frame),
      if (update != null && recent(update.at)) update.frame,
      for (final e in _unacked.values) if (e.action != 'transfer') e.frame,
      for (final e in _pending.values) if (recent(e.at)) e.frame,
    ];
    _pending.clear();
    frames.forEach(_send);
  }

  /// A claim a person asked for holds whatever happened during the outage; the
  /// epoch it was made against may be gone, and would only get it refused.
  static Map<String, dynamic> _withoutStaleEpoch(Map<String, dynamic> frame) {
    final args = frame['args'];
    if (args is! Map || args['force'] != true) return frame;
    return {...frame, 'args': {...args}..remove('baseEpoch')};
  }

  // ---------------------------------------------------------------------------
  // 7. Manual Disconnect & Disposal
  // ---------------------------------------------------------------------------

  /// Manually disconnects the session (e.g. app exit, logout).
  void disconnect() {
    _forgetUnacked();
    _eagerUntil = null;
    _pongWatch?.cancel();
    _quickPings?.cancel();
    _stableTimer?.cancel();
    _snapshotWait?.cancel();
    _open = false;
    _generation++;
    _manuallyDisconnected = true;
    _reconnectTimer?.cancel();
    _pingTimer?.cancel();
    try {
      _channel?.sink.close();
    } catch (_) {}
    _channel = null;
    _setConnection(SyncConnection.offline);
  }

  /// Another account is signing in (or this one signed out): drop the socket, the
  /// cached token, everything the old account's devices told us, and anything
  /// queued for it. The next [connect] authenticates from scratch.
  void resetAccount() {
    disconnect();
    _jwt = null;
    _pending.clear();
    clock.reset();
    _server3 = false;
    _devices = const [];
    if (!_devicesController.isClosed) _devicesController.add(_devices);
    _emitState(const PlaybackState.initial());
    _connectEpoch++;
    _isConnecting = false;
    _reconnectAttempt = 0;
  }

  /// Disposes stream controllers and cleanly tears down connections.
  void dispose() {
    disconnect();
    _stateController.close();
    _prepareController.close();
    _reconnectAttemptController.close();
    _devicesController.close();
    _commandController.close();
    _resultController.close();
    _connectionController.close();
  }

  // ---------------------------------------------------------------------------
  // Helper: JWT Resolution
  // ---------------------------------------------------------------------------

  Future<String?> _resolveJwt({bool forceRefresh = false}) async {
    if (!forceRefresh && _jwt != null && _jwt!.isNotEmpty) {
      return _jwt;
    }
    if (_jwtSupplier != null) {
      _jwt = await _jwtSupplier(forceRefresh: forceRefresh);
      return _jwt;
    }
    // Fallback: build standard Basic token from stored credentials if available
    try {
      final rawUser = HiveBoxes.auth.get(HiveBoxes.kUsername)?.toString() ?? '';
      final rawPass = HiveBoxes.auth.get(HiveBoxes.kPassword)?.toString() ?? '';
      if (rawUser.isNotEmpty && rawPass.isNotEmpty) {
        _jwt = base64Encode(utf8.encode('$rawUser:$rawPass'));
        return _jwt;
      }
    } catch (_) {}
    return null;
  }
}
