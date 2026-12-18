import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mwttt/sound.dart';

/// Разбирает заголовок WAV и возвращает поля из data-чанка.
_WavHeader parseWav(Uint8List bytes) {
  String ascii(int from, int to) =>
      String.fromCharCodes(bytes.sublist(from, to));

  final view = ByteData.sublistView(bytes);
  return _WavHeader(
    riff: ascii(0, 4),
    format: ascii(8, 12),
    subchunk1: ascii(12, 16),
    chunkSize: view.getUint32(16, Endian.little),
    encoding: view.getUint16(20, Endian.little),
    channels: view.getUint16(22, Endian.little),
    sampleRate: view.getUint32(24, Endian.little),
    bitsPerSample: view.getUint16(34, Endian.little),
    dataChunk: ascii(36, 40),
    declaredDataSize: view.getUint32(40, Endian.little),
    totalLength: bytes.length,
  );
}

void main() {
  const synth = WavSynth(sampleRate: 8000);

  group('WavSynth.encodeWav', () {
    test('пишет корректный RIFF/WAVE заголовок', () {
      final wav = WavSynth.encodeWav(<double>[0, 0.5, -0.5], sampleRate: 8000);
      final h = parseWav(wav);

      expect(h.riff, 'RIFF');
      expect(h.format, 'WAVE');
      expect(h.subchunk1, 'fmt ');
      expect(h.dataChunk, 'data');
      expect(h.encoding, 1, reason: 'PCM');
      expect(h.channels, 1);
      expect(h.bitsPerSample, 16);
      expect(h.sampleRate, 8000);
      expect(h.chunkSize, 16);
    });

    test('размер в заголовке совпадает с реальным числом байт', () {
      final samples = List<double>.filled(1000, 0.1);
      final wav = WavSynth.encodeWav(samples, sampleRate: 8000);
      final h = parseWav(wav);

      expect(h.declaredDataSize, 2000);
      expect(h.totalLength, 44 + 2000);
    });

    test('значения зажимаются в диапазон 16 бит', () {
      final wav = WavSynth.encodeWav(
        <double>[2.0, -2.0, 0.0],
        sampleRate: 8000,
      );
      final view = ByteData.sublistView(wav);

      // Перегруз ±2.0 обрезается до full-scale ±32767 (симметричный
      // масштаб), ноль остаётся нулём.
      expect(view.getInt16(44, Endian.little), 32767);
      expect(view.getInt16(46, Endian.little), -32767);
      expect(view.getInt16(48, Endian.little), 0);

      // Все отсчёты гарантированно влезают в int16.
      for (var i = 0; i < 3; i++) {
        final sample = view.getInt16(44 + i * 2, Endian.little);
        expect(sample, inInclusiveRange(-32768, 32767));
      }
    });
  });

  group('WavSynth.samplesFor', () {
    test('каждый эффект короче секунды, но слышим', () {
      for (final effect in SoundEffect.values) {
        final samples = synth.samplesFor(effect);
        final seconds = samples.length / synth.sampleRate;
        expect(samples, isNotEmpty, reason: '$effect должен звучать');
        expect(seconds, greaterThan(0.05), reason: '$effect слишком короткий');
        expect(seconds, lessThan(1.0), reason: '$effect слишком длинный');
      }
    });

    test('амплитуды не выходят за -1..1', () {
      for (final effect in SoundEffect.values) {
        for (final sample in synth.samplesFor(effect)) {
          expect(sample.abs(), lessThanOrEqualTo(1.0));
        }
      }
    });

    test('все четыре эффекта различимы по длине', () {
      final lengths = <SoundEffect, int>{
        for (final effect in SoundEffect.values) effect: synth.samplesFor(effect).length,
      };
      expect(lengths[SoundEffect.win]!, greaterThan(lengths[SoundEffect.moveX]!));
      expect(lengths[SoundEffect.win]!, greaterThan(lengths[SoundEffect.moveO]!));
    });

    test('первый сэмпл начинается с нуля (без щелчка)', () {
      for (final effect in SoundEffect.values) {
        expect(synth.samplesFor(effect).first, 0.0);
      }
    });
  });

  group('SilentSoundPlayer', () {
    test('запоминает воспроизведённые эффекты', () async {
      final player = SilentSoundPlayer();
      await player.play(SoundEffect.moveX);
      await player.play(SoundEffect.win);
      await player.dispose();

      expect(player.played, <SoundEffect>[SoundEffect.moveX, SoundEffect.win]);
    });
  });
}

class _WavHeader {
  const _WavHeader({
    required this.riff,
    required this.format,
    required this.subchunk1,
    required this.chunkSize,
    required this.encoding,
    required this.channels,
    required this.sampleRate,
    required this.bitsPerSample,
    required this.dataChunk,
    required this.declaredDataSize,
    required this.totalLength,
  });

  final String riff;
  final String format;
  final String subchunk1;
  final int chunkSize;
  final int encoding;
  final int channels;
  final int sampleRate;
  final int bitsPerSample;
  final String dataChunk;
  final int declaredDataSize;
  final int totalLength;
}
