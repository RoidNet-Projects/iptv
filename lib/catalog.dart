// The publisher owns order, spelling, grouping and source priority.
// Only malformed or unsupported entries are filtered. Never synthesize feeds.
typedef Entry = Map<String, dynamic>;

Iterable<Entry> validChannels(List<dynamic> input) sync* {
  for (final row in input.whereType<Entry>()) {
    final name = row['name'];
    final streams = row['sources'];
    if (name is! String || name.trim().isEmpty || streams is! List) continue;
    final sources = streams.whereType<Entry>().where((s) {
      final url = s['url'];
      if (url is! String || s['type'] == 'yt') return false;
      final uri = Uri.tryParse(url);
      return uri != null && uri.host.isNotEmpty &&
          (uri.scheme == 'https' || uri.scheme == 'http');
    }).toList();
    if (sources.isNotEmpty) yield {...row, 'sources': sources};
  }
}
