import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'catalog.dart';
import 'config.dart';

/// One playable source of a channel: a direct HLS stream url.
class Source {
  final String url; // stream url
  final String referrer;

  /// Route this source's audio through the media_kit sidecar (audio codec
  /// ExoPlayer can't decode, e.g. MP2). Set in channels.json as "mpv": true;
  /// detected automatically at runtime otherwise (see AudioProbe).
  /// Video always plays on ExoPlayer — this flag only affects the sound.
  final bool mpv;

  /// Optional extra audio delay (seconds) applied by the mpv sidecar.
  final double? audioDelaySeconds;
  Source(this.url, this.referrer, {this.mpv = false, this.audioDelaySeconds});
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

List<Channel>? parseChannels(String body) {
  try {
    final data = jsonDecode(body);
    if (data is! List || data.isEmpty) return null;
    final out = <Channel>[];
    for (final c in validChannels(data)) {
      final srcs = <Source>[];
      for (final s in (c['sources'] as List)) {
        final audioDelay =
            s['audio_delay_seconds'] != null ? double.tryParse('${s['audio_delay_seconds']}') : null;
        srcs.add(
            Source('${s['url']}', '${s['ref'] ?? ''}', mpv: s['mpv'] == true, audioDelaySeconds: audioDelay));
      }
      if (srcs.isNotEmpty)
        out.add(Channel('${c['name']}', '${c['logo'] ?? ''}', '${c['group'] ?? ''}', srcs,
            cat: '${c['cat'] ?? ''}'));
    }
    return out.isEmpty ? null : out;
  } catch (_) {
    return null;
  }
}

/// Never block the first tune on the playlist host.
Future<List<Channel>> loadChannels() async {
  final prefs = await SharedPreferences.getInstance();
  final cached = kListUrl.isEmpty ? null : prefs.getString('cache');
  final list = cached == null ? null : parseChannels(cached);
  return list ?? parseChannels(await rootBundle.loadString('assets/channels.json')) ?? [];
}

Future<List<Channel>?> refreshChannels() async {
  if (kListUrl.isEmpty) return null;
  try {
    final r = await http.get(Uri.parse(kListUrl)).timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) return null;
    final body = utf8.decode(r.bodyBytes);
    final prefs = await SharedPreferences.getInstance();
    if (body == prefs.getString('cache')) return null;
    final list = parseChannels(body);
    if (list != null) await prefs.setString('cache', body);
    return list;
  } catch (_) {
    return null;
  }
}

bool samePlayback(Channel a, Channel b) {
  if (a.sources.length != b.sources.length) return false;
  for (var i = 0; i < a.sources.length; i++) {
    final x = a.sources[i], y = b.sources[i];
    if (x.url != y.url || x.referrer != y.referrer ||
        x.mpv != y.mpv || x.audioDelaySeconds != y.audioDelaySeconds) return false;
  }
  return true;
}
