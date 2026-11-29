import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'config.dart';

/// One playable source of a channel. The viewer never sees the type.
class Source {
  final bool isYoutube;
  final String url; // stream url, or YouTube channel id
  final String referrer;
  /// Route this source's audio through the media_kit sidecar (audio codec
  /// ExoPlayer can't decode, e.g. MP2). Set in channels.json as "mpv": true;
  /// detected automatically at runtime otherwise (see AudioProbe).
  /// Video always plays on ExoPlayer — this flag only affects the sound.
  final bool mpv;
  Source(this.isYoutube, this.url, this.referrer, {this.mpv = false});
}

class Channel {
  final String name;
  final String logo;
  final String group;
  final List<Source> sources;
  /// Collapsible category in the channel list (from channels.json "cat").
  /// Consecutive channels sharing the same non-empty cat are shown under one
  /// expandable header row — folded by default.
  final String cat;
  Channel(this.name, this.logo, this.group, this.sources, {this.cat = ''});
}

List<Channel>? _parse(String body) {
  try {
    final data = jsonDecode(body);
    if (data is! List || data.isEmpty) return null;
    final out = <Channel>[];
    for (final c in data) {
      final srcs = <Source>[];
      for (final s in (c['sources'] as List)) {
        if (s['type'] == 'yt') {
          srcs.add(Source(true, '${s['id']}', ''));
        } else {
          srcs.add(Source(false, '${s['url']}', '${s['ref'] ?? ''}', mpv: s['mpv'] == true));
        }
      }
      if (srcs.isNotEmpty) out.add(Channel('${c['name']}', '${c['logo'] ?? ''}', '${c['group'] ?? ''}', srcs, cat: '${c['cat'] ?? ''}'));
    }
    return out.isEmpty ? null : out;
  } catch (_) {
    return null;
  }
}

/// Order: remote list -> last good copy saved on the device -> built-in asset.
Future<List<Channel>> loadChannels() async {
  final prefs = await SharedPreferences.getInstance();
  if (kListUrl.isNotEmpty) {
    try {
      final r = await http.get(Uri.parse(kListUrl)).timeout(const Duration(seconds: 8));
      if (r.statusCode == 200) {
        final body = utf8.decode(r.bodyBytes);
        final list = _parse(body);
        if (list != null) {
          await prefs.setString('cache', body);
          return list;
        }
      }
    } catch (_) {}
    final cached = prefs.getString('cache');
    if (cached != null) {
      final list = _parse(cached);
      if (list != null) return list;
    }
  }
  return _parse(await rootBundle.loadString('assets/channels.json')) ?? [];
}
