const syrian = 'قنوات سورية';
const shahid = 'شاهد';
const _featured = ['Maraya', 'Bab Al Hara', 'Shahid Alsham | شاهد الشام'];
const _categories = [
  syrian,
  shahid,
  'قنوات MBC',
  'قنوات إخبارية',
  'أطفال وكرتون',
  'قنوات رياضية',
  'أفلام ومسلسلات',
  'ثقافة ووثائقيات',
  'قنوات دينية',
  'قنوات تركية',
  'قنوات موسيقية',
  'إذاعات',
  'قنوات عامة',
];

// Correct misplaced entries from the original online feed. New names keep
// the publisher's category. Never add a channel missing from the live list.
const _corrections = <String, String>{
  "Alalam News Channel Syria": 'قنوات سورية',
  "Lana TV": 'قنوات سورية',
  "Alsuria | السورية": 'قنوات سورية',
  "TRT Arabi": 'قنوات إخبارية',
  "Nabaa | نبأ": 'قنوات إخبارية',
  "Saudi news | الاخبارية السعودية": 'قنوات إخبارية',
  "Al Quds Today | القدس اليوم": 'قنوات إخبارية',
  "Falastin Today TV | فلسطين اليوم": 'قنوات إخبارية',
  "Ma'an News Agency | وكالة معا الاخبارية": 'قنوات إخبارية',
  "Kudistan 24 | 24 كوردستان": 'قنوات إخبارية',
  "Medi1TV Afrique | ميدي 1 تي في إفريقيا": 'قنوات إخبارية',
  "Alsumaria News | السومرية الاخبارية": 'قنوات إخبارية',
  "Channel 8 | القناة 8": 'قنوات إخبارية',
  "MBC 3 | ام بي سي 3": 'قنوات MBC',
  "MBC 2 | ام بي سي 2": 'قنوات MBC',
  "MBC Masr 1 |  ام بي سي مصر 1": 'قنوات MBC',
  "MBC Action | ام بي سي أكشن": 'قنوات MBC',
  "MBC Drama Plus | ام بي سي دراما بلس": 'قنوات MBC',
  "MBC Drama Masr | ام بي سي مصر دراما": 'قنوات MBC',
  "MBC Max | ام بي سي ماكس": 'قنوات MBC',
  "MBC Persia | ام بي سي الفارسية": 'قنوات MBC',
  "Jordan Drama": 'أفلام ومسلسلات',
  "Rotana Aflam Plus |  روتانا افلام بلس": 'أفلام ومسلسلات',
  "Rotana Cinema 2 | 2 روتانا سينما": 'أفلام ومسلسلات',
  "Rotana Cinema | روتانا سينما": 'أفلام ومسلسلات',
  "Rotana Drama| روتانا دراما": 'أفلام ومسلسلات',
  "Rotana Comedy | روتانا كوميدي": 'أفلام ومسلسلات',
  "Mix TV | ميكس تي في": 'أفلام ومسلسلات',
  "Mix Araby | ميكس عربي": 'أفلام ومسلسلات',
  "PNC Film | بي ان سي فيلم": 'أفلام ومسلسلات',
  "Yemen TV | قناة اليمن الفضائية": 'قنوات عامة',
  "Aljazeera Documentary | الجزيرة الوثائقية": 'ثقافة ووثائقيات',
  "Asharq Thaqafeyah | الشرق ثقافية": 'ثقافة ووثائقيات',
  "ِAsharq Documentary | الشرق الوثائقية": 'ثقافة ووثائقيات',
  "National Geographic | ناشيونال جيوغرافيك": 'ثقافة ووثائقيات',
  "Ch 14 Doc | فورتين الوثائقية": 'ثقافة ووثائقيات',
  "Story Channel | ستوري شانيل": 'ثقافة ووثائقيات',
  "RT Documentary | روسيا الوثائقية": 'ثقافة ووثائقيات',
  "Qatar Quran | قطر قرءان": 'قنوات دينية',
  "Nablus Quran  | نابلس قرآن": 'قنوات دينية',
  "ABN Sat | الآرامية الفضائية": 'قنوات دينية',
  "Africa TV2 Quran | افريقيا قرآن 2": 'قنوات دينية',
  "Angel TV Arabia": 'قنوات دينية',
  "Alkeraza | الكرازة": 'قنوات دينية',
  "Huda TV | هدى": 'قنوات دينية',
  "Rotana Clip": 'قنوات موسيقية',
  "Rotana Tarab Jordan City View": 'قنوات موسيقية',
  "Rotana Tarab | روتانا طرب": 'قنوات موسيقية',
  "Rotana M+ | روتانا م بلس": 'قنوات موسيقية',
  "راشد الماجد": 'قنوات موسيقية',
  "رابح صقر": 'قنوات موسيقية',
  "محمد عبده": 'قنوات موسيقية',
  "ماجد المهندس": 'قنوات موسيقية',
  "عبدالمجيد عبدالله": 'قنوات موسيقية',
  "Jordan Song | الأردن أغانينا": 'قنوات موسيقية',
  "Aghani TV | أغاني": 'قنوات موسيقية',
  "Nogoum FM TV | نجوم أف أم تي في": 'قنوات موسيقية',
};

String categoryFor(String name, String cat) {
  if (_featured.contains(name) || name.startsWith('Shahid ')) return shahid;
  if (_corrections.containsKey(name)) return _corrections[name]!;
  if (RegExp(r'\b(Radio|FM)\b', caseSensitive: false).hasMatch(name)) return 'إذاعات';
  return cat.isEmpty ? 'قنوات عامة' : cat;
}

// Only these exact endpoints repeatedly returned HTTP 404/410.
// A replacement URL for any of these channels is accepted immediately.
const _retired = {
  r'http://turkmedya-live.ercdn.net/tv24/tv24.m3u8',
  r'http://turkmedya-live.ercdn.net/tv360/tv360.m3u8',
  r'http://cdn.live.easybroadcast.io/abr_corp/83_medi1tv-arabic_g90v4ec/playlist.m3u8',
  r'https://cdn.catiacast.video/abr/9436b5ab3c1171ab04a59af11951292f/playlist.m3u8',
  r'http://185.9.2.18/chid_205/index.m3u8',
  r'http://185.9.2.18/chid_247/index.m3u8',
  r'http://185.9.2.18/chid_144/index.m3u8',
  r'http://halalondon-live.ercdn.net/halalondon/halalondon.m3u8',
  r'http://ml-pull-hwc.myco.io/MixTV/hls/index.m3u8',
  r'http://live.kwikmotion.com/sbrksajeddahradiolive/srpksajeddahradio/chunks.m3u8',
  r'http://e.siar.us/live/ozfest.m3u8',
  r'http://stream.addresses-sat.com/Alwesam/index.m3u8',
  r'https://sabatv.net/abr-v3/3/index.m3u8',
};

typedef Entry = Map<String, dynamic>;

List<Entry> organize(List<dynamic> input) {
  final groups = {for (final cat in _categories) cat: <Entry>[]};
  final seen = <String>{};
  for (final c in input.whereType<Entry>()) {
    final name = c['name']?.toString().trim() ?? '';
    if (name.isEmpty || c['sources'] is! List) continue;
    final sources = (c['sources'] as List).whereType<Entry>().where((s) {
      final uri = Uri.tryParse('${s['url']}');
      return !_retired.contains(s['url']) &&
          s['type'] != 'yt' &&
          uri != null &&
          uri.host.isNotEmpty &&
          (uri.scheme == 'https' || uri.scheme == 'http');
    }).toList();
    if (sources.isEmpty) continue;
    if (name == 'Alikhbaria Syria') {
      for (final s in sources) {
        final delay = double.tryParse('${s['audio_delay_seconds']}');
        if (delay == null || delay == 2) s['audio_delay_seconds'] = 2.3;
        s['mpv'] = true;
      }
    }
    // Only collapse identical single-stream entries. Preserve alternate
    // referrers and sources with different audio processing.
    if (sources.length == 1) {
      final s = sources.first;
      final key = [s['url'], s['ref'] ?? '', s['mpv'] == true, s['audio_delay_seconds']].join('\n');
      if (!seen.add(key)) continue;
    }
    final cat = categoryFor(name, c['cat']?.toString() ?? '');
    groups.putIfAbsent(cat, () => []).add({...c, 'cat': cat, 'sources': sources});
  }
  final list = groups[shahid]!;
  return [
    ...groups[syrian]!,
    for (final name in _featured) ...list.where((c) => c['name'] == name),
    ...list.where((c) => !_featured.contains(c['name'])),
    for (final group in groups.entries)
      if (group.key != syrian && group.key != shahid) ...group.value,
  ];
}
