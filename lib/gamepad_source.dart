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

/// Поток нейтральных событий геймпада.
abstract class GamepadSource {
  /// Нейтрализованные нажатия кнопок и отклонения стиков.
  Stream<GamepadInputKind> get inputs;

  void dispose();
}

/// [GamepadSource] поверх пакета gamepads (Windows/Linux/Android и др.).
///
/// Плагин не инициализируется, пока никто не подписан на [inputs]:
/// в тестах и на платформах без контроллера это безопасно.
class PluginGamepadSource implements GamepadSource {
  Stream<GamepadInputKind>? _inputs;

  @override
  Stream<GamepadInputKind> get inputs {
    return _inputs ??= gp.Gamepads.normalizedEvents.map(_normalize);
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
    // отдельного ресурса здесь нет.
    _inputs = null;
  }
}

/// [GamepadSource] для тестов: события подаются вручную.
class FakeGamepadSource implements GamepadSource {
  final StreamController<GamepadInputKind> _controller =
      StreamController<GamepadInputKind>.broadcast();

  /// Смоделировать нажатие (например, GamepadInputKind.confirm).
  void emit(GamepadInputKind kind) => _controller.add(kind);

  @override
  Stream<GamepadInputKind> get inputs => _controller.stream;

  @override
  void dispose() => _controller.close();
}
