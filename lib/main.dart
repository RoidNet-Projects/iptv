import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'audioprobe.dart';
import 'channels.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(const MaterialApp(debugShowCheckedModeBanner: false, home: ZapperPage()));
}

/// Two players, one screen:
/// - `video_player` (ExoPlayer): fast, hardware-decoded — the default for
///   every source whose audio it can decode (AAC/MP3: ~97% of the list).
/// - `media_kit` (libmpv/ffmpeg): one shared instance, small buffer, for the
///   rare sources with audio ExoPlayer silently drops (MP2/AC-3/DTS) and for
///   anything flagged `"mpv": true` in the channel list. This is what brought
///   sound to Alikhbaria Syria in the first attempt — now without the cost of
///   re-creating a player per zap (which was what made everything slow).
class ZapperPage extends StatefulWidget {
  const ZapperPage({super.key});
  @override
  State<ZapperPage> createState() => _ZapperPageState();
}

class _ZapperPageState extends State<ZapperPage> {
  List<Channel> channels = [];
  int index = 0;
  int sourceIndex = 0;
  int token = 0; // Invalidates stale async work when the channel changes
  VideoPlayerController? video;
  WebViewController? web;
  bool useMpv = false;
  bool failed = false;
  bool showBanner = false, showList = false;
  bool showExitHint = false;
  String? skipHint;
  int listIndex = 0;
  String typed = '';
  Timer? bannerTimer, typeTimer, exitTimer, skipTimer;
  final focus = FocusNode();
  final scroll = ScrollController();
  static const rowH = 68.0;
  static const maxAutoSkips = 5;

  // Shared media_kit player — created once, reused for every mpv source.
  Player? mpv;
  VideoController? mpvCtrl;
  StreamSubscription? mpvErrSub;
  bool mpvWarming = false;

  @override
  void initState() {
    super.initState();
    unawaited(_ensureMpv()); // prewarm in the background: first zap is instant
    _start();
  }

  Future<void> _start() async {
    final prefs = await SharedPreferences.getInstance();
    channels = await loadChannels();
    if (channels.isEmpty) {
      setState(() => failed = true);
      return;
    }
    await _play((prefs.getInt('last') ?? 0).clamp(0, channels.length - 1), 0);
  }

  /// Creates the shared media_kit player lazily (once) and returns it.
  Future<Player> _ensureMpv() async {
    final existing = mpv;
    if (existing != null) return existing;
    while (mpvWarming) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    final again = mpv;
    if (again != null) return again;
    mpvWarming = true;
    try {
      final p = Player(
        // 8 MB instead of media_kit's 32 MB default: a weak TV box starts
        // playback far sooner and does not stutter while the buffer fills.
        configuration: PlayerConfiguration(bufferSize: 8 * 1024 * 1024),
      );
      mpvCtrl = VideoController(p);
      mpv = p;
      return p;
    } finally {
      mpvWarming = false;
    }
  }

  /// Plays channel [n] starting at source [k].
  /// When [zapDir] is +1 or -1 (channel up/down), automatically skips dead channels
  /// up to [maxAutoSkips] times. [mpvOverride] forces media_kit for source [k]
  /// (used after the audio probe detects an undecodable audio codec).
  Future<void> _play(int n, int k, {int zapDir = 0, int skipsLeft = 0, bool mpvOverride = false}) async {
    final my = ++token;
    index = (n + channels.length) % channels.length;
    sourceIndex = k;
    SharedPreferences.getInstance().then((p) => p.setInt('last', index));
    _banner();

    final old = video;
    video = null;
    web = null;
    useMpv = false;
    failed = false;
    setState(() {});
    mpvErrSub?.cancel();
    mpvErrSub = null;
    unawaited(mpv?.stop()); // free the shared player's buffers while idle
    await old?.dispose();

    final ch = channels[index];
    // Try every source in order; the viewer never knows which one plays.
    for (var s = k; s < ch.sources.length; s++) {
      if (my != token) return;
      sourceIndex = s;
      final src = ch.sources[s];
      if (src.isYoutube) {
        final ytUrl = src.url.startsWith('UC')
            ? 'https://www.youtube.com/embed/live_stream?channel=${src.url}&autoplay=1&playsinline=1'
            : 'https://www.youtube.com/embed/${src.url}?autoplay=1&playsinline=1';
        // No custom user-agent: an old TV WebView advertising a new Chrome gets
        // YouTube's modern player JS, which the old engine cannot run —
        // the honest engine version gets a compatible player.
        final w = WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setBackgroundColor(Colors.black)
          ..setNavigationDelegate(NavigationDelegate(
            onWebResourceError: (e) {
              if (e.isForMainFrame == true && mounted && my == token) {
                setState(() => failed = true);
              }
            },
          ));
        final platform = w.platform;
        if (platform is AndroidWebViewController) {
          await platform.setMediaPlaybackRequiresUserGesture(false);
          await platform.setTextZoom(100); // TV boxes ship odd system font scales
        }
        await w.loadRequest(
          Uri.parse(ytUrl),
          headers: const {'Referer': 'https://www.youtube.com/'},
        );
        if (my != token) return;
        setState(() => web = w);
        return;
      }

      if (src.mpv || (mpvOverride && s == k)) {
        if (await _tryMpv(src, my, s, zapDir: zapDir, skipsLeft: skipsLeft)) return;
        continue;
      }

      final c = VideoPlayerController.networkUrl(Uri.parse(src.url), httpHeaders: {
        'User-Agent': 'Mozilla/5.0',
        if (src.referrer.isNotEmpty) 'Referer': src.referrer,
      });
      try {
        await c.initialize().timeout(const Duration(seconds: 7));
        if (my != token) {
          await c.dispose();
          return;
        }
        c.addListener(() {
          // Mid-stream failure: move on to the next source.
          if (c.value.hasError && my == token && video == c) {
            _play(index, s + 1, zapDir: zapDir, skipsLeft: skipsLeft);
          }
        });
        await c.play();
        setState(() => video = c);
        // In the background: check the audio codec. ExoPlayer silently drops
        // audio it cannot decode (e.g. MP2) — if that's the case, restart this
        // source through media_kit. Result is cached, so this costs nothing
        // after the first time.
        _probeAudio(src, my);
        return;
      } catch (_) {
        await c.dispose();
      }
    }
    if (my != token) return;
    if (zapDir != 0 && skipsLeft > 0) {
      _showSkipHint('تخطي: ${ch.name}');
      await _play(index + zapDir, 0, zapDir: zapDir, skipsLeft: skipsLeft - 1);
      return;
    }
    setState(() => failed = true);
  }

  /// Opens [src] in the shared media_kit player. Returns true on success.
  Future<bool> _tryMpv(Source src, int my, int s, {int zapDir = 0, int skipsLeft = 0}) async {
    try {
      final p = await _ensureMpv();
      if (my != token) return false;
      final done = Completer<bool>();
      late final StreamSubscription ps, es;
      ps = p.stream.playing.listen((v) {
        if (v && !done.isCompleted) done.complete(true);
      });
      es = p.stream.error.listen((_) {
        if (!done.isCompleted) done.complete(false);
      });
      await p.open(
        Media(src.url, httpHeaders: {
          'User-Agent': 'Mozilla/5.0',
          if (src.referrer.isNotEmpty) 'Referer': src.referrer,
        }),
        play: true,
      );
      var ok = false;
      try {
        ok = await done.future.timeout(
          const Duration(seconds: 9),
          onTimeout: () => p.state.playing,
        );
      } catch (_) {}
      await ps.cancel();
      await es.cancel();
      if (my != token) return false;
      if (ok) {
        mpvErrSub?.cancel();
        mpvErrSub = p.stream.error.listen((_) {
          // Mid-stream failure: move on to the next source.
          if (my == token && useMpv) {
            _play(index, s + 1, zapDir: zapDir, skipsLeft: skipsLeft);
          }
        });
        setState(() => useMpv = true);
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  void _probeAudio(Source src, int my) {
    unawaited(() async {
      try {
        final need = await AudioProbe.needsMpv(src.url, referrer: src.referrer);
        if (need && my == token && video != null && !useMpv) {
          _play(index, sourceIndex, mpvOverride: true);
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
    listIndex = index;
    setState(() => showList = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollTo());
  }

  void _scrollTo() {
    if (!scroll.hasClients) return;
    final t = (listIndex * rowH - 200).clamp(0.0, scroll.position.maxScrollExtent);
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
      k == LogicalKeyboardKey.select ||
      k == LogicalKeyboardKey.enter ||
      k == LogicalKeyboardKey.numpadEnter;

  bool _isBackKey(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.goBack || k == LogicalKeyboardKey.escape;

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (_isBackKey(k)) {
      _handleBack();
      return KeyEventResult.handled;
    }
    if (showList) {
      if (k == LogicalKeyboardKey.arrowUp) {
        listIndex = (listIndex - 1).clamp(0, channels.length - 1);
        setState(() {});
        _scrollTo();
      } else if (k == LogicalKeyboardKey.arrowDown) {
        listIndex = (listIndex + 1).clamp(0, channels.length - 1);
        setState(() {});
        _scrollTo();
      } else if (_isSelectKey(k)) {
        // Keep the channel list open after selecting a channel; close only with Exit/Back.
        _play(listIndex, 0);
      }
      return KeyEventResult.handled;
    }
    if (channels.isEmpty) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.channelUp || k == LogicalKeyboardKey.pageUp) {
      _play(index + 1, 0, zapDir: 1, skipsLeft: maxAutoSkips);
    } else if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.channelDown || k == LogicalKeyboardKey.pageDown) {
      _play(index - 1, 0, zapDir: -1, skipsLeft: maxAutoSkips);
    } else if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.arrowLeft) {
      final srcs = channels[index].sources;
      if (srcs.length > 1) {
        final step = k == LogicalKeyboardKey.arrowRight ? 1 : -1;
        final next = (sourceIndex + step + srcs.length) % srcs.length;
        _play(index, next);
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
    bannerTimer?.cancel();
    typeTimer?.cancel();
    exitTimer?.cancel();
    skipTimer?.cancel();
    video?.dispose();
    mpvErrSub?.cancel();
    mpv?.dispose();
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
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(fit: StackFit.expand, children: [
            if (useMpv && mpvCtrl != null) Center(child: Video(controller: mpvCtrl!)),
            if (video != null) Center(child: AspectRatio(aspectRatio: video!.value.aspectRatio, child: VideoPlayer(video!))),
            // IgnorePointer so the remote keys stay with our own key handler.
            if (web != null) IgnorePointer(child: WebViewWidget(controller: web!)),
            if (failed)
              Center(
                child: Text(
                  channels.isEmpty ? 'تعذر تحميل قائمة القنوات' : 'القناة لا تعمل الآن',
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
                        ? '${index + 1}   ${ch.name}   (مصدر ${sourceIndex + 1}/${ch.sources.length} - ${ch.sources[sourceIndex].isYoutube ? "YouTube" : "HLS"})'
                        : '${index + 1}   ${ch.name}',
                    textDirection: TextDirection.rtl,
                    style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.bold),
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
            if (typed.isNotEmpty) Positioned(top: 24, right: 24, child: Text(typed, style: const TextStyle(color: Colors.white, fontSize: 56))),
            if (showList) _channelListPanel(),
          ]),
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
      width: 506,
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
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    const Text(
                      'القنوات',
                      style: TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${channels.length} قناة  •  OK للتشغيل  •  رجوع للإغلاق',
                      style: const TextStyle(color: Color(0xFF8FA0B4), fontSize: 13),
                    ),
                  ]),
                ),
                const Icon(Icons.close, color: Color(0xFF8FA0B4), size: 24),
              ]),
            ),
            const Divider(color: Color(0x14FFFFFF), height: 1, indent: 16, endIndent: 16),
            Expanded(
              child: ListView.builder(
                controller: scroll,
                itemExtent: rowH,
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: channels.length,
                itemBuilder: (_, i) => _listRow(i),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _listRow(int i) {
    final ch = channels[i];
    final selected = i == listIndex; // cursor
    final playing = i == index; // channel currently on screen
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      height: rowH - 8,
      decoration: BoxDecoration(
        color: selected
            ? const Color(0xFF2E5E9E)
            : (playing ? const Color(0xFF1C2E42) : null),
        borderRadius: BorderRadius.circular(13),
        border: selected ? Border.all(color: const Color(0xFF6FA8FF)) : null,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(textDirection: TextDirection.rtl, children: [
        SizedBox(
          width: 46,
          child: Text(
            '${i + 1}',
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                ch.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected ? Colors.white : const Color(0xFFE8EDF4),
                  fontSize: selected ? 22 : 20,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              Text(
                ch.group,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFF8FA0B4), fontSize: 12.5),
              ),
            ],
          ),
        ),
        if (playing)
          const Padding(
            padding: EdgeInsets.only(left: 4, right: 10),
            child: Icon(Icons.play_circle_fill, color: Color(0xFFFFB300), size: 22),
          ),
      ]),
    );
  }

  Widget _logo(Channel ch) {
    final Widget fallback = Center(
      child: Text(
        ch.name.isNotEmpty ? ch.name.substring(0, 1) : '?',
        style: const TextStyle(color: Color(0xFFBFD3EC), fontSize: 20, fontWeight: FontWeight.w700),
      ),
    );
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        color: const Color(0x26FFFFFF),
        borderRadius: BorderRadius.circular(10),
      ),
      clipBehavior: Clip.antiAlias,
      child: ch.logo.isEmpty
          ? fallback
          : Image.network(
              ch.logo,
              cacheWidth: 92, // decode small: logos are cheap to scroll
              filterQuality: FilterQuality.low,
              gaplessPlayback: true,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => fallback,
            ),
    );
  }
}
