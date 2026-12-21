import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:roidnet_tv/audio_sync.dart';

void main() {
  test('unified TV playback is limited to the calibrated Alikhbaria feed', () {
    expect(useUnifiedTV(true, 'Alikhbaria Syria', 3.3, true), isTrue);
    expect(useUnifiedTV(false, 'Alikhbaria Syria', 3.3, true), isFalse);
    expect(useUnifiedTV(true, 'Alikhbaria Syria', 3.3, false), isFalse);
    expect(useUnifiedTV(true, 'Alikhbaria Syria', 3.7, true), isFalse);
    expect(useUnifiedTV(true, 'Al-Souriya TV', 3.3, true), isFalse);
    expect(useUnifiedTV(true, 'Other', null, true), isFalse);
  });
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
  test('startup limits only the audio prefetch and restores the native setting',
      () async {
    final cache = StartupCache();
    String value = '3600';
    final writes = <String>[];
    Future<void> apply(bool limit) => cache.configure(
          limit: limit,
          current: () => true,
          read: () async => value,
          write: (v) async {
            value = v;
            writes.add(v);
          },
        );
    await apply(false);
    expect(writes, isEmpty);
    await apply(true);
    expect(value, '4');
    await apply(true);
    await apply(false);
    await apply(false);
    expect(writes, ['4', '4', '3600']);
    for (value in ['', '0', '2', '4', 'unknown']) {
      await apply(true);
      await apply(false);
    }
    expect(writes.length, 3);
  });
  test('stale cache requests cannot modify another channel', () async {
    var active = true;
    await StartupCache().configure(
      limit: true,
      current: () => active,
      read: () async {
        active = false;
        return '30';
      },
      write: (_) async => fail('stale write'),
    );
  });
}
