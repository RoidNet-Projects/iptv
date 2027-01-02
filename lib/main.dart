import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'package:media_kit_video/media_kit_video.dart' as mk;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart' show VideoPlayer, VideoPlayerController;
import 'audioprobe.dart';
import 'audio_sync.dart';
import 'recovery.dart';
import 'channels.dart';
import 'catalog.dart' show channelName;

Future<bool> detectTV() async {
  if (!Platform.isAndroid) return false;
  try {
    return await const MethodChannel('roidnet/device')
            .invokeMethod<bool>('isTV').timeout(const Duration(milliseconds: 500)) ??
        false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  } on TimeoutException {
    return false;
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  final tv = await detectTV();
  runApp(MaterialApp(debugShowCheckedModeBanner: false, home: ZapperPage(isTV: tv)));
}

/// Alikhbaria on Android TV uses a single player. Other paths use:
/// - `video_player` (ExoPlayer): fast, hardware-decoded — plays the VIDEO of
///   every channel, exactly like the first release.
/// - `media_kit` (libmpv/ffmpeg): an audio-only sidecar (video track disabled,
///   zero video decoding) for sources whose audio ExoPlayer silently drops
///   (MP2/AC-3/DTS). ExoPlayer is muted, the sidecar provides the sound.
///   Because it never decodes video, it stays instant even on weak TV boxes.
class ZapperPage extends StatefulWidget {
  final bool isTV;
  final Future<bool> Function(Source)? recoveryPlayer;
  const ZapperPage({super.key, this.isTV = false, this.recoveryPlayer});
  @override
  State<ZapperPage> createState() => _ZapperPageState();
}

class _ZapperPageState extends State<ZapperPage> with WidgetsBindingObserver {
  List<Channel> channels = [];
  int index = 0;
  int sourceIndex = 0;
  int token = 0; // Invalidates stale async work when the channel changes
  VideoPlayerController? video;
  bool failed = false;
  TuneFailure? _lastFailure;
  String get _reason => switch (_lastFailure) {
    TuneFailure.certificate => 'تعذّر التحقق من شهادة البث',
    TuneFailure.timeout => 'انتهت مهلة فتح البث',
    TuneFailure.decoder => 'تعذّر فك ترميز البث',
    TuneFailure.network => 'تعذّر الاتصال بالخادم',
    TuneFailure.unavailable => 'الخادم لم يوفّر البث',
    _ => 'القناة لا تعمل الآن',
  };
  bool showBanner = false, showList = false;
  bool showExitHint = false;
  String? skipHint;
  int listIndex = 0;
  String typed = '';
  Timer? bannerTimer, typeTimer, exitTimer, skipTimer;
  bool _pausedByLifecycle = false;
  final focus = FocusNode();
  final scroll = ScrollController();
  static const rowH = 68.0;
  VideoPlayerController? _opening;
  List<Channel>? _refreshed;
  bool _hasPlayed = false;

  // Collapsible categories: [rows] is what the list panel actually shows —
  // channel indexes (int) and category headers (_CatHead); only the members
  // of expanded categories appear. Rebuilt whenever a category folds.
  final Set<String> openCats = {};
  List<Object> rows = [];

  // Audio-only media_kit sidecar (created lazily, reused for every MP2 source).
  Player? audioPlayer;
  final _startupCache = StartupCache();
  StreamSubscription? audioErrSub;
  bool audioActive = false; // sidecar currently owns the sound
  int audioRetries = 0;

  // Small on-screen diagnostic line for the audio chain (MP2 channels only):
  // shows probe/sidecar state so audio problems are visible while tuning.
  String? audioHint;
  Timer? audioHintTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  /// The audio sidecar (mpv) keeps playing when the app goes to the
  /// background — unlike ExoPlayer it does not follow the activity
  /// lifecycle. Pause everything on background; re-tune on return so live
  /// streams (and the sidecar's A/V sync) start fresh instead of drifting.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _pausedByLifecycle = true;
      video?.pause();
      unawaited(_tvPlayer?.pause());
      unawaited(audioPlayer?.pause());
    } else if (state == AppLifecycleState.resumed && _pausedByLifecycle) {
      _pausedByLifecycle = false;
      if (mounted && channels.isNotEmpty) _play(index, sourceIndex);
    }
  }

  Future<void> _start() async {
    final prefs = await SharedPreferences.getInstance();
    _prefs = prefs;
    // Resolve old numeric favourites against the pre-upgrade cached order.
    var lastName = prefs.getString('lastName');
    final oldIndex = prefs.getInt('last');
    if (lastName == null && oldIndex != null) {
      try {
        final oldList = jsonDecode(prefs.getString('cache') ?? '[]') as List;
        if (oldIndex >= 0 && oldIndex < oldList.length) lastName = oldList[oldIndex]['name'] as String?;
      } catch (_) {}
    }
    channels = await loadChannels();
    if (!mounted) return;
    if (channels.isEmpty) {
      channels = await refreshChannels() ?? [];
      if (!mounted) return;
    } else {
      unawaited(_refresh());
    }
    if (channels.isEmpty) {
      setState(() => failed = true);
      return;
    }
    _rebuildRows();
    final savedName = channelName(lastName ?? '');
    final last = channels.indexWhere((c) => c.name == savedName);
    final first = token + 1;
    await _play(last < 0 ? 0 : last, 0);
    // A TV may still be bringing Wi-Fi up. Retry only the same selection
    // once, never a superseded or already successful tune.
    if (mounted && token == first && failed && !_hasPlayed) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (mounted && token == first && !_pausedByLifecycle) {
        await _play(index, 0);
      }
    }
  }

  Future<void> _refresh() async {
    final list = await refreshChannels();
    if (!mounted || list == null) return;
    _refreshed = list;
    _applyRefresh();
  }

  // Keep the cursor, decoder and source index stable during a refresh.
  void _applyRefresh() {
    final list = _refreshed;
    if (list == null || showList || _opening != null || channels.isEmpty || (video == null && !_tvReady && !failed))
      return;
    final old = channels[index];
    final next = list.indexWhere((c) => c.name == old.name);
    if (next < 0) return;
    final sources = list[next].sources;
    if ((video != null || _tvReady) &&
        (sources.length != old.sources.length ||
            sources.asMap().entries.any((e) => e.value.url != old.sources[e.key].url))) return;
    setState(() {
      channels = list;
      index = next;
      if (sourceIndex >= sources.length) sourceIndex = 0;
      _refreshed = null;
      _rebuildRows();
    });
  }

  /// Lazily creates the audio-only sidecar player (once per app run).
  Player _ensureAudio() {
    final existing = audioPlayer;
    if (existing != null) return existing;
    final p = Player(
      // 1 MB demuxer cache: small read-ahead keeps the sidecar close to
      // the live edge so its audio tracks ExoPlayer's video.
      configuration: PlayerConfiguration(bufferSize: 1024 * 1024),
    );
    // Audio only from the very first file: no video decoding at all.
    unawaited(p.setVideoTrack(VideoTrack.no()));
    // A/V sync: ffmpeg's HLS demuxer starts live streams 3 segments BEHIND
    // the live edge by default (live_start_index = -3) while ExoPlayer
    // starts at the edge — that gap is the audio-lagging-video drift.
    // Start at the newest segment instead.
    final np = p.platform;
    if (np is NativePlayer) {
      unawaited(np.setProperty('demuxer-lavf-o', 'live_start_index=0'));
    }
    audioPlayer = p;
    return p;
  }

  late SharedPreferences _prefs;
  String _choice(String name) => 'mpv.v1.$name';

  void _forget(String name) {
    if (_prefs.containsKey(_choice(name))) unawaited(_prefs.remove(_choice(name)));
  }

  bool _active(int my) => mounted && token == my && !_pausedByLifecycle;

  Future<bool> _recover(Channel ch, int s, int my) async {
    if (!_active(my)) return true;
    final src = ch.sources[s];
    sourceIndex = s;
    final open = widget.recoveryPlayer;
    bool ready;
    try {
      ready = open == null
          ? await _openTV(src, my, s, recovery: true)
          : await open(src);
    } catch (_) {
      ready = false;
    }
    if (!_active(my)) return true;
    if (!ready) {
      _forget(ch.name);
      return false;
    }
    // A brief flash of video followed by an error must not become a preference.
    final owner = _tvPlayer;
    Future<void>.delayed(const Duration(seconds: 3), () {
      if (_active(my) && (open != null || (_tvReady && owner != null && owner == _tvPlayer)) &&
          _prefs.getString(_choice(ch.name)) != src.url) {
        unawaited(_prefs.setString(_choice(ch.name), src.url));
      }
    });
    return true;
  }

  Player? _tvPlayer;
  mk.VideoController? _tvVideo;
  StreamSubscription<bool>? _tvEnded;
  bool _tvReady = false;

  Future<void> _closeTV() async {
    final old = _tvPlayer;
    final ended = _tvEnded;
    _tvPlayer = null;
    _tvVideo = null;
    _tvEnded = null;
    _tvReady = false;
    await ended?.cancel();
    await old?.dispose();
  }

  Future<bool> _openTV(Source src, int my, int source, {bool recovery = false}) async {
    try {
      final p = Player(configuration: PlayerConfiguration(bufferSize: 8 * 1024 * 1024));
      _tvPlayer = p;
      final controller = recovery
          ? mk.VideoController(p, configuration: const mk.VideoControllerConfiguration(hwdec: 'no'))
          : mk.VideoController(p);
      setState(() => _tvVideo = controller);
      final ended = Completer<void>();
      _tvEnded = p.stream.completed.listen((done) {
        if (!done || my != token || _tvPlayer != p || _pausedByLifecycle) return;
        if (!_tvReady) {
          if (!ended.isCompleted) ended.complete();
        } else {
          if (recovery) _forget(channels[index].name);
          unawaited(_play(index, source, legacy: true));
        }
      });
      if (recovery) {
        final native = p.platform;
        if (native is NativePlayer) {
          final path = await playbackRoots(src.url).timeout(const Duration(seconds: 3));
          if (!_active(my) || _tvPlayer != p) return true;
          await native.setProperty('tls-ca-file', path);
          await native.setProperty('tls-verify', 'yes');
          if (await native.getProperty('tls-verify') != 'yes') {
            throw StateError('TLS verification not available');
          }
          if (!_active(my) || _tvPlayer != p) return true;
        }
      }
      // Let a single decoder synchronize both tracks by their stream timestamps.
      // No sidecar, manual delay or audio probe on this path.
      final prepared = Future.wait<void>([
        controller.waitUntilFirstFrameRendered,
        p.stream.audioParams.firstWhere((params) => (params.sampleRate ?? 0) > 0).then<void>((_) {}),
        p.open(Media(src.url, httpHeaders: {
          'User-Agent': 'Mozilla/5.0',
          if (src.referrer.isNotEmpty) 'Referer': src.referrer,
        })),
      ], eagerError: true);
      await Future.any<void>([prepared.then<void>((_) {}), ended.future])
          .timeout(const Duration(seconds: 15));
      if (my != token || !mounted || _tvPlayer != p) return true;
      if (ended.isCompleted) throw StateError('TV stream ended during startup');
      if (_pausedByLifecycle) {
        await p.pause();
        return true;
      }
      _hasPlayed = true;
      setState(() => _tvReady = true);
      _applyRefresh();
      return true;
    } catch (error) {
      if (my != token || !mounted) return true;
      debugPrint('TV startup failed: ${classifyTuneFailure(error).name}');
      setState(() => _tvVideo = null);
      await _closeTV();
      return my != token || _pausedByLifecycle;
    }
  }

  /// Only an explicit zap can skip once, and only before playback starts.
  Future<void> _play(int n, int k, {int zapDir = 0, bool reconnect = true, bool legacy = false, bool manualSource = false}) async {
    final my = ++token;
    index = (n + channels.length) % channels.length;
    sourceIndex = k < channels[index].sources.length ? k : 0;
    final name = channels[index].name;
    SharedPreferences.getInstance().then((p) => p.setString('lastName', name));
    _banner();

    final closingTV = _tvPlayer == null ? null : _closeTV();
    final pending = _opening;
    _opening = null;
    final old = video;
    video = null;
    failed = false;
    _lastFailure = null;
    setState(() {});
    audioErrSub?.cancel();
    audioErrSub = null;
    audioActive = false;
    audioRetries = 0;
    unawaited(audioPlayer?.stop());
    await closingTV;
    await pending?.dispose();
    await old?.dispose();

    if (my != token) return;
    final ch = channels[index];
    final eligible = !legacy && ch.name != 'Alikhbaria Syria' &&
        (Platform.isAndroid || widget.recoveryPlayer != null);
    final saved = eligible ? _prefs.getString(_choice(ch.name)) : null;
    var tried = -1;
    int? candidate;
    if (saved != null && k < ch.sources.length) {
      final preferred = ch.sources.indexWhere((src) => src.url == saved);
      if (preferred < 0) {
        _forget(ch.name);
      } else if (preferred == k || (k == 0 && !manualSource)) {
        tried = preferred;
        if (await _recover(ch, preferred, my)) return;
      }
    }
    // Android 7 times out before the native player reads Lana's HLS playlist.
    // Try the independent TLS stack once, retaining native sources on failure.
    if (eligible && Platform.isAndroid && tried < 0 && k == 0 && !manualSource &&
        ch.name == 'Lana TV' && ch.sources.isNotEmpty &&
        ch.sources.first.url == 'https://cdn.streamlane.tv/hls/ltv/1_0/index.m3u8') {
      int? sdk;
      try {
        sdk = await const MethodChannel('roidnet/device').invokeMethod<int>('sdkInt');
      } on PlatformException {
        // Keep normal player selection if the OS version is unavailable.
      }
      if (!_active(my)) return;
      if (sdk == 24 || sdk == 25) {
        tried = 0;
        if (await _recover(ch, 0, my)) return;
      }
    }
    for (var s = k; s < ch.sources.length; s++) {
      if (my != token || _pausedByLifecycle) return;
      sourceIndex = s;
      final src = ch.sources[s];

      if (!legacy && useUnifiedTV(widget.isTV, ch.name, src.audioDelaySeconds, src.mpv)) {
        if (await _openTV(src, my, s)) return;
        if (my != token || _pausedByLifecycle) return;
        legacy = true;
      }
      final uri = Uri.parse(src.url);
      // These two HLS masters advertise AAC in a separate playlist. Both
      // audio and video must initialize before the native player is ready.
      final souriyaAac = ch.name == 'Al-Souriya TV' &&
          (uri.host == 'shd-gcp-live.edgenextcdn.net' ||
              uri.host == 'c78b2b245115439fa65004296fd1d93d.mediatailor.eu-west-1.amazonaws.com') &&
          uri.path.endsWith('/bitmovin-al-souriya-tv/e3150760fa5fd62776225433b8c3d406/index.m3u8');
      final c = VideoPlayerController.networkUrl(uri, httpHeaders: {
        'User-Agent': 'Mozilla/5.0',
        if (src.referrer.isNotEmpty) 'Referer': src.referrer,
      });
      try {
        _opening = c;
        final timeout = Duration(seconds: _hasPlayed && !souriyaAac ? 15 : 25);
        await c.initialize().timeout(timeout);
        if (my != token) {
          await c.dispose();
          return;
        }
        c.addListener(() {
          // Do not inherit a zap after a source has started.
          if (c.value.hasError && my == token && video == c) {
            if (s + 1 < ch.sources.length) {
              _play(index, s + 1, reconnect: reconnect);
            } else if (reconnect) {
              _play(index, 0, reconnect: false);
            } else {
              _play(index, ch.sources.length, reconnect: false);
            }
          }
        });
        await c.play();
        if (my != token) {
          await c.dispose();
          return;
        }
        if (c.value.hasError) throw StateError('Playback failed during startup');
        _opening = null;
        _hasPlayed = true;
        if (uri.host == 'cdn.streamlane.tv' || uri.host == '183.giatvcdn.com') {
          debugPrint('TV startup OK: ${uri.host}');
        }
        setState(() => video = c);
        _applyRefresh();
        // Known MP2 source: bring the sound in right away.
        if (src.mpv) {
          unawaited(_startMpvAudio(src, my));
        } else if (!souriyaAac) {
          // Unknown source: check the audio codec quietly in the background.
          // ExoPlayer silently drops audio it cannot decode (e.g. MP2) — the
          // sidecar then joins without interrupting the video. Cached per URL.
          _probeAudio(src, my);
        }
        return;
      } catch (error) {
        if (_opening == c) _opening = null;
        await c.dispose();
        if (!_active(my)) return;
        final reason = classifyTuneFailure(error);
        _lastFailure = reason;
        debugPrint('Tune failed: ${ch.name} source ${s+1} (${reason.name})');
        if (eligible && s != tried && canRecover(reason)) {
          candidate = s;
        }
      }
    }
    if (!_active(my)) return;
    if (candidate != null && tried < 0 && await _recover(ch, candidate, my)) return;
    if (!_active(my)) return;
    if (zapDir != 0 && _hasPlayed && channels.length > 1 && !_pausedByLifecycle) {
      _showSkipHint('تخطي: ${ch.name}');
      await _play(index + zapDir, 0);
      return;
    }
    sourceIndex = 0;
    setState(() => failed = true);
    _applyRefresh();
  }

  /// Starts the audio-only sidecar for [src]. The video keeps playing on
  /// ExoPlayer (muted); this player decodes only the audio (MP2/AC-3/...) —
  /// no video decoding, no surface, instant even on weak TV boxes.
  Future<void> _startMpvAudio(Source src, int my) async {
    try {
      final p = _ensureAudio();
      if (my != token) return;
      audioErrSub?.cancel();
      // The same mpv instance is reused across channels, including retries.
      final np = p.platform;
      if (np is NativePlayer) {
        await np.setProperty('audio-delay', '${src.audioDelaySeconds ?? 0.0}');
        if (my != token) return;
      }
      final hold = audioHold(channels[index].name, src.audioDelaySeconds);
      Future<void> configureCache(bool limit) async {
        if (np is! NativePlayer) return;
        try {
          await _startupCache.configure(
            limit: limit,
            current: () => mounted && my == token,
            read: () => np.getProperty('cache-secs'),
            write: (value) => np.setProperty('cache-secs', value),
          );
        } catch (_) {
          // Cache tuning is optional on older native players.
        }
      }
      await configureCache(hold != Duration.zero);
      if (my != token || _pausedByLifecycle) return;
      final ready = Completer<void>();
      final done = Completer<bool>();
      String? firstErr;
      late final StreamSubscription ps, es;
      ps = p.stream.playing.listen((v) {
        if (v && !done.isCompleted) done.complete(true);
      });
      es = p.stream.error.listen((e) {
        firstErr ??= '$e';
        if (!done.isCompleted) done.complete(false);
      });
      final params = hold == Duration.zero ? null : p.stream.audioParams.listen((value) {
        if (value.sampleRate != null && !ready.isCompleted) ready.complete();
      });
      var ok = false;
      try {
        await p.open(
          Media(src.url, httpHeaders: {
            'User-Agent': 'Mozilla/5.0',
            if (src.referrer.isNotEmpty) 'Referer': src.referrer,
          }),
          play: hold == Duration.zero,
        );
        if (my != token) return;
        // Audio only: drop the video track entirely (no wasted CPU).
        await p.setVideoTrack(VideoTrack.no());
        if (hold != Duration.zero) {
          final resumed = await resumeBufferedAudio(
            hold: hold,
            ready: ready.future,
            playbackResult: done.future,
            failed: () => firstErr != null,
            current: () => mounted && my == token && !_pausedByLifecycle && video != null,
            play: () => p.play(),
          );
          if (!resumed && (my != token || _pausedByLifecycle || !mounted)) return;
        }
        ok = await done.future.timeout(
          const Duration(seconds: 10),
          onTimeout: () => p.state.playing,
        );
      } finally {
        if (hold != Duration.zero && my == token) await configureCache(false);
        await params?.cancel();
        await ps.cancel();
        await es.cancel();
      }
      if (my != token) return;
      if (ok) {
        audioActive = true;
        _showAudioHint('الصوت الجانبي يعمل ✓');
        // The sidecar owns the sound now: silence ExoPlayer so a false
        // detection can never produce an echo.
        await video?.setVolume(0.0);
        if (my != token) return;
        audioErrSub = p.stream.error.listen((_) => _onAudioError(src, my));
      } else {
        _showAudioHint('فشل الصوت: ${firstErr ?? 'مهلة 10 ثوان'}');
        unawaited(p.stop());
      }
    } catch (e) {
      if (my == token) _showAudioHint('استثناء الصوت: $e');
    }
  }

  /// Sidecar died mid-stream (live streams hiccup): retry it a couple of
  /// times; the video keeps playing meanwhile, like the fast first release.
  void _onAudioError(Source src, int my) {
    if (my != token || !audioActive) return;
    audioActive = false;
    if (audioRetries >= 2) return;
    audioRetries++;
    _showAudioHint('انقطع الصوت — إعادة المحاولة...');
    Timer(const Duration(seconds: 8), () {
      if (mounted && my == token && !audioActive && video != null) {
        _startMpvAudio(src, my);
      }
    });
  }

  void _showAudioHint(String msg) {
    if (!mounted) return;
    audioHint = msg;
    audioHintTimer?.cancel();
    audioHintTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => audioHint = null);
    });
    setState(() {});
  }

  void _probeAudio(Source src, int my) {
    unawaited(() async {
      try {
        // Let ExoPlayer's own startup finish first: the probe's HTTP requests
        // must never compete with channel switching.
        await Future<void>.delayed(const Duration(seconds: 3));
        if (!mounted || my != token || video == null) return;
        final need = await AudioProbe.needsMpv(src.url, referrer: src.referrer);
        final v = AudioProbe.lastVerdict;
        if (v == 'fetch-failed' || v == 'segment-fetch-failed' || v == 'probe-exception') {
          _showAudioHint('فحص الصوت تعطل: $v');
        } else if (need) {
          _showAudioHint('MP2 → تشغيل الصوت الجانبي...');
        }
        if (mounted && need && my == token && video != null && !audioActive) {
          await _startMpvAudio(src, my);
        }
      } catch (_) {}
    }());
  }

  void _showSkipHint(String msg) {
    skipHint = msg;
    skipTimer?.cancel();
    skipTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => skipHint = null);
    });
  }

  void _banner() {
    showBanner = true;
    bannerTimer?.cancel();
    bannerTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => showBanner = false);
    });
  }

  void _openList() {
    _applyRefresh();
    // Show the playing channel: expand its category when it is folded.
    final cat = channels.isEmpty ? '' : channels[index].cat;
    if (cat.isNotEmpty && !openCats.contains(cat)) openCats.add(cat);
    _rebuildRows();
    listIndex = _rowOfChannel(index);
    setState(() => showList = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollTo());
  }

  /// Channel index -> visible row index (top of the list when hidden).
  int _rowOfChannel(int ch) {
    final r = rows.indexOf(ch);
    return r < 0 ? 0 : r;
  }

  /// Folds/unfolds a category; the cursor stays on its header row.
  void _toggleCat(String cat) {
    if (!openCats.remove(cat)) openCats.add(cat);
    _rebuildRows();
    setState(() => listIndex = rows.indexWhere((r) => r is _CatHead && r.cat == cat));
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollTo());
  }

  // Count channels, skipping header rows and opening a folded destination.
  void _page(int step) {
    final row = rows[listIndex];
    final current = row is _CatHead ? row.first : row as int;
    final target = (current + step).clamp(0, channels.length - 1);
    setState(() {
      if (openCats.add(channels[target].cat)) _rebuildRows();
      listIndex = _rowOfChannel(target);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollTo());
  }

  /// Groups consecutive channels with the same non-empty cat under one
  /// header (emitted before its members); channels without a cat stay flat.
  void _rebuildRows() {
    final out = <Object>[];
    var i = 0;
    while (i < channels.length) {
      final cat = channels[i].cat;
      if (cat.isEmpty) {
        out.add(i++);
        continue;
      }
      var j = i;
      while (j < channels.length && channels[j].cat == cat) {
        j++;
      }
      out.add(_CatHead(cat, i, j - i, openCats.contains(cat)));
      if (openCats.contains(cat)) {
        for (var k = i; k < j; k++) {
          out.add(k);
        }
      }
      i = j;
    }
    rows = out;
  }

  void _scrollTo() {
    if (!mounted || !scroll.hasClients) return;
    final t = ((listIndex + 0.5) * rowH + 8 - scroll.position.viewportDimension / 2)
        .clamp(0.0, scroll.position.maxScrollExtent);
    scroll.jumpTo(t);
  }

  void _handleBack() {
    if (showList) {
      setState(() => showList = false);
      return;
    }
    if (showExitHint) {
      SystemNavigator.pop();
      return;
    }
    setState(() => showExitHint = true);
    exitTimer?.cancel();
    exitTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => showExitHint = false);
    });
  }

  bool _isSelectKey(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter;

  bool _isBackKey(LogicalKeyboardKey k) => k == LogicalKeyboardKey.goBack || k == LogicalKeyboardKey.escape;

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (_isBackKey(k)) {
      _handleBack();
      return KeyEventResult.handled;
    }
    if (showList) {
      if (rows.isEmpty) return KeyEventResult.handled;
      if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.pageDown) {
        _page(10);
      } else if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.pageUp) {
        _page(-10);
      } else if (k == LogicalKeyboardKey.arrowUp) {
        listIndex = (listIndex - 1).clamp(0, rows.length - 1);
        setState(() {});
        _scrollTo();
      } else if (k == LogicalKeyboardKey.arrowDown) {
        listIndex = (listIndex + 1).clamp(0, rows.length - 1);
        setState(() {});
        _scrollTo();
      } else if (_isSelectKey(k)) {
        // OK on a category header folds/unfolds it, on a channel it tunes it.
        // The list stays open either way; close only with Exit/Back.
        final r = rows.isEmpty ? null : rows[listIndex];
        if (r is _CatHead) {
          _toggleCat(r.cat);
        } else if (r is int) {
          _play(r, 0);
        }
      }
      return KeyEventResult.handled;
    }
    if (channels.isEmpty) return KeyEventResult.ignored;
    if (e is KeyRepeatEvent &&
        (k == LogicalKeyboardKey.arrowUp ||
            k == LogicalKeyboardKey.arrowDown ||
            k == LogicalKeyboardKey.channelUp ||
            k == LogicalKeyboardKey.channelDown)) return KeyEventResult.handled;
    if (k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.channelUp ||
        k == LogicalKeyboardKey.pageUp) {
      _play(index + 1, 0, zapDir: 1);
    } else if (k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.channelDown ||
        k == LogicalKeyboardKey.pageDown) {
      _play(index - 1, 0, zapDir: -1);
    } else if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.arrowLeft) {
      final srcs = channels[index].sources;
      if (srcs.length > 1) {
        final step = k == LogicalKeyboardKey.arrowRight ? 1 : -1;
        final next = (sourceIndex + step + srcs.length) % srcs.length;
        _play(index, next, manualSource: true);
      } else {
        _showSkipHint('مصدر وحيد لهذه القناة');
      }
    } else if (k == LogicalKeyboardKey.contextMenu || _isSelectKey(k)) {
      _openList();
    } else if (k.keyLabel.length == 1 && '0123456789'.contains(k.keyLabel)) {
      typed += k.keyLabel;
      setState(() {});
      typeTimer?.cancel();
      typeTimer = Timer(const Duration(milliseconds: 1500), () {
        final n = int.parse(typed) - 1;
        typed = '';
        setState(() {});
        if (n >= 0 && n < channels.length) _play(n, 0);
      });
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    ++token; // Invalidate in-flight starts and delayed retries.
    WidgetsBinding.instance.removeObserver(this);
    bannerTimer?.cancel();
    typeTimer?.cancel();
    exitTimer?.cancel();
    skipTimer?.cancel();
    audioHintTimer?.cancel();
    unawaited(_closeTV());
    _opening?.dispose();
    video?.dispose();
    audioErrSub?.cancel();
    audioPlayer?.dispose();
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ch = channels.isEmpty ? null : channels[index];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Focus(
        focusNode: focus,
        autofocus: true,
        descendantsAreFocusable: false,
        onKeyEvent: _onKey,
        child: GestureDetector(
          // Touch phones have no remote keys: tap = OK (open/close the
          // channel list), vertical swipe = channel zap. TV remotes keep
          // the key path above.
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (showList) {
              setState(() => showList = false);
            } else {
              _openList();
            }
          },
          onVerticalDragEnd: (d) {
            if (showList || channels.isEmpty) return;
            final v = d.primaryVelocity ?? 0;
            if (v <= -250) _play(index + 1, 0, zapDir: 1);
            if (v >= 250) _play(index - 1, 0, zapDir: -1);
          },
          child: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(fit: StackFit.expand, children: [
              // Inner stack: the video and the transient overlays (banner,
              // hints, typed digits...) toggle on and off freely. If they
              // toggled as siblings of the channel-list panel, the panel's
              // slot in the children list would shift and Flutter would
              // REMOUNT it — resetting the list scroll to the top while the
              // cursor stays put (the list "jumping back to the start" by
              // itself, e.g. when the 4s banner hides while it is open).
              Stack(fit: StackFit.expand, children: [
                if (_tvVideo != null)
                  IgnorePointer(child: mk.Video(
                    key: ObjectKey(_tvVideo),
                    controller: _tvVideo!,
                    controls: null,
                    pauseUponEnteringBackgroundMode: false,
                  )),
                if (video != null)
                  Center(
                      child: AspectRatio(aspectRatio: video!.value.aspectRatio, child: VideoPlayer(video!))),
                if (!failed && video == null && !_tvReady)
                  const Center(
                      child: Text('جارٍ فتح القناة…', style: TextStyle(color: Colors.white70, fontSize: 20))),
                if (failed)
                  Center(
                    child: Text(
                      channels.isEmpty ? 'تعذر تحميل قائمة القنوات' : _reason,
                      style: const TextStyle(color: Colors.white, fontSize: 28),
                    ),
                  ),
                if (showBanner && ch != null)
                  Positioned(
                    top: 24,
                    left: 24,
                    right: 24,
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      color: Colors.black54,
                      child: Text(
                        ch.sources.length > 1
                            ? '${index + 1}   ${ch.name}   (مصدر ${sourceIndex + 1}/${ch.sources.length})'
                            : '${index + 1}   ${ch.name}',
                        textDirection: TextDirection.rtl,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                if (skipHint != null)
                  Positioned(
                    bottom: 84,
                    left: 24,
                    right: 24,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                        color: Colors.black87,
                        child: Text(
                          skipHint!,
                          textDirection: TextDirection.rtl,
                          style: const TextStyle(color: Colors.amber, fontSize: 22),
                        ),
                      ),
                    ),
                  ),
                if (showExitHint)
                  Positioned(
                    bottom: 28,
                    left: 24,
                    right: 24,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                        color: Colors.black87,
                        child: const Text(
                          'اضغط رجوع مرة أخرى للخروج',
                          textDirection: TextDirection.rtl,
                          style: TextStyle(color: Colors.white, fontSize: 22),
                        ),
                      ),
                    ),
                  ),
                if (typed.isNotEmpty)
                  Positioned(
                      top: 24,
                      right: 24,
                      child: Text(typed, style: const TextStyle(color: Colors.white, fontSize: 56))),
                if (audioHint != null)
                  Positioned(
                    bottom: 120,
                    left: 24,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      color: Colors.black87,
                      child: Text(
                        audioHint!,
                        style: const TextStyle(color: Colors.amberAccent, fontSize: 17),
                      ),
                    ),
                  ),
              ]),
              if (showList) _channelListPanel(),
            ]),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------- channel list

  Widget _channelListPanel() {
    return Positioned(
      top: 16,
      bottom: 16,
      right: 16,
      width: (MediaQuery.sizeOf(context).width - 32).clamp(0.0, 460.0),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 1, end: 0),
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        builder: (context, t, child) => Transform.translate(
          offset: Offset(70 * t, 0),
          child: Opacity(opacity: 1 - t, child: child),
        ),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xF20F141B),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0x1AFFFFFF)),
            boxShadow: const [
              BoxShadow(color: Color(0x88000000), blurRadius: 32, offset: Offset(0, 10)),
            ],
          ),
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Row(textDirection: TextDirection.rtl, children: [
                const Expanded(
                    child: Text('القنوات',
                        textDirection: TextDirection.rtl,
                        style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold))),
                Text('${channels.length}', style: const TextStyle(color: Color(0xFFAFC3DB), fontSize: 18)),
                GestureDetector(
                    onTap: _handleBack,
                    child: const Padding(
                        padding: EdgeInsets.all(10),
                        child: Icon(Icons.close, color: Colors.white70, size: 22))),
              ]),
            ),
            const Divider(color: Color(0x14FFFFFF), height: 1, indent: 16, endIndent: 16),
            Expanded(
              child: ListView.builder(
                controller: scroll,
                itemExtent: rowH,
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: rows.length,
                itemBuilder: (_, i) => _listRow(i),
              ),
            ),
            const Divider(height: 1, color: Colors.white12),
            const Padding(
                padding: EdgeInsets.all(14),
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('يمين +10    يسار −10     •     OK اختيار     •     رجوع للإغلاق',
                        textDirection: TextDirection.rtl,
                        style: TextStyle(color: Color(0xFFCEDBEA), fontSize: 16)))),
          ]),
        ),
      ),
    );
  }

  Widget _listRow(int i) {
    final row = rows[i];
    if (row is _CatHead) return _catRow(i, row);
    final chIdx = row as int;
    final ch = channels[chIdx];
    final selected = i == listIndex; // cursor
    final playing = chIdx == index; // channel currently on screen
    return GestureDetector(
      // Touch: tapping a row tunes it (same as OK on the remote).
      behavior: HitTestBehavior.opaque,
      onTap: () {
        listIndex = i;
        _play(chIdx, 0);
      },
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        height: rowH - 8,
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2E5E9E) : (playing ? const Color(0xFF1C2E42) : null),
          borderRadius: BorderRadius.circular(13),
          border: selected ? Border.all(color: const Color(0xFF6FA8FF)) : null,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(textDirection: TextDirection.rtl, children: [
          SizedBox(
            width: 46,
            child: Text(
              '${chIdx + 1}',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: selected ? Colors.white : const Color(0xFF9AA7B8),
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 10),
          _logo(ch),
          const SizedBox(width: 14),
          Expanded(
            child: Text(ch.name.contains('|') ? ch.name.split('|').last.trim() : ch.name,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: selected ? FontWeight.bold : FontWeight.w500)),
          ),
          if (playing)
            const Padding(
              padding: EdgeInsets.only(left: 4, right: 10),
              child: Icon(Icons.play_circle_fill, color: Color(0xFFFFB300), size: 22),
            ),
        ]),
      ),
    );
  }

  /// A collapsible category header: OK/tap folds or unfolds the group below.
  Widget _catRow(int i, _CatHead h) {
    final selected = i == listIndex;
    final playing = channels.isEmpty ? false : channels[index].cat == h.cat;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        listIndex = i;
        _toggleCat(h.cat);
      },
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        height: rowH - 8,
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2E5E9E) : const Color(0xFF182434),
          borderRadius: BorderRadius.circular(13),
          border: selected
              ? Border.all(color: const Color(0xFF6FA8FF))
              : Border.all(color: const Color(0x1FFFFFFF)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(textDirection: TextDirection.rtl, children: [
          Icon(
            h.open ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
            color: selected ? Colors.white : const Color(0xFF8FA0B4),
            size: 30,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(h.cat == 'شاهد' ? 'شاهد ومختارات' : h.cat,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textDirection: TextDirection.rtl,
                style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
          ),
          Text('${h.count}', style: const TextStyle(color: Color(0xFFD0DDEB), fontSize: 17)),
          if (playing)
            const Padding(
              padding: EdgeInsets.only(left: 4, right: 6),
              child: Icon(Icons.play_circle_fill, color: Color(0xFFFFB300), size: 22),
            ),
        ]),
      ),
    );
  }

  Widget _logo(Channel ch) {
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        color: const Color(0x26FFFFFF),
        borderRadius: BorderRadius.circular(10),
      ),
      clipBehavior: Clip.antiAlias,
      child: ch.logo.isEmpty
          ? _logoFallback(ch)
          : _LogoImage(key: ValueKey(ch.logo), url: ch.logo, fallback: _logoFallback(ch)),
    );
  }

  Widget _logoFallback(Channel ch) => Center(
        child: Text(
          ch.name.isNotEmpty ? ch.name.substring(0, 1) : '?',
          style: const TextStyle(color: Color(0xFFBFD3EC), fontSize: 20, fontWeight: FontWeight.w700),
        ),
      );
}

/// One collapsible-category header row in the channel list.
class _CatHead {
  final String cat; // display name, from channels.json
  final int first;
  final int count; // channels in the category
  final bool open; // expanded now?
  const _CatHead(this.cat, this.first, this.count, this.open);
}

/// Robust logo loader: hard 6 s timeout + negative cache, so a blocked or
/// hanging CDN (e.g. imgur, blocked in some countries) shows the channel
/// initial instead of an empty box forever. Logos are decoded at 92 px —
/// scrolling the list stays cheap.
class _LogoImage extends StatefulWidget {
  final String url;
  final Widget fallback;
  const _LogoImage({super.key, required this.url, required this.fallback});

  @override
  State<_LogoImage> createState() => _LogoImageState();
}

class _LogoImageState extends State<_LogoImage> {
  static final Map<String, Uint8List?> _cache = {};
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final cached = _cache[widget.url];
    if (cached != null) {
      _bytes = cached;
      return;
    }
    if (_cache.containsKey(widget.url)) {
      return;
    }
    final url = widget.url;
    unawaited(() async {
      Uint8List? bytes;
      try {
        final r = await http
            .get(Uri.parse(url), headers: {'User-Agent': 'Mozilla/5.0'}).timeout(const Duration(seconds: 6));
        if (r.statusCode == 200 &&
            r.bodyBytes.length > 64 &&
            !(r.headers['content-type'] ?? '').startsWith('text/')) {
          bytes = r.bodyBytes;
        }
      } catch (_) {}
      // 600 entries ≈ 5 MB worst case — comfortably above the channel count
      // (264) so a full scroll never wipes the cache and refetches every logo.
      if (bytes != null && _cache.length > 600) _cache.clear();
      _cache[url] = bytes;
      if (mounted) {
        setState(() {
          _bytes = bytes;
        });
      }
    }());
  }

  @override
  Widget build(BuildContext context) {
    final b = _bytes;
    Widget fallback() {
      final uri = Uri.tryParse(widget.url);
      if (uri?.host != 'wh736718.ispot.cc' || !uri!.path.startsWith('/logos/')) {
        return widget.fallback;
      }
      return Image.asset('public${uri.path}',
          cacheWidth: 92, fit: BoxFit.contain, errorBuilder: (_, __, ___) => widget.fallback);
    }

    if (b == null) return fallback();
    return Image.memory(
      b,
      cacheWidth: 92,
      filterQuality: FilterQuality.low,
      gaplessPlayback: true,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => fallback(),
    );
  }
}
