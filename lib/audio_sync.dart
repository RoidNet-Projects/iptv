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
