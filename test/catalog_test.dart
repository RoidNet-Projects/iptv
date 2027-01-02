import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:roidnet_tv/catalog.dart';
import 'package:roidnet_tv/channels.dart';
import 'package:roidnet_tv/main.dart';

void main() {
  test('published and fallback lists have the same unique category runs', () {
    final body = File('assets/channels.json').readAsStringSync();
    expect(body, File('public/channels.json').readAsStringSync());
    final list = parseChannels(body)!;
    expect(list.length, jsonDecode(body).length);
    final cats = list.map((c) => c.cat).toList();
    expect(cats.first, syrian);
    expect(list.singleWhere((c) => c.name == 'Alalam News Channel Syria').cat, 'قنوات إخبارية');
    expect(list.skip(6).take(3).map((c) => c.name),
        ['Prime', 'Maraya', 'باب الحارة (شاهد الشام)']);
    expect(cats.toSet().expand((cat) => cats.where((c) => c == cat)), cats);
  });

  test('Prime is number seven immediately before Maraya even after refresh', () {
    final raw = jsonDecode(File('assets/channels.json').readAsStringSync()) as List;
    final first = organize(raw);
    expect(first.skip(5).take(4).map((c) => c['name']), [
      'Lana TV', 'Prime', 'Maraya', 'باب الحارة (شاهد الشام)'
    ]);
    expect(first.where((c) => c['name'] == 'Prime'), hasLength(1));
    expect(organize(first), first);
    final prime = raw.removeAt(raw.indexWhere((c) => c['name'] == 'Prime'));
    expect(first[6]['cat'], syrian);
    expect(first[7]['cat'], shahid);
    expect(organize([<String, dynamic>{...prime, 'cat': syrian}, ...raw]).first['name'], 'Prime');
    final withoutPrime = organize(raw);
    expect(withoutPrime.where((c) => c['name'] == 'Prime'), isEmpty);
    expect(first.where((c) => c['name'] != 'Prime'), withoutPrime);
  });

  test('Lana opens direct HLS first without duplicating or losing its master', () {
    const master = 'https://cdn.streamlane.tv/hls/ltv/master.m3u8';
    const direct = 'https://cdn.streamlane.tv/hls/ltv/1_0/index.m3u8';
    for (final links in [[master], [master, direct], [direct, master]]) {
      final result = organize([{
        'name': 'Lana TV',
        'sources': [for (final link in links) {'url':link, 'ref':'https://test.tv'}],
      }]);
      final sources = result.single['sources'] as List;
      expect(sources.map((s) => s['url']), [direct, master]);
      expect(sources.every((s) => s['ref'] == 'https://test.tv'), isTrue);
      expect(organize(result), result);
    }
  });

  test('online aliases share a row and preserve distinct sources and audio', () {
    final raw = [
      for (final pair in [
        ('Al-Souriya TV', 1),
        ('Alsuria | السورية', 2),
        ('Syria TV', 3),
        ('Bab Al Hara', 4),
        ('Shahid Alsham | شاهد الشام', 5),
        ('Bab Al Hara', 4)
      ])
        {
          'name': pair.$1,
          'sources': [
            {'url': 'https://test.tv/${pair.$2}', if (pair.$2 == 2) 'mpv': true}
          ]
        }
    ];
    final merged = organize(raw);
    expect(organize(merged), merged);
    final list = parseChannels(jsonEncode(raw))!;
    expect(list.length, 3);
    expect(list.first.sources.length, 2);
    expect(list.first.sources.last.mpv, isTrue);
    expect(list[1].sources.length, 2);
    expect(list.last.name, 'Syria TV');
  });

  test('old online delay migrates without changing other mpv streams', () {
    final list = parseChannels(jsonEncode([
      for (final name in ['Alikhbaria Syria', 'Other', 'Third'])
        {
          'name': name,
          'sources': [
            {
              'url': 'https://test.tv/$name',
              'mpv': true,
              if (name != 'Third') 'audio_delay_seconds': name == 'Other' ? 0.75 : 2
            }
          ]
        }
    ]))!;
    expect(list.map((c) => c.sources.single.audioDelaySeconds), [3.3, 0.75, null]);
    expect(list.every((c) => c.sources.single.mpv), isTrue);
  });

  test('news upgrades 2.3s once and respects future manual tuning', () {
    for (final delay in [2.3, 3.3, 3.7]) {
      final input = [
        {
          'name': 'Alikhbaria Syria',
          'sources': [
            {'url': 'https://test.tv/live', 'audio_delay_seconds': delay}
          ]
        }
      ];
      final stream = organize(organize(input)).single['sources'].single;
      expect(stream['audio_delay_seconds'], delay == 2.3 ? 3.3 : delay);
    }
  });

  test('replacement streams survive stale links and duplicates', () {
    final list = parseChannels(jsonEncode([
      for (final name in ['24 TV', 'Backup'])
        {
          'name': name,
          'sources': [
            {'url': 'http://turkmedya-live.ercdn.net/tv24/tv24.m3u8'},
            {'url': 'https://test.tv/new'}
          ]
        }
    ]))!;
    expect(list.single.sources.single.url, 'https://test.tv/new');
  });

  testWidgets('remote skips headers, opens folded categories and clamps ends', (tester) async {
    SharedPreferences.setMockInitialValues({
      'cache': jsonEncode([
        for (int i = 0; i < 16; i++)
          {
            'name': 'Channel $i',
            'cat': i < 4 ? syrian : shahid,
            'sources': [
              {'url': 'https://test.tv/$i'}
            ]
          }
      ])
    });
    await tester.pumpWidget(const MaterialApp(home: ZapperPage()));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    final dynamic state = tester.state(find.byType(ZapperPage));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    for (final pair in [
      (LogicalKeyboardKey.arrowRight, 10),
      (LogicalKeyboardKey.arrowRight, 15),
      (LogicalKeyboardKey.arrowLeft, 5),
      (LogicalKeyboardKey.arrowLeft, 0)
    ]) {
      await tester.sendKeyEvent(pair.$1);
      await tester.pumpAndSettle();
      expect(state.rows[state.listIndex], pair.$2);
      expect(state.index, 0);
      expect(find.text('Channel ${pair.$2}').hitTestable(), findsOneWidget);
    }
  });
}
