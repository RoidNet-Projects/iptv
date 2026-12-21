import 'dart:async';

// Residual lead measured on the TV with the existing mpv settings.
// Keep the live segment loaded while paused, instead of opening a newer
// segment several seconds later. Leave custom source settings alone.
Duration audioHold(String channel, double? delay) =>
    channel == 'Alikhbaria Syria' && delay == 3.3
        ? const Duration(milliseconds: 3930)
        : Duration.zero;

Future<bool> resumeBufferedAudio({
  required Duration hold,
  required Future<void> ready,
  required Future<bool> playbackResult,
  required bool Function() current,
  required bool Function() failed,
  required Future<void> Function() play,
}) async {
  if (!current()) return false;
  // Some devices only expose decoder parameters after unpausing.
  final buffered = await Future.any([
    ready.then((_) => true),
    playbackResult,
  ]).timeout(const Duration(seconds: 2), onTimeout: () => true);
  if (!buffered || !current()) return false;
  await Future<void>.delayed(hold);
  if (!current() || failed()) return false;
  await play();
  return current();
}

// Audio and video use separate connections to the same multiplexed HLS.
// During the calibrated pause, avoid fetching several extra video segments
// just to buffer their audio. Restore mpv's own value when playback starts.
class StartupCache {
  String? _original;

  Future<void> configure({
    required bool limit,
    required bool Function() current,
    required Future<String> Function() read,
    required Future<void> Function(String) write,
  }) async {
    if (!current()) return;
    if (limit && _original == null) {
      final value = await read();
      final seconds = double.tryParse(value);
      if (!current() || seconds == null || !seconds.isFinite || seconds <= 4)
        return;
      _original = value;
    }
    final original = _original;
    if (original == null) return;
    await write(limit ? '4' : original);
    if (!limit && current()) _original = null;
  }
}

// Only the calibrated TV feed should bypass the dual-player workaround.
bool useUnifiedTV(bool tv, String channel, double? delay, bool sidecar) =>
    tv && sidecar && audioHold(channel, delay) != Duration.zero;
