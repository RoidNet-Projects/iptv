import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:roidnet_tv/channels.dart';
import 'package:roidnet_tv/main.dart';

const syrian = 'قنوات سورية';
const shahid = 'شاهد';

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

  test('published catalog mirrors every row, source and category in file order', () {
    final body = File('public/channels.json').readAsStringSync();
    final raw = jsonDecode(body) as List;
    final list = parseChannels(body)!;
    expect(list, hasLength(381));
    expect(list.expand((c) => c.sources), hasLength(445));
    expect(list.map((c) => c.name).toSet(), hasLength(list.length));
    for (var i = 0; i < raw.length; i++) {
      expect(list[i].name, raw[i]['name']);
      expect(list[i].cat, raw[i]['cat']);
      expect(list[i].logo, raw[i]['logo']);
      expect(list[i].sources.map((s) => s.url), (raw[i]['sources'] as List).map((s) => s['url']));
    }
    expect(list[5].sources.map((s) => Uri.parse(s.url).path),
        ['/hls/ltv/1_0/index.m3u8', '/hls/ltv/master.m3u8']);
    expect(list[6].cat, syrian);
    expect(list[7].cat, shahid);
  });

  test('publisher can move, rename, recategorize and remove any station', () {
    final raw = jsonDecode(File('assets/channels.json').readAsStringSync()) as List;
    final changed = [raw[7], raw[0], raw[6], raw[5], raw[8]];
    changed[0]['cat'] = 'تجربة';
    changed[1]['cat'] = '';
    changed[2]['cat'] = 'قنوات رياضية';
    changed[3]['cat'] = 'تجربة';
    changed[4]['name'] = 'Bab Al Hara';
    final list = parseChannels(jsonEncode(changed))!;
    expect(list.map((c) => c.name), ['Maraya','Alikhbaria Syria','Prime','Lana TV','Bab Al Hara']);
    expect(list.map((c) => c.cat), ['تجربة', '', 'قنوات رياضية', 'تجربة', shahid]);
    expect(parseChannels(jsonEncode(changed.take(2).toList())), hasLength(2));
  });

  test('no implicit alias merges, retired URL bans or injected variants', () {
    const links = ['https://cdn.streamlane.tv/hls/ltv/master.m3u8',
      'http://turkmedya-live.ercdn.net/tv24/tv24.m3u8'];
    final raw = [
      for (final n in ['Lana TV','السورية','Al-Souriya TV','Radio FM','Shahid Movies'])
        {'name': n,'cat':'اختبار','sources':[for(final u in links) {'url':u}]}
    ];
    final list = parseChannels(jsonEncode(raw))!;
    expect(list.map((c) => c.name), raw.map((c) => c['name']));
    for (final c in list) {
      expect(c.cat,'اختبار');
      expect(c.sources.map((s) => s.url),links);
    }
  });

  test('invalid responses do not replace the cache', () {
    for (final body in ['bad','[]','{}','[null]', '[{"name":"x","sources":[{"url":"file:///tmp"}]}]']) {
      expect(parseChannels(body), isNull);
    }
  });

  test('metadata changes preserve decoder, source edits restart it', () {
    Channel station(String cat, String url, {double? delay}) =>
        Channel('TV', '', '', [Source(url,'',audioDelaySeconds:delay)], cat:cat);
    expect(samePlayback(station('A','a'),station('B','a')),isTrue);
    expect(samePlayback(station('A','a'),station('A','b')),isFalse);
    expect(samePlayback(station('A','a'),station('A','a',delay:1)),isFalse);
  });

  test('explicit server audio parameters are preserved', () {
    final list = parseChannels(jsonEncode([
      {'name':'Alikhbaria Syria','sources':[{'url':'https://test.tv/1','mpv':true,'audio_delay_seconds':3.7}]}
    ]))!;
    expect(list.single.sources.single.audioDelaySeconds,3.7);
    expect(list.single.sources.single.mpv,isTrue);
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
