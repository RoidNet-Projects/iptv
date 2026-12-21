import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:roidnet_tv/main.dart';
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
  void fail(int id) => streams[id]!.addError(PlatformException(code: 'network', message: 'lost'));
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
