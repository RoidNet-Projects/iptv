import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:roidnet_tv/audio_sync.dart';

void main() {
  final hold = audioHold('Alikhbaria Syria', 3.3);
  test('only calibrated station and preset are affected', () {
    expect(hold.inMilliseconds, 3930);
    expect(audioHold('Althania', 3.3), Duration.zero);
    expect(audioHold('Alikhbaria Syria', 3.7), Duration.zero);
    expect(audioHold('Other', null), Duration.zero);
  });
  for (final mode in ['normal', 'zap', 'error', 'missing params']) {
    testWidgets('buffered start – $mode', (t) async {
      var active = true;
      var calls = 0;
      final ready = Completer<void>();
      final result = Completer<bool>();
      final run = resumeBufferedAudio(
          hold: hold,
          ready: ready.future,
          playbackResult: result.future,
          failed: () => result.isCompleted,
          current: () => active,
          play: () async {
            calls++;
          });
      if (mode != 'missing params') ready.complete();
      await t.pump();
      if (mode == 'missing params') await t.pump(const Duration(seconds: 2));
      if (mode == 'zap') active = false;
      if (mode == 'error') result.complete(false);
      await t.pump(const Duration(milliseconds: 3929));
      expect(calls, 0);
      await t.pump(const Duration(milliseconds: 1));
      final valid = mode == 'normal' || mode == 'missing params';
      expect(await run, valid);
      expect(calls, valid ? 1 : 0);
    });
  }
}
