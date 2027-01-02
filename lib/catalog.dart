const syrian = 'قنوات سورية';
const shahid = 'شاهد';
const _bab = 'باب الحارة (شاهد الشام)';
const _featured = ['Maraya', _bab];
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
  "Alalam News Channel Syria": 'قنوات إخبارية',
  "Lana TV": 'قنوات سورية',
  "Al-Souriya TV": syrian,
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
  // Only repair the stale sports classification in the old feed.
  // A publisher-supplied replacement category and order take precedence.
  if (name == 'Prime' && cat == 'قنوات رياضية') return syrian;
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

// Reviewed aliases only. In particular, Syria TV is not Al-Souriya TV.
// Match the original label before the optional Arabic display suffix.
const _aliases = <String, String>{
  'Bab Al Hara': _bab,
  'باب الحارة': _bab,
  'شاهد الشام': _bab,
  'Shahid Alsham': _bab,
  'MBC 3 USA': 'MBC 3 | ام بي سي 3',
  'Al Hawyah Channel': 'Seraj TV',
  "Alsuria": "Al-Souriya TV",
  "MBC Masr 1": "MBC Masr",
  "MBC Drama Masr": "MBC Masr Drama",
  "TRT Arabic": "TRT Arabi",
  "Al Arabiya Al Hadath": "Al Hadath",
  "Al Iraqiya News": "Al Iraqia News",
  "Saudi news": "Al Ekhbariya",
  "Channel 8": "Channel8",
  "Red TV": "Red TV Lebanon",
  "VDL TV": "Voice of Lebanon",
  "Elsharq TV": "Alsharq | الشرق المصرية",
  "Arryadia 3": "Arryadia",
  "Al Iraqiya Sports": "Al Iraqia Sport",
  "Aflam": "Shahid Aflam | شاهد افلام",
  "Movies Action": "Shahid ACTION 1",
  "Movies Thriller": "Shahid Thriller 1",
  "Fairuz": "Shahid Fairoz | شاهد فيروز",
  "ِAsharq Documentary": "Asharq Documentary",
  "Story Channel": "StoryChannel TV",
  "Qatar Quran": "Qatar TV The Holy Quran",
  "Rotana Tarab": "Rotana Tarab Jordan City View",
  "عبدالمجيد عبدالله": "Abdulmajeed Abdullah",
  "Aghani TV": "Aghani Aghani TV",
  "Jordan Song": "Jordan Songs",
  "ماجد المهندس": "Majid Al Mohandis",
  "محمد عبده": "Mohammed Abdo",
  "Nogoum FM TV": "NogoumFMTV",
  "رابح صقر": "Rabeh Saqer",
  "راشد الماجد": "Rashid AlMajed",
  "Radio Fann": "Radio Fann Jordan Studio",
  "Radio Yaqeen": "Radio Yaqeen Jordan City View",
  "Rotana Radio JR": "Rotana Radio Jordan Studio",
  "El Radio 9090": "El Radio 9090 FM",
  "Al Iraqiya": "Al Iraqia",
  "KSA 1": "Al Saudiya",
  "Al Sharqiya Min Kabla": "Sharqiya Kalba | الشرقية كلباء",
  "Al Wusta TV": "Al Wousta TV",
  "PANET 30 HALA هلا": "Hala TV",
  "OTV Lebanon": "OTV",
  "Qatar TV": "Qatar Television",
  "Qatar TV 2": "Qatar Television 2",
  "Al tanasuh tv": "Tanasuh TV",
  "TV2": "Algeria 2 | الجزائر 2",
  "UTV Iraq": "UTV",
  'السورية': 'Al-Souriya TV',
};

String channelName(String name) {
  final label = name.split('|').first.trim();
  return _aliases[label] ?? name.trim();
}

const _lanaMaster = 'https://cdn.streamlane.tv/hls/ltv/master.m3u8';
const _lanaMedia = 'https://cdn.streamlane.tv/hls/ltv/1_0/index.m3u8';

void _appendSource(List<Entry> target, Entry source) {
  final match = target.indexWhere((s) =>
      s['url'] == source['url'] &&
      (s['ref'] ?? '') == (source['ref'] ?? '') &&
      (s['audio_delay_seconds'] == null ||
          source['audio_delay_seconds'] == null ||
          s['audio_delay_seconds'] == source['audio_delay_seconds']));
  if (match == -1) {
    target.add(source);
  } else {
    final prior = target[match];
    if (source['mpv'] == true) prior['mpv'] = true;
    if (source['audio_delay_seconds'] != null) prior['audio_delay_seconds'] ??= source['audio_delay_seconds'];
    if (prior['q'] == 0 && source['q'] != null) prior['q'] = source['q'];
  }
}

// Known variants from the broadcasters' master manifests. Keep the
// original adaptive stream as fallback if a variant disappears.
const _direct = {
  'http://185.9.2.18/chid_423/index.m3u8': 'http://185.9.2.18/chid_423/tracks-v1a1/mono.m3u8',
  'http://live.kwikmotion.com/syriatv02live/syriatv02.smil/playlist.m3u8':
      'http://live.kwikmotion.com/syriatv02live/syriatv02.smil/syriatv02publish/syriatv02_720p/chunks.m3u8',
};

typedef Entry = Map<String, dynamic>;

List<Entry> organize(List<dynamic> input) {
  final groups = {for (final cat in _categories) cat: <Entry>[]};
  final byName = <String, Entry>{};
  for (final c in input.whereType<Entry>()) {
    final name = channelName(c['name']?.toString() ?? '');
    if (name.isEmpty || c['sources'] is! List) continue;
    final sources = (c['sources'] as List)
        .whereType<Entry>()
        .where((s) {
          final uri = Uri.tryParse('${s['url']}');
          return !_retired.contains(s['url']) &&
              s['type'] != 'yt' &&
              uri != null &&
              uri.host.isNotEmpty &&
              (uri.scheme == 'https' || uri.scheme == 'http');
        })
        .map((s) => Entry.of(s))
        .toList();
    if (sources.isEmpty) continue;
    if (name == 'Alikhbaria Syria') {
      for (final s in sources) {
        final delay = double.tryParse('${s['audio_delay_seconds']}');
        if (delay == null || delay == 2 || delay == 2.3) s['audio_delay_seconds'] = 3.3;
        s['mpv'] = true;
      }
    }
    final entry = byName.putIfAbsent(
        name,
        () => {
              ...c,
              'name': name,
              'cat': categoryFor(name, c['cat']?.toString() ?? ''),
              'sources': <Entry>[],
            });
    final target = entry['sources'] as List<Entry>;
    for (final source in sources) {
      final direct = _direct[source['url']];
      if (direct != null) {
        _appendSource(target, {...source, 'url': direct, if (direct.contains('720p')) 'q': 720});
      }
      // Use HTTPS directly. The media playlist also avoids the master
      // manifest's inconsistent advertised resolution on some players.
      if (name == 'Lana TV' &&
          (source['url'] == 'http://cdn.streamlane.tv/hls/ltv/master.m3u8' || source['url'] == _lanaMaster)) {
        _appendSource(target, {...source, 'url': _lanaMedia});
        _appendSource(target, {...source, 'url': _lanaMaster});
      } else {
        _appendSource(target, source);
      }
    }
  }
  // A few legacy bundles included a regional or Plus feed that also
  // has its own row. Move just that source, keeping both distinct feeds.
  void route(String from, String to, String path) {
    if (!byName.containsKey(from) || !byName.containsKey(to)) return;
    final original = byName[from]!['sources'] as List<Entry>;
    final destination = byName[to]!['sources'] as List<Entry>;
    for (final source in original.toList()) {
      if (!Uri.parse(source['url']).path.contains(path)) continue;
      _appendSource(destination, source);
      original.remove(source);
    }
  }

  route('MBC Drama', 'MBC Drama Plus | ام بي سي دراما بلس', '/bitmovin-mbc-plus-drama/');
  route('MBC Masr', 'MBC Masr USA', '/bitmovin-mbc-masr-usa/');

  // Some legacy single-source aliases used exactly the same stream.
  final seen = <String>{};
  for (final entry in byName.values) {
    final sources = entry['sources'] as List<Entry>;
    if (sources.isEmpty) continue;
    if (sources.length == 1) {
      final s = sources.first;
      final key = [s['url'], s['ref'] ?? '', s['mpv'] == true, s['audio_delay_seconds']].join('\n');
      if (!seen.add(key)) continue;
    }
    groups.putIfAbsent(entry['cat'] as String, () => []).add(entry);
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
