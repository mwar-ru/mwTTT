/// Звуковое сопровождение партии.
///
/// Звуки не хранятся файлами в репозитории: короткие WAV собираются в рантайме
/// ([WavSynth]), поэтому проект остаётся без бинарных ассетов, а синтез
/// покрывается юнит-тестами на чистом Dart.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';

/// Что именно прозвучать.
enum SoundEffect { moveX, moveO, win, draw }

/// Плеер звуков. Интерфейс нужен, чтобы в тестах подставлять заглушку.
abstract class SoundPlayer {
  /// Звук включён; выключенный плеер ничего не воспроизводит.
  ///
  /// Абстрактное поле с инициализацией запрещено, поэтому интерфейс
  /// объявляет пару геттер/сеттер — реализациях достаточно обычного поля.
  bool get enabled;

  set enabled(bool value);

  Future<void> play(SoundEffect effect);

  Future<void> dispose();
}

/// Синтез коротких WAV (PCM, моно, 16 бит) прямо в памяти.
class WavSynth {
  const WavSynth({this.sampleRate = 44100});

  final int sampleRate;

  /// Готовый WAV-файл для эффекта.
  Uint8List render(SoundEffect effect) =>
      encodeWav(samplesFor(effect), sampleRate: sampleRate);

  /// Амплитуды (-1..1) для эффекта.
  List<double> samplesFor(SoundEffect effect) {
    switch (effect) {
      case SoundEffect.moveX:
        return _concat(<List<double>>[
          _tone(frequency: 740, duration: 0.09, decay: 26),
        ]);
      case SoundEffect.moveO:
        return _concat(<List<double>>[
          _tone(frequency: 494, duration: 0.09, decay: 26),
        ]);
      case SoundEffect.win:
        // Восходящее триадо: до-ми-соль.
        return _concat(<List<double>>[
          _tone(frequency: 523.25, duration: 0.12, decay: 12),
          _tone(frequency: 659.25, duration: 0.12, decay: 12),
          _tone(frequency: 783.99, duration: 0.30, decay: 7, amplitude: 0.55),
        ]);
      case SoundEffect.draw:
        // Нисходящая пара: спокойный финал без победителя.
        return _concat(<List<double>>[
          _tone(frequency: 392, duration: 0.14, decay: 10),
          _tone(frequency: 293.66, duration: 0.26, decay: 8, amplitude: 0.45),
        ]);
    }
  }

  /// Синус с экспоненциальным затуханием и коротким фронтом (без щелчка).
  List<double> _tone({
    required double frequency,
    required double duration,
    double amplitude = 0.5,
    double decay = 12,
  }) {
    final count = (sampleRate * duration).round();
    final out = List<double>.filled(count, 0);
    const attack = 0.004;
    for (var i = 0; i < count; i++) {
      final t = i / sampleRate;
      final envelope = math.exp(-decay * t) * (t < attack ? t / attack : 1.0);
      out[i] = amplitude * envelope * math.sin(2 * math.pi * frequency * t);
    }
    return out;
  }

  /// Склеивает ноты с крошечными паузами между ними.
  List<double> _concat(List<List<double>> parts) {
    final gap = List<double>.filled((sampleRate * 0.02).round(), 0);
    final out = <double>[];
    for (final part in parts) {
      if (out.isNotEmpty) out.addAll(gap);
      out.addAll(part);
    }
    return out;
  }

  /// РIFF/WAVE-заголовок + PCM-данные.
  static Uint8List encodeWav(List<double> samples, {int sampleRate = 44100}) {
    final dataBytes = samples.length * 2;
    final bytes = ByteData(44 + dataBytes);

    void ascii(int offset, String value) {
      for (var i = 0; i < value.length; i++) {
        bytes.setUint8(offset + i, value.codeUnitAt(i));
      }
    }

    ascii(0, 'RIFF');
    bytes.setUint32(4, 36 + dataBytes, Endian.little);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    bytes.setUint32(16, 16, Endian.little);
    bytes.setUint16(20, 1, Endian.little); // PCM
    bytes.setUint16(22, 1, Endian.little); // моно
    bytes.setUint32(24, sampleRate, Endian.little);
    bytes.setUint32(28, sampleRate * 2, Endian.little);
    bytes.setUint16(32, 2, Endian.little); // block align
    bytes.setUint16(34, 16, Endian.little); // бит на сэмпал
    ascii(36, 'data');
    bytes.setUint32(40, dataBytes, Endian.little);

    for (var i = 0; i < samples.length; i++) {
      // Симметричный full-scale: ±32767. Явный clamp в диапазон int16
      // страхует от переполнения setInt16 при округлении.
      final value = (samples[i].clamp(-1.0, 1.0) * 32767).round().clamp(-32768, 32767);
      bytes.setInt16(44 + i * 2, value, Endian.little);
    }
    return bytes.buffer.asUint8List();
  }
}

/// Реальный плеер на audioplayers.
class AudioplayersSoundPlayer implements SoundPlayer {
  AudioplayersSoundPlayer({AudioPlayer? player, this.enabled = true})
      : _player = player ?? AudioPlayer();

  final AudioPlayer _player;
  final WavSynth _synth = const WavSynth();
  final Map<SoundEffect, Uint8List> _cache = <SoundEffect, Uint8List>{};

  /// Звук можно выключить кнопкой в интерфейсе.
  @override
  bool enabled;

  @override
  Future<void> play(SoundEffect effect) async {
    if (!enabled) return;
    try {
      final bytes = _cache.putIfAbsent(effect, () => _synth.render(effect));
      await _player.stop();
      await _player.play(BytesSource(bytes, mimeType: 'audio/wav'));
    } catch (_) {
      // Звук не критичен: на headless-раннере или без аудиоустройства
      // плеер может бросить ошибку. Молча игнорируем, игра не ломается.
    }
  }

  @override
  Future<void> dispose() async {
    try {
      await _player.dispose();
    } catch (_) {
      // Повторный dispose уже не нужен.
    }
  }
}

/// Заглушка: ничего не играет (для тестов и платформ без звука).
///
/// Не `const`: поле [enabled] изменяемое, а const-конструктор требует
/// финальных полей.
class SilentSoundPlayer implements SoundPlayer {
  SilentSoundPlayer({this.enabled = true});

  final List<SoundEffect> played = <SoundEffect>[];

  @override
  bool enabled;

  @override
  Future<void> play(SoundEffect effect) async => played.add(effect);

  @override
  Future<void> dispose() async {}
}
