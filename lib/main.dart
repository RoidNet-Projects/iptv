import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'channels.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(const MaterialApp(debugShowCheckedModeBanner: false, home: ZapperPage()));
}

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
  Player? player;
  VideoController? videoCtrl;
  WebViewController? web;
  bool showBanner = false, showList = false, failed = false;
  bool showExitHint = false;
  String? skipHint;
  int listIndex = 0;
  String typed = '';
  Timer? bannerTimer, typeTimer, exitTimer, skipTimer;
  final focus = FocusNode();
  final scroll = ScrollController();
  static const rowH = 56.0;
  static const maxAutoSkips = 5;

  @override
  void initState() {
    super.initState();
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

  /// Plays channel [n] starting at source [k].
  /// When [zapDir] is +1 or -1 (channel up/down), automatically skips dead channels
  /// up to [maxAutoSkips] times.
  Future<void> _play(int n, int k, {int zapDir = 0, int skipsLeft = 0}) async {
    final my = ++token;
    index = (n + channels.length) % channels.length;
    sourceIndex = k;
    SharedPreferences.getInstance().then((p) => p.setInt('last', index));
    _banner();

    // Dispose old player
    final oldPlayer = player;
    player = null;
    videoCtrl = null;
    web = null;
    failed = false;
    setState(() {});
    oldPlayer?.dispose();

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
        final w = WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setBackgroundColor(Colors.black)
          ..setUserAgent('Mozilla/5.0 (Linux; Android 11; TV) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36');
        final platform = w.platform;
        if (platform is AndroidWebViewController) {
          await platform.setMediaPlaybackRequiresUserGesture(false);
        }
        await w.loadRequest(
          Uri.parse(ytUrl),
          headers: const {'Referer': 'https://www.youtube.com/'},
        );
        if (my != token) return;
        setState(() => web = w);
        return;
      }

      // HLS / direct stream via media_kit (libmpv/ffmpeg)
      final p = Player();
      final vc = VideoController(p);
      try {
        final completer = Completer<bool>();
        // Listen for errors
        late StreamSubscription errSub;
        errSub = p.stream.error.listen((error) {
          if (!completer.isCompleted) completer.complete(false);
          errSub.cancel();
        });
        // Listen for first video frame or playing state
        late StreamSubscription playSub;
        playSub = p.stream.playing.listen((playing) {
          if (playing && !completer.isCompleted) {
            completer.complete(true);
            playSub.cancel();
            errSub.cancel();
          }
        });

        await p.open(
          Media(src.url, httpHeaders: {
            'User-Agent': 'Mozilla/5.0',
            if (src.referrer.isNotEmpty) 'Referer': src.referrer,
          }),
          play: true,
        );

        final ok = await completer.future.timeout(
          const Duration(seconds: 10),
          onTimeout: () => p.state.playing,
        );
        await errSub.cancel();
        await playSub.cancel();

        if (my != token) {
          p.dispose();
          return;
        }

        if (ok || p.state.playing) {
          // Listen for mid-stream failure
          p.stream.error.listen((error) {
            if (my == token && player == p) {
              _play(index, s + 1, zapDir: zapDir, skipsLeft: skipsLeft);
            }
          });
          setState(() {
            player = p;
            videoCtrl = vc;
          });
          return;
        } else {
          p.dispose();
        }
      } catch (_) {
        p.dispose();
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
    player?.dispose();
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
            if (videoCtrl != null) Video(controller: videoCtrl!, fill: Colors.black),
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
            if (showList)
              Align(
                alignment: Alignment.centerRight,
                child: Container(
                  width: 420,
                  color: const Color(0xEE111111),
                  child: ListView.builder(
                    controller: scroll,
                    itemExtent: rowH,
                    itemCount: channels.length,
                    itemBuilder: (_, i) => Container(
                      color: i == listIndex
                          ? const Color(0xFF224466)
                          : (i == index ? const Color(0xFF1A2A3A) : null),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      alignment: Alignment.centerRight,
                      child: Text(
                        '${i + 1}   ${channels[i].name}',
                        textDirection: TextDirection.rtl,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 22),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
