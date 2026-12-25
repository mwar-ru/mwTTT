/// Чистая логика перевода состояния XInput в нейтральный ввод.
///
/// Без зависимостей от FFI и Flutter: [XInputRawState] заполняется
/// [XInputNative] из `xinput*.dll`, а [diffXInputState] превращает два
/// последовательных опроса в события [GamepadInputKind] для UI. Логика
/// покрыта юнит-тестами и не требует реального контроллера.
library;

import 'gamepad.dart';

/// Сырое состояние контроллера XInput (XINPUT_GAMEPAD).
class XInputRawState {
  const XInputRawState({
    this.buttons = 0,
    this.leftTrigger = 0,
    this.rightTrigger = 0,
    this.leftStickX = 0,
    this.leftStickY = 0,
    this.rightStickX = 0,
    this.rightStickY = 0,
  });

  /// Биты кнопок (wButtons).
  final int buttons;

  /// Левый триггер, 0..255.
  final int leftTrigger;

  /// Правый триггер, 0..255.
  final int rightTrigger;

  /// Левый стик по X, -32768..32767 (вправо — положительно).
  final int leftStickX;

  /// Левый стик по Y, -32768..32767 (вверх — положительно).
  final int leftStickY;

  /// Правый стик по X, -32768..32767.
  final int rightStickX;

  /// Правый стик по Y, -32768..32767.
  final int rightStickY;

  bool get isNeutral =>
      buttons == 0 &&
      leftStickX == 0 &&
      leftStickY == 0 &&
      rightStickX == 0 &&
      rightStickY == 0;

  @override
  bool operator ==(Object other) =>
      other is XInputRawState &&
      other.buttons == buttons &&
      other.leftTrigger == leftTrigger &&
      other.rightTrigger == rightTrigger &&
      other.leftStickX == leftStickX &&
      other.leftStickY == leftStickY &&
      other.rightStickX == rightStickX &&
      other.rightStickY == rightStickY;

  @override
  int get hashCode => Object.hash(
        buttons,
        leftTrigger,
        rightTrigger,
        leftStickX,
        leftStickY,
        rightStickX,
        rightStickY,
      );

  @override
  String toString() =>
      'XInputRawState(buttons: 0x${buttons.toRadixString(16)}, '
      'leftStick: ($leftStickX, $leftStickY), '
      'rightStick: ($rightStickX, $rightStickY), '
      'triggers: ($leftTrigger, $rightTrigger))';
}

/// Возможности контроллера (XINPUT_CAPABILITIES).
class XInputCapabilitiesInfo {
  const XInputCapabilitiesInfo({
    this.type = 0,
    this.subtype = 0,
    this.flags = 0,
    this.buttons = 0,
  });

  /// Тип устройства (0 — геймпад).
  final int type;

  /// Подтип устройства (1 — Xbox 360, 2 — Xbox One и т.д.).
  final int subtype;

  /// Флаги возможностей (бит 0 — вибрация).
  final int flags;

  /// Биты кнопок из блока возможностей.
  final int buttons;
}

/// Биты кнопок XInput (wButtons).
const int xInputButtonDpadUp = 0x0001;
const int xInputButtonDpadDown = 0x0002;
const int xInputButtonDpadLeft = 0x0004;
const int xInputButtonDpadRight = 0x0008;
const int xInputButtonStart = 0x0010;
const int xInputButtonBack = 0x0020;
const int xInputButtonLeftThumb = 0x0040;
const int xInputButtonRightThumb = 0x0080;
const int xInputButtonLeftShoulder = 0x0100;
const int xInputButtonRightShoulder = 0x0200;
const int xInputButtonA = 0x1000;
const int xInputButtonB = 0x2000;
const int xInputButtonX = 0x4000;
const int xInputButtonY = 0x8000;

/// Разбор сырого буфера XINPUT_STATE по байтам (little-endian).
///
/// Читаем напрямую из буфера, минуя вложенную FFI-структуру: раскладка
/// фиксированная (dwPacketNumber 4, wButtons 2, триггеры по 1, стики по 2),
/// поэтому чтение байтами надёжнее и не зависит от выравнивания вложенных
/// Packed-структур.
XInputRawState parseXInputStateBytes(List<int> bytes) {
  int u16(int offset) => bytes[offset] | (bytes[offset + 1] << 8);
  int i16(int offset) {
    final value = u16(offset);
    return value >= 0x8000 ? value - 0x10000 : value;
  }
  return XInputRawState(
    buttons: u16(4),
    leftTrigger: bytes[6],
    rightTrigger: bytes[7],
    leftStickX: i16(8),
    leftStickY: i16(10),
    rightStickX: i16(12),
    rightStickY: i16(14),
  );
}

/// Разбор буфера XINPUT_CAPABILITIES по байтам (little-endian).
///
/// type 0, subtype 1, flags 2..3, затем блок XINPUT_GAMEPAD: wButtons 4..5.
XInputCapabilitiesInfo parseXInputCapabilitiesBytes(List<int> bytes) {
  return XInputCapabilitiesInfo(
    type: bytes[0],
    subtype: bytes[1],
    flags: bytes[2] | (bytes[3] << 8),
    buttons: bytes[4] | (bytes[5] << 8),
  );
}

/// Направление оси: -1, 0 или 1 с учётом мёртвой зоны.
int _axisDirection(int raw, double deadZone) {
  final value = raw / 32767.0;
  if (value.abs() <= deadZone) return 0;
  return value > 0 ? 1 : -1;
}

/// Разница двух последовательных состояний XInput.
///
/// Кнопки — только по фронту (нажатие), удержание не повторяется. Левый
/// стик — только на смене направления: при удержании события не
/// дублируются (UI сам держит автоповтор), а возврат в мёртвую зону
/// отдаётся как [GamepadInputKind.stickNeutral] один раз.
///
/// [prev] == null — первый опрос после подключения: все зажатые кнопки
/// и отклонённый стик считаются новыми.
List<GamepadInputKind> diffXInputState(
  XInputRawState? prev,
  XInputRawState curr, {
  double deadZone = kGamepadDeadZone,
}) {
  final kinds = <GamepadInputKind>[];
  final pressed = prev == null ? curr.buttons : curr.buttons & ~prev.buttons;

  if (pressed & xInputButtonDpadUp != 0) {
    kinds.add(GamepadInputKind.dpadUp);
  }
  if (pressed & xInputButtonDpadDown != 0) {
    kinds.add(GamepadInputKind.dpadDown);
  }
  if (pressed & xInputButtonDpadLeft != 0) {
    kinds.add(GamepadInputKind.dpadLeft);
  }
  if (pressed & xInputButtonDpadRight != 0) {
    kinds.add(GamepadInputKind.dpadRight);
  }
  if (pressed & xInputButtonStart != 0) {
    kinds.add(GamepadInputKind.options);
  }
  if (pressed & xInputButtonBack != 0) {
    kinds.add(GamepadInputKind.select);
  }
  if (pressed & xInputButtonA != 0 || pressed & xInputButtonX != 0) {
    kinds.add(GamepadInputKind.confirm);
  }
  if (pressed & xInputButtonB != 0) {
    kinds.add(GamepadInputKind.cancel);
  }
  // Y, плечи, нажатия стиков и триггеры игре не нужны — игнорируем.

  final prevXDir = prev == null ? 0 : _axisDirection(prev.leftStickX, deadZone);
  final prevYDir = prev == null ? 0 : _axisDirection(prev.leftStickY, deadZone);
  final currXDir = _axisDirection(curr.leftStickX, deadZone);
  final currYDir = _axisDirection(curr.leftStickY, deadZone);

  if (currXDir != prevXDir) {
    if (currXDir > 0) {
      kinds.add(GamepadInputKind.stickRight);
    } else if (currXDir < 0) {
      kinds.add(GamepadInputKind.stickLeft);
    }
  }
  if (currYDir != prevYDir) {
    if (currYDir > 0) {
      kinds.add(GamepadInputKind.stickUp);
    } else if (currYDir < 0) {
      kinds.add(GamepadInputKind.stickDown);
    }
  }
  // Нейтраль — только при переходе «что-то отклонено» -> «всё в зоне»,
  // и только один раз: иначе UI гасил бы автоповтор при смене оси.
  if ((prevXDir != 0 || prevYDir != 0) && currXDir == 0 && currYDir == 0) {
    kinds.add(GamepadInputKind.stickNeutral);
  }
  return kinds;
}
