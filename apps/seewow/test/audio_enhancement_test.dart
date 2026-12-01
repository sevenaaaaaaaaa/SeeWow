import 'package:flutter_test/flutter_test.dart';

import 'package:seewow/playback/audio_enhancement.dart';

void main() {
  group('eqChain', () {
    test('关闭即空链，其余预设都含 equalizer', () {
      expect(eqChain(EqPreset.off), isEmpty);
      for (final preset in [
        EqPreset.voice,
        EqPreset.cinema,
        EqPreset.bass,
        EqPreset.music,
      ]) {
        expect(eqChain(preset), contains('equalizer='));
      }
    });
  });

  group('pitchChain', () {
    test('零半音不挂滤镜', () {
      expect(pitchChain(0, 44100), isEmpty);
    });

    test('拿不到采样率时推迟挂载', () {
      expect(pitchChain(4, null), isEmpty);
    });

    test('+4 半音：asetrate 抬频、aresample 回原、atempo 补时长', () {
      final chain = pitchChain(4, 44100);
      expect(chain, contains('asetrate='));
      expect(chain, contains('aresample=44100'));
      expect(chain, contains('atempo=0.'));
      final ratio = pitchRatio(4);
      expect(ratio, closeTo(1.2599, 0.001));
    });

    test('-4 半音：atempo 大于 1 把时长拉回原位', () {
      final chain = pitchChain(-4, 48000);
      expect(chain, contains('atempo=1.'));
    });
  });

  group('buildAf', () {
    test('EQ 与移调合并；都不生效时返回空串恢复原声', () {
      expect(buildAf(EqPreset.off, 0, 44100), isEmpty);
      expect(buildAf(EqPreset.off, 0, null), isEmpty);
      final full = buildAf(EqPreset.bass, 3, 48000);
      expect(full, contains('equalizer=f=80'));
      expect(full, contains('asetrate='));
      expect(full.contains(','), isTrue);
    });

    test('±6 半音的 atempo 仍在 0.5–100 合法区间', () {
      for (final semitones in [-6, -4, 4, 6]) {
        final chain = pitchChain(semitones, 44100);
        expect(chain, isNotEmpty);
        final tempo = double.parse(
          RegExp(r'atempo=([\d.]+)').firstMatch(chain)!.group(1)!,
        );
        expect(tempo, greaterThan(0.5));
        expect(tempo, lessThan(100));
      }
    });
  });
}
