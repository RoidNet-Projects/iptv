import 'package:http/http.dart' as http;

/// ExoPlayer (used by video_player) silently drops audio tracks it cannot
/// decode — most notably MP2 (MPEG-1 Layer 2), still very common in Arabic
/// IPTV MPEG-TS streams. The result is a playing video with no sound and no
/// error. media_kit (libmpv/ffmpeg) decodes MP2/AC-3/DTS in software, so such
/// sources must be routed to media_kit instead.
///
/// This probe decides from the HLS playlist (+ a small TS sample) whether a
/// source's audio is ExoPlayer-safe. Every failure path returns `false`,
/// which keeps the fast ExoPlayer path — identical to the old behavior.
class AudioProbe {
  AudioProbe._();

  /// In-memory cache: one probe per source URL per app run.
  static final Map<String, bool> _cache = {};

  /// Last probe outcome (diagnostics): e.g. 'ts:mp2', 'master:safe-audio',
  /// 'fetch-failed', 'ts:no-pmt'. Read right after [needsMpv] returns.
  static String? lastVerdict;

  static const _timeout = Duration(seconds: 4);
  static const _tsBytes = 320 * 1024; // ~300ms of a live stream: PAT+PMT repeat

  /// True => the audio of [url] cannot be decoded by ExoPlayer -> use media_kit.
  static Future<bool> needsMpv(String url, {String referrer = ''}) async {
    final cached = _cache[url];
    if (cached != null) return cached;
    final r = await _probe(url, referrer);
    _cache[url] = r;
    return r;
  }

  static Future<bool> _probe(String url, String referrer) async {
    try {
      final body = await _getText(url, referrer);
      if (body == null) {
        lastVerdict = 'fetch-failed';
        return false;
      }
      if (!body.contains('#EXTM3U')) {
        lastVerdict = 'not-m3u8';
        return false;
      }
      if (body.contains('#EXT-X-STREAM-INF')) {
        return await _probeMaster(body, url, referrer);
      }
      return await _probeMediaPlaylist(body, url, referrer);
    } catch (_) {
      lastVerdict = 'probe-exception';
      return false;
    }
  }

  /// Master playlist: trust declared CODECS when an audio codec is present.
  /// No audio codec declared (e.g. `CODECS="avc1.640028"` only, like
  /// Alikhbaria Syria) means the audio is muxed in TS with unknown codec —
  /// fall through to a TS sample of the first variant.
  static Future<bool> _probeMaster(String body, String url, String referrer) async {
    var declaredAudio = false;
    var unsafe = false;
    for (final m in RegExp('CODECS="([^"]*)"').allMatches(body)) {
      for (final tok in m.group(1)!.split(',')) {
        final t = tok.trim().toLowerCase();
        if (_isAudioCodecToken(t)) {
          declaredAudio = true;
          if (!_isSafeAudioCodec(t)) unsafe = true;
        }
      }
    }
    if (unsafe) {
      lastVerdict = 'master:unsafe-audio';
      return true;
    }
    if (declaredAudio) {
      lastVerdict = 'master:safe-audio';
      return false;
    }

    // Audio may live in a separate rendition; its playlist holds the truth.
    if (body.contains('TYPE=AUDIO')) {
      final m = RegExp('AUDIO="([^"]*)"').firstMatch(body);
      final m2 = m != null ? RegExp('GROUP-ID="${RegExp.escape(m.group(1)!)}"[^\\n]*URI="([^"]*)"').firstMatch(body) : null;
      if (m2 != null) {
        final r = await _probe(Uri.parse(url).resolve(m2.group(1)!).toString(), referrer);
        return r;
      }
      return false; // rendition without URI: nothing we can sample
    }

    // No audio declared at all: sample the first variant's segments.
    final first = _firstNonCommentAfter(body, '#EXT-X-STREAM-INF');
    if (first == null) return false;
    return _probe(Uri.parse(url).resolve(first).toString(), referrer);
  }

  /// Media playlist: fetch the start of the first segment and read the PMT.
  static Future<bool> _probeMediaPlaylist(String body, String url, String referrer) async {
    if (body.contains('#EXT-X-MAP')) {
      lastVerdict = 'fmp4:declared-by-spec';
      return false; // fMP4: CODECS is declared by spec
    }
    for (final line in body.split('\n')) {
      final l = line.trim();
      if (l.isEmpty || l.startsWith('#')) continue;
      final segUrl = Uri.parse(url).resolve(l).toString();
      final data = await _getBytes(segUrl, referrer, _tsBytes);
      if (data == null) {
        lastVerdict = 'segment-fetch-failed';
        return false;
      }
      if (data.length < 188) {
        lastVerdict = 'segment-too-short';
        return false;
      }
      // Not a TS stream (fMP4/WebVTT/...): assume declared-safe.
      if (data[0] != 0x47 || data[188] != 0x47) {
        lastVerdict = 'not-ts';
        return false;
      }
      final r = _tsAudioNeedsMpv(data);
      return r;
    }
    lastVerdict = 'no-segment-lines';
    return false;
  }

  static bool _isAudioCodecToken(String t) => const [
        'mp4a', 'mp3', 'mp2', 'ac-3', 'ec-3', 'ac3', 'opus', 'vorbis',
        'flac', 'dts', 'mha1', 'mha2', 'alac', 'caac', 'mpa',
      ].any((p) => t.startsWith(p));

  /// AAC (mp4a / raw 'aac') and MP3 decode everywhere; anything else is a risk.
  static bool _isSafeAudioCodec(String t) =>
      t.startsWith('mp4a') || t.startsWith('mp3') || t.startsWith('aac');

  static String? _firstNonCommentAfter(String body, String marker) {
    final i = body.indexOf(marker);
    if (i < 0) return null;
    for (final line in body.substring(i).split('\n').skip(1)) {
      final l = line.trim();
      if (l.isNotEmpty && !l.startsWith('#')) return l;
    }
    return null;
  }

  // ------------------------------------------------------------------ HTTP

  static Future<String?> _getText(String url, String referrer) async {
    try {
      final r = await http
          .get(Uri.parse(url), headers: {
            'User-Agent': 'Mozilla/5.0',
            if (referrer.isNotEmpty) 'Referer': referrer,
          })
          .timeout(_timeout);
      if (r.statusCode >= 400) return null;
      return r.body;
    } catch (_) {
      return null;
    }
  }

  static Future<List<int>?> _getBytes(String url, String referrer, int limit) async {
    try {
      final req = http.Request('GET', Uri.parse(url))
        ..headers['User-Agent'] = 'Mozilla/5.0'
        ..headers['Range'] = 'bytes=0-${limit - 1}';
      if (referrer.isNotEmpty) req.headers['Referer'] = referrer;
      final client = http.Client();
      try {
        final res = await client.send(req).timeout(_timeout);
        if (res.statusCode >= 400) return null;
        final out = <int>[];
        await for (final c in res.stream) {
          out.addAll(c);
          if (out.length >= limit) break;
        }
        return out;
      } finally {
        client.close();
      }
    } catch (_) {
      return null;
    }
  }

  // ------------------------------------------------------------- TS parsing

  /// Reads PAT -> PMT -> stream types. Unsafe audio (MP2/AC-3/DTS family)
  /// => true. AAC => false. Unparseable => false (keep fast path).
  static bool _tsAudioNeedsMpv(List<int> d) {
    final pmtPids = <int>{};
    final streamTypes = <int, int>{};
    var sawPmt = false;
    for (var o = 0; o + 188 <= d.length; o += 188) {
      if (d[o] != 0x47) continue;
      final pid = ((d[o + 1] & 0x1F) << 8) | d[o + 2];
      final pusi = (d[o + 1] & 0x40) != 0;
      final afc = (d[o + 3] >> 4) & 0x3;
      if (afc == 0 || afc == 2) continue; // no payload
      var p = o + 4;
      if (afc == 3) p = o + 5 + d[o + 4]; // skip adaptation field
      if (p >= o + 188) continue;
      if (pusi) {
        p = p + 1 + d[p]; // pointer_field
        if (p >= o + 188) continue;
      }
      if (pid == 0) {
        _parsePat(d, p, pmtPids);
      } else if (pmtPids.contains(pid)) {
        _parsePmt(d, p, streamTypes);
        sawPmt = true;
      }
    }
    if (!sawPmt) {
      lastVerdict = 'ts:no-pmt';
      return false;
    }
    var unsafe = false;
    for (final t in streamTypes.values) {
      switch (t) {
        case 0x03: // MPEG-1 audio Layer I/II (MP2)
        case 0x04: // MPEG-2 audio (MP2/MP3 broadcast)
        case 0x81: // AC-3
        case 0x82: // DTS (SCTE)
        case 0x83: // LPCM / DTS-HD
        case 0x84: // E-AC-3 (DVB)
        case 0x85: // DTS-HD
        case 0x87: // E-AC-3
        case 0x8A: // DRA
          unsafe = true;
          break;
        case 0x0F: // AAC ADTS
        case 0x11: // AAC LATM
        default:
          break;
      }
    }
    lastVerdict = unsafe ? 'ts:mp2-family' : 'ts:safe-audio';
    return unsafe;
  }

  static void _parsePat(List<int> d, int p, Set<int> pmtPids) {
    if (p + 12 > d.length || d[p] != 0x00) return;
    final sl = ((d[p + 1] & 0x0F) << 8) | d[p + 2];
    final end = p + 3 + sl - 4;
    var q = p + 8;
    while (q + 4 <= end && q + 4 <= d.length) {
      final prog = (d[q] << 8) | d[q + 1];
      final pid = ((d[q + 2] & 0x1F) << 8) | d[q + 3];
      if (prog != 0) pmtPids.add(pid);
      q += 4;
    }
  }

  static void _parsePmt(List<int> d, int p, Map<int, int> streamTypes) {
    if (p + 12 > d.length || d[p] != 0x02) return;
    final sl = ((d[p + 1] & 0x0F) << 8) | d[p + 2];
    final end = p + 3 + sl - 4;
    // PMT: table_id(1)+flags/len(2)+program(2)+version(1)+sec(1)+last(1)+PCR(2)+pil(2)
    final pil = ((d[p + 10] & 0x0F) << 8) | d[p + 11];
    var q = p + 12 + pil;
    while (q + 5 <= end && q + 5 <= d.length) {
      final st = d[q];
      final epid = ((d[q + 1] & 0x1F) << 8) | d[q + 2];
      final esil = ((d[q + 3] & 0x0F) << 8) | d[q + 4];
      streamTypes[epid] = st;
      q += 5 + esil;
    }
  }
}
