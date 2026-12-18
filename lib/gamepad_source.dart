/// Источник событий геймпада для UI.
///
/// Реальная реализация ([PluginGamepadSource]) оборачивает пакет gamepads,
/// но UI зависит только от абстракции [GamepadSource] — в виджет-тестах
/// подставляется [FakeGamepadSource], поэтому тесты не требуют плагина
/// и реального контроллера.
library;

import 'dart:async';

import 'package:gamepads/gamepads.dart' as gp;

import 'gamepad.dart';

/// Поток событий геймпада и его состояния подключения.
abstract class GamepadSource {
  /// Нейтрализованные нажатия кнопок и отклонения стиков.
  Stream<GamepadInputKind> get inputs;

  /// Подключение/отключение контроллеров (для диагностики в UI).
  Stream<GamepadStatus> get status;

  /// Запросить уже подключённые контроллеры.
  ///
  /// Плагин сообщает об устройствах, подключённых ПОСЛЕ старта приложения;
  /// те, что были включены раньше, нужно получить методом list.
  Future<void> prime();

  void dispose();
}

/// [GamepadSource] поверх пакета gamepads (Windows/Linux/Android и др.).
///
/// Почему нужен опрос, а не только однократный prime():
///
/// 1. Плагин сообщает об устройствах, подключённых после старта,
///    а те, что были включены раньше, видны только через list().
/// 2. На Windows источник — Windows.Gaming.Input, который отдаёт
///    устройства лишь когда окно приложения в фокусе. Одного prime()
///    при старте не хватает: если стартовать с неактивным окном, список
///    приходит пустым и контроллер «не подхватывается» до перезапуска.
///
/// Поэтому контроллеры перепрашиваются периодически ([startPolling]) и
/// при возврате окна в фокус (вызывается из UI).
class PluginGamepadSource implements GamepadSource {
  PluginGamepadSource({this.pollInterval = const Duration(seconds: 2)});

  /// Интервал перепрашивания списка контроллеров.
  final Duration pollInterval;

  Stream<GamepadInputKind>? _inputs;
  StreamController<GamepadStatus>? _statusController;
  Timer? _pollTimer;
  bool _bound = false;

  /// Последнее опубликованное состояние: не спамим UI одинаковыми значениями.
  GamepadStatus _last = const GamepadStatus();

  StreamController<GamepadStatus> get _status =>
      _statusController ??= StreamController<GamepadStatus>.broadcast();

  @override
  Stream<GamepadInputKind> get inputs =>
      _inputs ??= gp.Gamepads.normalizedEvents.map(_normalize);

  @override
  Stream<GamepadStatus> get status {
    _bindConnectionEvents();
    return _status.stream;
  }

  @override
  Future<void> prime() async {
    try {
      final pads = await gp.Gamepads.list();
      if (pads.isEmpty) {
        // Пустой список — не ошибка, но в UI полезно видеть, что запрос
        // ушёл и устройств не нашли (а не что подписка вообще не работает).
        _publish(const GamepadStatus(note: 'list() не нашёл устройств'));
        return;
      }
      _publish(GamepadStatus(connected: true, name: pads.first.name));
    } catch (error) {
      // Платформы без реализации или сбой плагина — не фатально,
      // но причину показываем, иначе «геймпад не работает» остаётся
      // необъяснимым.
      _publish(GamepadStatus(note: 'плагин недоступен: $error'));
    }
  }

  /// Периодически перепрашивать список контроллеров.
  ///
  /// Решает случай «окно было не в фокусе на старте» (Windows):
  /// после активации окна следующий опрос подхватывает контроллер.
  void startPolling() {
    _pollTimer ??= Timer.periodic(pollInterval, (_) => prime());
  }

  /// События подключения плагина -> единый поток статуса.
  void _bindConnectionEvents() {
    if (_bound) return;
    _bound = true;
    try {
      gp.Gamepads.connectionEvents.listen(
        (event) => _publish(
          GamepadStatus(
            connected:
                event.type == gp.GamepadConnectionEventType.connected,
            name: event.name,
          ),
        ),
        onError: (_) {},
      );
    } catch (_) {
      // На платформах без реализации событий подключения нет.
    }
  }

  void _publish(GamepadStatus status) {
    if (status.connected == _last.connected &&
        status.name == _last.name &&
        status.note == _last.note) {
      return;
    }
    _last = status;
    _status.add(status);
  }

  /// Нормализованное событие плагина -> нейтральный [GamepadInputKind].
  static GamepadInputKind _normalize(gp.NormalizedGamepadEvent event) {
    return parseGamepadInput(
      button: event.button?.name,
      axis: event.axis?.name,
      value: event.value,
      deadZone: kGamepadDeadZone,
    );
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _inputs = null;
    _bound = false;
    _statusController?.close();
    _statusController = null;
  }
}

/// [GamepadSource] для тестов: события подаются вручную.
class FakeGamepadSource implements GamepadSource {
  final StreamController<GamepadInputKind> _controller =
      StreamController<GamepadInputKind>.broadcast();

  final StreamController<GamepadStatus> _statusController =
      StreamController<GamepadStatus>.broadcast();

  /// Смоделировать нажатие (например, GamepadInputKind.confirm).
  void emit(GamepadInputKind kind) => _controller.add(kind);

  /// Смоделировать подключение контроллера.
  void emitStatus(GamepadStatus status) => _statusController.add(status);

  @override
  Stream<GamepadInputKind> get inputs => _controller.stream;

  @override
  Stream<GamepadStatus> get status => _statusController.stream;

  @override
  Future<void> prime() async {}

  @override
  void dispose() {
    _controller.close();
    _statusController.close();
  }
}
