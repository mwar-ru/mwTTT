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
  /// Плагин по своей документации сообщает об устройствах, подключённых
  /// ПОСЛЕ старта приложения; те, что были включены раньше, нужно получить
  /// методом list. Без вызова этого метода геймпад на Windows/Android
  /// может не появиться до первого переподключения.
  Future<void> prime();

  void dispose();
}

/// [GamepadSource] поверх пакета gamepads (Windows/Linux/Android и др.).
///
/// Плагин не инициализируется, пока никто не подписан на [inputs]:
/// в тестах и на платформах без контроллера это безопасно.
class PluginGamepadSource implements GamepadSource {
  Stream<GamepadInputKind>? _inputs;
  Stream<GamepadStatus>? _status;

  @override
  Stream<GamepadInputKind> get inputs {
    return _inputs ??= gp.Gamepads.normalizedEvents.map(_normalize);
  }

  /// Единый поток статуса: сюда идут и события подключения, и результат
  /// [prime]. Раньше status отдавал поток плагина, а prime писал в
  /// собственный контроллер — контроллер, включённый до запуска приложения,
  /// в UI не появлялся.
  @override
  Stream<GamepadStatus> get status {
    if (_status == null) {
      // События подключения привязываются при первом чтении потока.
      _bindConnectionEvents();
      _status = _statusController.stream;
    }
    return _status!;
  }

  final StreamController<GamepadStatus> _statusController =
      StreamController<GamepadStatus>.broadcast();

  @override
  Future<void> prime() async {
    try {
      // Устройства, подключённые до запуска приложения: плагин сообщает о
      // них только через connectionEvents, поэтому запрашиваем list().
      final pads = await gp.Gamepads.list();
      if (pads.isEmpty) return;
      final first = pads.first;
      _statusController.add(
        GamepadStatus(connected: true, name: first.name),
      );
    } catch (_) {
      // Платформы без реализации или отсутствие контроллера — не фатально.
    }
  }

  /// События подключения плагина -> [_statusController].
  void _bindConnectionEvents() {
    try {
      gp.Gamepads.connectionEvents.listen(
        (event) => _statusController.add(
          GamepadStatus(
            connected:
                event.type == gp.GamepadConnectionEventType.connected,
            name: event.name,
          ),
        ),
        onError: (_) {},
      );
    } catch (_) {
      // На платформах без реализации плагина событий подключения нет.
    }
  }

  /// Нормализованное событие плагина -> нейтральный [GamepadInputKind].
  ///
  /// Имена кнопок и осей у плагина совпадают со стандартной раскладкой
  /// Xbox (GamepadButton.x, GamepadAxis.leftStickX ...), поэтому разбор
  /// делегируется чистому [parseGamepadInput].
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
    // Подписка на normalizedEvents отписывается самим потоком плагина;
    // здесь закрывается только собственный контроллер статуса.
    _inputs = null;
    _status = null;
    _statusController.close();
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
