import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart' show rootBundle;

enum TuneFailure { timeout, decoder, certificate, unavailable, network, other }

TuneFailure classifyTuneFailure(Object error) {
  if (error is TimeoutException) return TuneFailure.timeout;
  final s = error.toString().toLowerCase();
  if (RegExp(r'certificate|certpath|trust anchor|sslhandshake|sslpeer|hostname not verified').hasMatch(s)) {
    return TuneFailure.certificate;
  }
  if (RegExp(r'unknownhost|network is unreachable|no route to host|network_connection_failed').hasMatch(s)) {
    return TuneFailure.network;
  }
  if (RegExp(r'(response code|http|status code)[: =]+(401|403|404|410|429|5\d\d)').hasMatch(s)) {
    return TuneFailure.unavailable;
  }
  if (RegExp(r'decoder|mediacodec|renderer|format_unsupported').hasMatch(s)) {
    return TuneFailure.decoder;
  }
  if (s.contains('timeout') || s.contains('timed out')) return TuneFailure.timeout;
  return TuneFailure.other;
}

bool canRecover(TuneFailure reason) =>
    reason == TuneFailure.timeout || reason == TuneFailure.decoder || reason == TuneFailure.other;

// libmpv uses a separate TLS implementation. Supply only the read-only
// Android system roots by default. Match the app X2 policy for Lana.
Future<String>? _roots;
Future<String> systemRoots() => _roots ??= _writeRoots().catchError((Object e) {
  _roots = null;
  throw e;
});

Future<String> _writeRoots() async {
  final buffer = StringBuffer();
  final pattern = RegExp(r'-----BEGIN CERTIFICATE-----[\s\S]+?-----END CERTIFICATE-----');
  for (final path in ['/apex/com.android.conscrypt/cacerts', '/system/etc/security/cacerts']) {
    final dir = Directory(path);
    if (!await dir.exists()) continue;
    await for (final file in dir.list(followLinks: false)) {
      if (file is! File) continue;
      final cert = pattern.firstMatch(String.fromCharCodes(await file.readAsBytes()));
      if (cert != null) buffer.writeln(cert.group(0));
    }
    if (buffer.isNotEmpty) break;
  }
  if (buffer.isEmpty) throw StateError('No system roots available');
  final out = File('${Directory.systemTemp.path}/roidnet_system_roots.pem');
  await out.writeAsString(buffer.toString(), flush: true);
  return out.path;
}

Future<String>? _lanaRoots;
Future<String> playbackRoots(String url) {
  if (Uri.parse(url).host != 'cdn.streamlane.tv') return systemRoots();
  return _lanaRoots ??= _writeLanaRoots().catchError((Object e) {
    _lanaRoots = null;
    throw e;
  });
}

Future<String> _writeLanaRoots() async {
  final path = await systemRoots();
  final pem = await rootBundle.loadString('tv/res/raw/isrg_root_x2.pem');
  final out = File('$path.lana');
  await out.writeAsString((await File(path).readAsString()) + pem, flush: true);
  return out.path;
}
