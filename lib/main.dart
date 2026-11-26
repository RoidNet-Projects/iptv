import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'channels.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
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
  int token = 0; // invalidates stale async work when the channel changes
  VideoPlayerController? video;
  WebViewController? web;
  bool showBanner = false, showList = false, failed = false;
  int listIndex = 0;
  String typed = '';
  Timer? bannerTimer, typeTimer;
  final focus = FocusNode();
  final scroll = ScrollController();
  static const rowH = 56.0;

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

  Future<void> _play(int n, int k) async {
    final my = ++token;
    index = (n + channels.length) % channels.length;
    SharedPreferences.getInstance().then((p) => p.setInt('last', index));
    _banner();
    final old = video;
    video = null;
    web = null;
    failed = false;
    setState(() {});
    await old?.dispose();
    final ch = channels[index];
    // Try every source in order; the viewer never knows which one plays.
    for (var s = k; s < ch.sources.length; s++) {
      if (my != token) return;
      final src = ch.sources[s];
      if (src.isYoutube) {
        final w = WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..loadRequest(Uri.parse('https://www.youtube.com/embed/live_stream?channel=${src.url}&autoplay=1'));
        if (my != token) return;
        setState(() => web = w);
        return;
      }
      final c = VideoPlayerController.networkUrl(Uri.parse(src.url), httpHeaders: {
        'User-Agent': 'Mozilla/5.0',
        if (src.referrer.isNotEmpty) 'Referer': src.referrer,
      });
      try {
        await c.initialize().timeout(const Duration(seconds: 12));
        if (my != token) {
          await c.dispose();
          return;
        }
        c.addListener(() {
          // Mid-stream failure: move on to the next source.
          if (c.value.hasError && my == token && video == c) _play(index, s + 1);
        });
        await c.play();
        setState(() => video = c);
        return;
      } catch (_) {
        await c.dispose();
      }
    }
    if (my == token) setState(() => failed = true);
  }

  void _banner() {
    showBanner = true;
    bannerTimer?.cancel();
    bannerTimer = Timer(const Duration(seconds: 4), () => setState(() => showBanner = false));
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

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (showList) {
      if (k == LogicalKeyboardKey.arrowUp) {
        listIndex = (listIndex - 1).clamp(0, channels.length - 1);
        setState(() {});
        _scrollTo();
      } else if (k == LogicalKeyboardKey.arrowDown) {
        listIndex = (listIndex + 1).clamp(0, channels.length - 1);
        setState(() {});
        _scrollTo();
      } else if (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter) {
        setState(() => showList = false);
        _play(listIndex, 0);
      } else if (k == LogicalKeyboardKey.goBack || k == LogicalKeyboardKey.escape ||
          k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight) {
        setState(() => showList = false);
      }
      return KeyEventResult.handled;
    }
    if (channels.isEmpty) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.channelUp || k == LogicalKeyboardKey.pageUp) {
      _play(index + 1, 0);
    } else if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.channelDown || k == LogicalKeyboardKey.pageDown) {
      _play(index - 1, 0);
    } else if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight ||
        k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter) {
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
    video?.dispose();
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ch = channels.isEmpty ? null : channels[index];
    return Focus(
      focusNode: focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(fit: StackFit.expand, children: [
          if (video != null) Center(child: AspectRatio(aspectRatio: video!.value.aspectRatio, child: VideoPlayer(video!))),
          // IgnorePointer so the remote keys stay with our own key handler.
          if (web != null) IgnorePointer(child: WebViewWidget(controller: web!)),
          if (failed) Center(child: Text(channels.isEmpty ? 'تعذر تحميل قائمة القنوات' : 'القناة لا تعمل الآن', style: const TextStyle(color: Colors.white, fontSize: 28))),
          if (showBanner && ch != null)
            Positioned(
              top: 24, left: 24, right: 24,
              child: Container(
                padding: const EdgeInsets.all(14),
                color: Colors.black54,
                child: Text('${index + 1}   ${ch.name}', textDirection: TextDirection.rtl, style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.bold)),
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
                    color: i == listIndex ? const Color(0xFF224466) : null,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    alignment: Alignment.centerRight,
                    child: Text('${i + 1}   ${channels[i].name}', textDirection: TextDirection.rtl, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 22)),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}
