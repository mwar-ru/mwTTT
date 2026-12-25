/// Чистая логика разбора геймпада — без зависимостей от Flutter и плагинов.
///
/// События приходят из пакета gamepads (кроссплатформенный плагин), но здесь
/// они описываются своим нейтральным [GamepadInputKind], поэтому разбор
/// покрыт юнит-тестами и не требует реального контроллера.
library;

/// Нейтральное описание ввода геймпада.
enum GamepadInputKind {
  /// Крестовина: вверх, вниз, влево, вправо.
  dpadUp,
  dpadDown,
  dpadLeft,
  dpadRight,

  /// Левый стик пересёк мёртвую зону.
  stickLeft,
  stickRight,
  stickUp,
  stickDown,

  /// Левый стик вернулся в мёртвую зону (отпущен) — сигнал гасить автоповтор.
  stickNeutral,

  /// Кнопка подтверждения (Xbox X / DualSense квадрат).
  confirm,

  /// Кнопка отмены (Xbox B / DualSense круг).
  cancel,

  /// Options / Start.
  options,

  /// Звук вкл/выкл.
  select,

  /// Событие не распознано.
  unknown,
}

/// Разбор события геймпада в нейтральный [GamepadInputKind].
///
/// [button] — нормализованное имя кнопки (gamepads: 'a', 'b', 'x', 'y',
/// 'dpadUp', 'start', 'select', 'leftStick' ...); [axis] — нормализованное имя
/// оси ('leftStickX', 'leftStickY'); [value] — значение (кнопки 0.0/1.0,
/// оси -1.0..1.0). Оба имени могут быть null, если источник дал только одно из.
///
/// Возвращает [GamepadInputKind.unknown], если событие не является значимым:
/// нулевые значения кнопок, ось внутри мёртвой зоны или неизвестное имя.
GamepadInputKind parseGamepadInput({
  String? button,
  String? axis,
  double value = 0.0,
  double deadZone = kGamepadDeadZone,
}) {
  // Кнопка: значение 0.0 — это отпускание, игнорируем.
  if (button != null && value > 0.0) {
    switch (button) {
      case 'dpadUp':
        return GamepadInputKind.dpadUp;
      case 'dpadDown':
        return GamepadInputKind.dpadDown;
      case 'dpadLeft':
        return GamepadInputKind.dpadLeft;
      case 'dpadRight':
        return GamepadInputKind.dpadRight;
      case 'x': // Xbox X / DualSense квадрат
      case 'a': // Xbox A / DualSense крест (продублировано для удобства)
        return GamepadInputKind.confirm;
      case 'b':
        return GamepadInputKind.cancel;
      case 'start':
      case 'menu':
        return GamepadInputKind.options;
      case 'select':
      case 'view':
      case 'back':
        return GamepadInputKind.select;
      default:
        return GamepadInputKind.unknown;
    }
  }

  // Ось: значимо только отклонение за мёртвой зоной; возврат внутрь неё
  // отдаётся как [GamepadInputKind.stickNeutral], чтобы UI мог погасить
  // автоповтор при отпускании стика.
  if (axis != null) {
    final isStickAxis = axis == 'leftStickX' || axis == 'leftStickY';
    if (isStickAxis && value.abs() <= deadZone) {
      return GamepadInputKind.stickNeutral;
    }
    if (value.abs() > deadZone) {
      switch (axis) {
        case 'leftStickX':
          return value > 0
              ? GamepadInputKind.stickRight
              : GamepadInputKind.stickLeft;
        case 'leftStickY':
          // Конвенция gamepads: Down = -1, Up = +1.
          return value > 0
              ? GamepadInputKind.stickUp
              : GamepadInputKind.stickDown;
        default:
          return GamepadInputKind.unknown;
      }
    }
  }

  return GamepadInputKind.unknown;
}

/// Значимо ли нормализованное событие для watchdog'а потока.
///
/// Дрейф осей внутри мёртвой зоны ([GamepadInputKind.stickNeutral]) и
/// неразобранные события ([GamepadInputKind.unknown]) потоком не считаются:
/// периодический дрейф (например leftThumbstickX=0.0196) иначе маскировал
/// бы мёртвый слушатель Windows.Gaming.Input — молчание не фиксировалось
/// бы, а контроллер не пересоздавался.
bool isSignificantGamepadInput(GamepadInputKind kind) =>
    kind != GamepadInputKind.unknown && kind != GamepadInputKind.stickNeutral;

/// Стоит ли пересоздавать контроллеры по watchdog'у молчания.
///
/// Поток считается мёртвым, если события не было дольше [silenceMs]
/// (или не было ни одного и контроллер найден давно), и лимит
/// пересозданий [maxRespawns] ещё не исчерпан.
///
/// Если событий ещё не было ([lastEventMs] == null), молчание
/// отсчитывается от момента находки контроллера ([foundAtMs]):
/// сразу после подключения поток ещё не успел завёлся, и пересоздавать
/// контроллеры через 2 с нельзя — именно это убивало поток в 0.7.14.
bool shouldRespawnGamepads({
  required int? lastEventMs,
  required int nowMs,
  required int respawnCount,
  required int maxRespawns,
  required int silenceMs,
  int? foundAtMs,
}) {
  final effectiveLast = lastEventMs ?? foundAtMs;
  final silent = effectiveLast == null || nowMs - effectiveLast > silenceMs;
  return silent && respawnCount < maxRespawns;
}

/// Повторение при удержании стика: задержка первого срабатывания и интервал
/// далее. Подобрано по ощущению навигации по сетке 3x3.
const int kStickRepeatInitialDelayMs = 320;
const int kStickRepeatIntervalMs = 160;

/// Порог мёртвой зоны по умолчанию. Снижен с 0.6 до 0.15: на 0.6 стик
/// срабатывал только при отклонении > 60% (~19660/32767), а реальный ввод
/// (дрейф и лёгкие касания) терялся в зоне. 0.15 (~4900) — типичный порог
/// для Xbox/Steam: дрейф покоя ~400 всё ещё игнорируется.
const double kGamepadDeadZone = 0.15;

/// Состояние подключения контроллера.
///
/// Плагин gamepads сообщает об устройствах только через [Gamepads.onConnected],
/// а контроллеры, подключённые ДО запуска приложения, нужно дополнительно
/// запросить методом list. Без этого на Windows геймпад, включённый раньше
/// окна, выглядит «не работающим», хотя события потом приходят.
class GamepadStatus {
  const GamepadStatus({
    this.connected = false,
    this.name,
    this.note,
    this.vendorId,
  });

  /// Хотя бы один контроллер виден приложению.
  final bool connected;

  /// Имя контроллера так, как его называет ОС (может быть null).
  final String? name;

  /// Причина, по которой контроллер не найден (пустой list(), сбой плагина).
  ///
  /// Нужна для диагностики: без неё «геймпад не работает» неотличим от
  /// «подписка вообще не завелась», и починить такое по описанию нельзя.
  final String? note;

  /// Идентификатор производителя (Microsoft 0x045E, Sony 0x054C).
  ///
  /// Нужен для определения раскладки кнопок: Xbox и PlayStation различаются
  /// не только подписями, но и формой кнопок (буквы в кружках против символов).
  final int? vendorId;

  /// Короткая строка для интерфейса: по ней видно, дошёл ли контроллер
  /// до приложения вообще.
  String describe() {
    if (!connected) {
      final note = this.note;
      return note == null || note.isEmpty
          ? 'Геймпад: не найден'
          : 'Геймпад: $note';
    }
    final name = this.name;
    return name == null || name.isEmpty ? 'Геймпад: подключён' : 'Геймпад: $name';
  }
}
