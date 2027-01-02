import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:roidnet_tv/main.dart';
import 'package:roidnet_tv/recovery.dart';
import 'package:roidnet_tv/channels.dart';

class Backend extends VideoPlayerPlatform {
  final urls = <String>[];
  final streams = <int, StreamController<VideoEvent>>{};
  final broken = <String>{};
  final pending = <String>{};
  @override
  Future<void> init() async {}
  @override
  Future<int> createWithOptions(VideoCreationOptions options) async {
    final path = Uri.parse(options.dataSource.uri!).path;
    urls.add(path);
    final id = urls.length;
    streams[id] = StreamController<VideoEvent>(onCancel: () async {});
    if (broken.contains(path)) {
      fail(id);
    } else if (!pending.contains(path)) {
      start(id);
    }
    return id;
  }

  void start(int id) => streams[id]!.add(VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(hours: 1),
      size: const Size(1280, 720)));
  String failureMessage = 'lost';
  void fail(int id) => streams[id]!.addError(PlatformException(code: 'network', message: failureMessage));
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => streams[playerId]!.stream;
  @override
  Future<void> dispose(int playerId) async {
    unawaited(streams.remove(playerId)?.close());
  }

  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox();
}

void main() {
  late Backend b;
  late VideoPlayerPlatform original;
  setUp(() {
    original = VideoPlayerPlatform.instance;
    b = Backend();
    VideoPlayerPlatform.instance = b;
    SharedPreferences.setMockInitialValues({
      'cache': jsonEncode([
        for (final n in ['A', 'B', 'C', 'D'])
          {
            'name': n,
            'sources': [
              {'url': 'https://test.tv/$n'},
              if (n == 'B') {'url': 'https://test.tv/B2'}
            ]
          }
      ])
    });
  });
  tearDown(() {
    VideoPlayerPlatform.instance = original;
  });
  Future<void> open(WidgetTester t) async {
    await t.pumpWidget(const MaterialApp(home: ZapperPage()));
    await t.pump();
    await t.pump();
  }

  Future<void> up(WidgetTester t) async {
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pump();
    await t.pump();
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
    expect(b.streams, isEmpty);
  }

  Future<void> withAlternate(WidgetTester t, Future<bool> Function(Source) openAlternate) async {
    await t.pumpWidget(MaterialApp(home: ZapperPage(recoveryPlayer: openAlternate)));
    await t.pump();
    await t.pump();
  }

  test('do not retry known certificate, offline or refused requests', () {
    for (final s in ['SSLHandshakeException', 'CertPathValidatorException',
      'UnknownHostException', 'Response code: 403', 'HTTP 404', 'response code: 503']) {
      expect(canRecover(classifyTuneFailure(Exception(s))), isFalse, reason: s);
    }
    expect(canRecover(classifyTuneFailure(TimeoutException('no frame'))), isTrue);
    expect(canRecover(classifyTuneFailure(Exception('MediaCodecVideoRenderer'))), isTrue);
  });

  testWidgets('no alternate player on working streams or a working second URL', (t) async {
    var calls = 0;
    b.broken.add('/B');
    await withAlternate(t, (_) async {calls++; return false;});
    await up(t);
    await up(t);
    expect(b.urls, ['/A','/B','/B2','/C']);
    expect(calls, 0);
    await close(t);
  });

  testWidgets('one fallback only after all sources fail, before one skip', (t) async {
    final calls = <String>[];
    b.broken.addAll(['/B', '/B2']);
    await withAlternate(t, (s) async {calls.add(s.url); return false;});
    await up(t);
    expect(calls, ['https://test.tv/B2']);
    expect(b.urls, ['/A','/B','/B2','/C']);
    await close(t);
  });

  testWidgets('slow decoder timeout uses alternate without leaving station', (t) async {
    final calls = <String>[];
    b.pending.add('/C');
    await withAlternate(t, (s) async {calls.add(s.url); return true;});
    await up(t);
    await up(t);
    await t.pump(const Duration(seconds: 15));
    await t.pump();
    expect(calls, ['https://test.tv/C']);
    expect(b.urls, ['/A','/B','/C']);
    await close(t);
  });

  testWidgets('remember a stable fallback across launches, forget it on failure', (t) async {
    b.broken.addAll(['/B','/B2']);
    final calls = <String>[];
    await withAlternate(t, (s) async {calls.add(s.url); return true;});
    await up(t);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('mpv.v1.B'), isFalse);
    await t.pump(const Duration(seconds: 4));
    expect(prefs.getString('mpv.v1.B'), 'https://test.tv/B2');
    await close(t);
    b.broken.clear();
    await withAlternate(t, (s) async {calls.add(s.url); return false;});
    expect(calls, ['https://test.tv/B2','https://test.tv/B2']);
    expect(b.urls, ['/A','/B','/B2','/B']);
    expect(prefs.containsKey('mpv.v1.B'), isFalse);
    await close(t);
  });

  testWidgets('a late fallback result never skips or saves after a zap', (t) async {
    final result = Completer<bool>();
    b.broken.addAll(['/B','/B2']);
    await withAlternate(t, (_) => result.future);
    await up(t);
    await up(t);
    result.complete(true);
    await t.pump(const Duration(seconds: 5));
    expect(b.urls, ['/A','/B','/B2','/C']);
    expect((await SharedPreferences.getInstance()).containsKey('mpv.v1.B'), isFalse);
    await close(t);
  });

  testWidgets('a saved alternate never overrides manual source selection', (t) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('mpv.v1.B','https://test.tv/B2');
    await withAlternate(t, (_) async => true);
    await up(t);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pump();
    expect(b.urls, ['/A','/B']);
    await close(t);
  });

  testWidgets('new fallback cannot take over Alikhbaria', (t) async {
    SharedPreferences.setMockInitialValues({'cache':jsonEncode([
      {'name':'Alikhbaria Syria','sources':[{'url':'https://test.tv/A'}]}
    ]),'mpv.v1.Alikhbaria Syria':'https://test.tv/A'});
    b.broken.add('/A');
    var calls = 0;
    await withAlternate(t, (_) async {calls++; return false;});
    await t.pump(const Duration(seconds: 3));
    expect(calls,0);
    expect(b.urls, ['/A','/A']);
    await close(t);
  });
  testWidgets('certificate failures explain the error without exposing the URL', (t) async {
    b.failureMessage = 'SSLHandshakeException https://example.org/private';
    b.broken.add('/A');
    await open(t);
    expect(find.text('تعذّر التحقق من شهادة البث'), findsOneWidget);
    expect(find.textContaining('example.org'), findsNothing);
    await up(t);
    expect(find.text('تعذّر التحقق من شهادة البث'), findsNothing);
    await close(t);
  });
  test('corrupt cache falls back to bundled channels', () async {
    SharedPreferences.setMockInitialValues({'cache': 'bad'});
    expect((await loadChannels()).first.name, 'Alikhbaria Syria');
  });
  testWidgets('cached startup does not wait on remote list', (t) async {
    await open(t);
    expect(b.urls, ['/A']);
    await close(t);
  });
  testWidgets('slow first tune survives the old timeout', (t) async {
    b.pending.add('/A');
    await open(t);
    await t.pump(const Duration(seconds: 19));
    b.start(1);
    await t.pump();
    expect(b.urls, ['/A']);
    expect(b.streams.keys, [1]);
    await close(t);
  });
  testWidgets('remote number 7 selects Prime and up selects Maraya from cached catalog', (t) async {
    final body = (await t.runAsync(() => rootBundle.loadString('assets/channels.json')))!;
    SharedPreferences.setMockInitialValues({'cache': body, 'lastName': 'Lana TV'});
    await open(t);
    expect(b.urls.single, '/hls/ltv/1_0/index.m3u8');
    await t.sendKeyEvent(LogicalKeyboardKey.digit7);
    await t.pump(const Duration(milliseconds: 1600));
    await t.pump();
    expect(b.urls.last, '/prime/prime.m3u8');
    final dynamic state = t.state(find.byType(ZapperPage));
    expect(state.index, 6);
    await up(t);
    expect(state.index, 7);
    expect(state.channels[7].name, 'Maraya');
    await up(t);
    expect(state.channels[8].name, 'باب الحارة (شاهد الشام)');
    await close(t);
  });

  Future<void> tuneSouriya(WidgetTester t) async {
    final list = jsonDecode((await t.runAsync(() => rootBundle.loadString('assets/channels.json')))!) as List;
    final station = list.singleWhere((c) => c['name'] == 'Al-Souriya TV');
    SharedPreferences.setMockInitialValues({'cache': jsonEncode([
      station,
      {'name': 'Other', 'sources': [{'url': 'https://test.tv/Other'}]}
    ]), 'lastName': 'Other'});
    await open(t);
    for (final s in station['sources']) {
      b.pending.add(Uri.parse(s['url']).path);
    }
    await up(t);
  }

  testWidgets('Souriya can initialize at 19 seconds after zapping', (t) async {
    await tuneSouriya(t);
    await t.pump(const Duration(seconds: 19));
    expect(b.streams.keys, [2]);
    b.start(2);
    await t.pump();
    await t.pump(const Duration(seconds: 10));
    expect(b.urls.length, 2);
    await close(t);
  });
  testWidgets('Souriya timeout advances to its second feed', (t) async {
    await tuneSouriya(t);
    await t.pump(const Duration(seconds: 25));
    await t.pump();
    expect(b.streams.keys, [3]);
    expect(b.urls.last, contains('/v1/master/'));
    await t.pump(const Duration(seconds: 19));
    b.start(3);
    await t.pump();
    expect(b.urls.length, 3);
    await close(t);
  });
  testWidgets('changing channel cancels a slow Souriya tune', (t) async {
    await tuneSouriya(t);
    await up(t);
    await t.pump(const Duration(seconds: 26));
    expect(b.urls.last, '/Other');
    expect(b.streams.keys, [3]);
    await close(t);
  });
  testWidgets('all alternatives before one skip and never a second skip', (t) async {
    b.broken.addAll(['/B', '/B2', '/C']);
    await open(t);
    await up(t);
    expect(b.urls, ['/A', '/B', '/B2', '/C']);
    await close(t);
  });
  testWidgets('temporary interruption stays on selected channel and stops retrying', (t) async {
    await open(t);
    await up(t);
    for (int id = 2; id <= 5; id++) {
      b.fail(id);
      await t.pump();
      await t.pump();
    }
    expect(b.urls, ['/A', '/B', '/B2', '/B', '/B2']);
    await close(t);
  });
  testWidgets('rapid zap disposes pending decoder and keeps latest selection', (t) async {
    b.pending.add('/B');
    await open(t);
    await up(t);
    await up(t);
    await t.pump(const Duration(seconds: 27));
    expect(b.urls, ['/A', '/B', '/C']);
    expect(b.streams.keys, [3]);
    await close(t);
  });
  testWidgets('manual source switch stays on same channel', (t) async {
    await open(t);
    await up(t);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pump();
    expect(b.urls, ['/A', '/B', '/B2', '/B']);
    await close(t);
  });
  testWidgets('touch swipe zaps once and tap opens list', (t) async {
    await open(t);
    await t.fling(find.byType(Scaffold), const Offset(0, -150), 900);
    await t.pump();
    expect(b.urls, ['/A', '/B']);
    await t.tapAt(const Offset(80, 200));
    await t.pump();
    expect(find.text('القنوات'), findsOneWidget);
    await close(t);
  });

  testWidgets('cold network failure retries once on the same station', (t) async {
    b.broken.add('/A');
    await open(t);
    await t.pump(const Duration(seconds: 3));
    await t.pump(const Duration(seconds: 5));
    expect(b.urls, ['/A', '/A']);
    await close(t);
  });
  testWidgets('manual selection cancels cold-start retry', (t) async {
    b.broken.add('/A');
    await open(t);
    await up(t);
    await t.pump(const Duration(seconds: 3));
    expect(b.urls, ['/A', '/B']);
    await close(t);
  });
  testWidgets('key repeat cannot accidentally skip channels during tuning', (t) async {
    await open(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowUp);
    await t.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
    await t.pump();
    expect(b.urls, ['/A', '/B']);
    await close(t);
  });
  testWidgets('partial source failure does not skip a playable station', (t) async {
    b.broken.add('/B');
    await open(t);
    await up(t);
    expect(b.urls, ['/A', '/B', '/B2']);
    expect(b.streams.keys, [3]);
    await close(t);
  });
  testWidgets('rapid switching keeps only the last decoder alive', (t) async {
    await open(t);
    for (var i = 0; i < 40; i++) {
      await up(t);
    }
    expect(b.streams.length, 1);
    expect(b.urls.last, '/A');
    await close(t);
  });
  test('legacy HLS masters get direct variants without losing audio settings', () {
    final list = parseChannels(jsonEncode([
      {
        'name': 'Alikhbaria Syria',
        'sources': [
          {'url': 'http://185.9.2.18/chid_423/index.m3u8'}
        ]
      },
      {
        'name': 'Althania (السورية 2)',
        'sources': [
          {'url': 'http://live.kwikmotion.com/syriatv02live/syriatv02.smil/playlist.m3u8'}
        ]
      }
    ]))!;
    expect(list.first.sources.length, 2);
    expect(list.first.sources.every((s) => s.mpv && s.audioDelaySeconds == 3.3), isTrue);
    expect(list.last.sources.first.url, contains('720p'));
    expect(list.last.sources.last.url, endsWith('playlist.m3u8'));
  });
}
