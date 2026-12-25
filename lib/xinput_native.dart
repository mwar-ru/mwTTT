/// FFI-обвязка XInput (xinput1_4.dll) для Windows.
///
/// XInput — API Microsoft для Xbox-совместимых контроллеров. Steam
/// виртуализирует DualSense именно через XInput, поэтому это единственный
/// канал, по которому виртуальный Xbox отдаёт актуальный ввод:
/// Windows.Gaming.Input (плагин gamepads) такой ввод не получает и поток
/// молчит после первого события (логи 0.6.8–0.7.16).
///
/// Загрузка DLL идёт по цепочке xinput1_4 → xinput9_1_0 → xinput1_3:
/// первая — современная, последняя — для старых систем. Если ни одна не
/// загружается, [XInputNative.tryCreate] возвращает null, и вызывающий код
/// откатывается на плагин gamepads.
library;

import 'dart:ffi' as ffi;
import 'package:ffi/ffi.dart' as ffi_pkg;

import 'xinput.dart';

/// Абстракция над нативным XInput: позволяет тестировать
/// [XInputGamepadSource] без железа через фейк.
abstract class XInputBackend {
  /// Состояние слота [slot] (0..3), либо null, если контроллер не подключён
  /// или XInput вернул ошибку.
  XInputRawState? getState(int slot);

  /// Возможности контроллера в слоте [slot], либо null.
  XInputCapabilitiesInfo? getCapabilities(int slot);

  /// Освободить нативные ресурсы (буферы calloc).
  void dispose();
}

/// Коды возврата XInput.
const int xInputErrorSuccess = 0;
const int xInputErrorDeviceNotConnected = 1167;
const int xInputErrorGenFailure = 31;

/// Сколько слотов контроллеров поддерживает XInput.
const int xInputMaxSlots = 4;

@ffi.Packed(1)
abstract class XInputGamepad extends ffi.Struct {
  @ffi.Uint16()
  external int wButtons;

  @ffi.Uint8()
  external int bLeftTrigger;

  @ffi.Uint8()
  external int bRightTrigger;

  @ffi.Int16()
  external int sThumbLX;

  @ffi.Int16()
  external int sThumbLY;

  @ffi.Int16()
  external int sThumbRX;

  @ffi.Int16()
  external int sThumbRY;
}

@ffi.Packed(1)
abstract class XInputState extends ffi.Struct {
  @ffi.Uint32()
  external int dwPacketNumber;

  external XInputGamepad gamepad;
}

@ffi.Packed(1)
abstract class XInputCapabilities extends ffi.Struct {
  @ffi.Uint8()
  external int type;

  @ffi.Uint8()
  external int subtype;

  @ffi.Uint16()
  external int flags;

  external XInputGamepad gamepad;

  @ffi.Uint16()
  external int wLeftMotorSpeed;

  @ffi.Uint16()
  external int wRightMotorSpeed;
}

typedef _XInputGetStateNative = ffi.Uint32 Function(
  ffi.Uint32 dwUser,
  ffi.Pointer<XInputState> pState,
);
typedef _XInputGetStateDart = int Function(
  int dwUser,
  ffi.Pointer<XInputState> pState,
);

typedef _XInputGetCapabilitiesNative = ffi.Uint32 Function(
  ffi.Uint32 dwUser,
  ffi.Uint32 flags,
  ffi.Pointer<XInputCapabilities> pCapabilities,
);
typedef _XInputGetCapabilitiesDart = int Function(
  int dwUser,
  int flags,
  ffi.Pointer<XInputCapabilities> pCapabilities,
);

/// Реализация [XInputBackend] поверх xinput*.dll через FFI.
class XInputNative implements XInputBackend {
  XInputNative._(
    this._getState,
    this._getCapabilities,
    this._stateBuffers,
    this._capabilityBuffers,
  );

  final _XInputGetStateDart _getState;
  final _XInputGetCapabilitiesDart _getCapabilities;

  /// Переиспользуемые буферы: один XINPUT_STATE на слот. Выделяются один раз
  /// при создании и освобождаются в [dispose] — иначе каждый опрос (8 мс)
  /// утекал бы памятью.
  final List<ffi.Pointer<ffi.Uint8>> _stateBuffers;
  final List<ffi.Pointer<ffi.Uint8>> _capabilityBuffers;

  bool _disposed = false;

  /// Загрузить XInput и создать бэкенд, либо null, если DLL недоступна.
  static XInputNative? tryCreate() {
    for (final dllName in const [
      'xinput1_4.dll',
      'xinput9_1_0.dll',
      'xinput1_3.dll',
    ]) {
      try {
        final lib = ffi.DynamicLibrary.open(dllName);
        final getState = lib.lookupFunction<
          _XInputGetStateNative,
          _XInputGetStateDart>(
          'XInputGetState',
        );
        final getCapabilities = lib.lookupFunction<
          _XInputGetCapabilitiesNative,
          _XInputGetCapabilitiesDart>(
          'XInputGetCapabilities',
        );
        return XInputNative._(
          getState,
          getCapabilities,
          List<ffi.Pointer<ffi.Uint8>>.generate(
            xInputMaxSlots,
            (_) => ffi_pkg.calloc<ffi.Uint8>(ffi.sizeOf<XInputState>()),
          ),
          List<ffi.Pointer<ffi.Uint8>>.generate(
            xInputMaxSlots,
            // +8 байт запаса: размер XINPUT_CAPABILITIES в разных SDK
            // округляется по-разному, читать первые поля безопасно.
            (_) =>
                ffi_pkg.calloc<ffi.Uint8>(ffi.sizeOf<XInputCapabilities>() + 8),
          ),
        );
      } on ArgumentError {
        // DLL не найдена или экспорт отсутствует — пробуем следующую.
        continue;
      }
    }
    return null;
  }

  @override
  XInputRawState? getState(int slot) {
    if (slot < 0 || slot >= xInputMaxSlots || _disposed) return null;
    final buffer = _stateBuffers[slot];
    final result = _getState(slot, buffer.cast<XInputState>());
    if (result != xInputErrorSuccess) return null;
    final pad = buffer.cast<XInputState>().ref.gamepad;
    return XInputRawState(
      buttons: pad.wButtons,
      leftTrigger: pad.bLeftTrigger,
      rightTrigger: pad.bRightTrigger,
      leftStickX: pad.sThumbLX,
      leftStickY: pad.sThumbLY,
      rightStickX: pad.sThumbRX,
      rightStickY: pad.sThumbRY,
    );
  }

  @override
  XInputCapabilitiesInfo? getCapabilities(int slot) {
    if (slot < 0 || slot >= xInputMaxSlots || _disposed) return null;
    final buffer = _capabilityBuffers[slot];
    final result = _getCapabilities(slot, 0, buffer.cast<XInputCapabilities>());
    if (result != xInputErrorSuccess) return null;
    final caps = buffer.cast<XInputCapabilities>().ref;
    return XInputCapabilitiesInfo(
      type: caps.type,
      subtype: caps.subtype,
      flags: caps.flags,
      buttons: caps.gamepad.wButtons,
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final buffer in [..._stateBuffers, ..._capabilityBuffers]) {
      ffi_pkg.calloc.free(buffer);
    }
  }
}
