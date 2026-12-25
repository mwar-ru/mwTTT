import 'package:flutter_test/flutter_test.dart';
import 'package:mwttt/gamepad.dart';
import 'package:mwttt/xinput.dart';
import 'package:mwttt/xinput_native.dart';
import 'package:mwttt/xinput_source.dart';

XInputRawState _state({
  int buttons = 0,
  int leftStickX = 0,
  int leftStickY = 0,
}) {
  return XInputRawState(
    buttons: buttons,
    leftStickX: leftStickX,
    leftStickY: leftStickY,
  );
}

void main() {
  group('diffXInputState: кнопки', () {
    test('A и X — confirm, B — cancel', () {
      expect(
        diffXInputState(null, _state(buttons: xInputButtonA)),
        [GamepadInputKind.confirm],
      );
      expect(
        diffXInputState(null, _state(buttons: xInputButtonX)),
        [GamepadInputKind.confirm],
      );
      expect(
        diffXInputState(null, _state(buttons: xInputButtonB)),
        [GamepadInputKind.cancel],
      );
    });

    test('крестовина, Start и Back', () {
      expect(
        diffXInputState(null, _state(buttons: xInputButtonDpadUp)),
        [GamepadInputKind.dpadUp],
      );
      expect(
        diffXInputState(null, _state(buttons: xInputButtonDpadDown)),
        [GamepadInputKind.dpadDown],
      );
      expect(
        diffXInputState(null, _state(buttons: xInputButtonDpadLeft)),
        [GamepadInputKind.dpadLeft],
      );
      expect(
        diffXInputState(null, _state(buttons: xInputButtonDpadRight)),
        [GamepadInputKind.dpadRight],
      );
      expect(
        diffXInputState(null, _state(buttons: xInputButtonStart)),
        [GamepadInputKind.options],
      );
      expect(
        diffXInputState(null, _state(buttons: xInputButtonBack)),
        [GamepadInputKind.select],
      );
    });

    test('удержание не повторяется: только фронт', () {
      const held = XInputRawState(buttons: xInputButtonA);
      expect(diffXInputState(null, held), [GamepadInputKind.confirm]);
      expect(diffXInputState(held, held), isEmpty);
    });

    test('отпускание не даёт события', () {
      const pressed = XInputRawState(buttons: xInputButtonA);
      const released = XInputRawState();
      expect(diffXInputState(pressed, released), isEmpty);
    });

    test('Y и плечи игнорируются', () {
      expect(
        diffXInputState(
          null,
          _state(buttons: xInputButtonY | xInputButtonLeftShoulder),
        ),
        isEmpty,
      );
    });

    test('несколько нажатий за один опрос — все события', () {
      expect(
        diffXInputState(
          null,
          _state(buttons: xInputButtonDpadUp | xInputButtonA),
        ),
        [GamepadInputKind.dpadUp, GamepadInputKind.confirm],
      );
    });
  });

  group('diffXInputState: левый стик', () {
    test('выход за мёртвую зону даёт направление, +Y — вверх', () {
      expect(
        diffXInputState(null, _state(leftStickX: 32767)),
        [GamepadInputKind.stickRight],
      );
      expect(
        diffXInputState(null, _state(leftStickX: -32768)),
        [GamepadInputKind.stickLeft],
      );
      expect(
        diffXInputState(null, _state(leftStickY: 32767)),
        [GamepadInputKind.stickUp],
      );
      expect(
        diffXInputState(null, _state(leftStickY: -32768)),
        [GamepadInputKind.stickDown],
      );
    });

    test('внутри мёртвой зоны — тишина', () {
      // 4000/32767 ≈ 0.12 < 0.15 (kGamepadDeadZone): дрейф покоя тихий.
      expect(diffXInputState(null, _state(leftStickX: 4000)), isEmpty);
      expect(diffXInputState(null, _state(leftStickY: -4000)), isEmpty);
    });

    test('умеренное отклонение за зоной даёт направление', () {
      // 6000/32767 ≈ 0.18 > 0.15: раньше при пороге 0.6 это терялось.
      expect(
        diffXInputState(null, _state(leftStickX: 6000)),
        [GamepadInputKind.stickRight],
      );
      expect(
        diffXInputState(null, _state(leftStickY: -6000)),
        [GamepadInputKind.stickDown],
      );
    });

    test('удержание в отклонённом состоянии не дублируется', () {
      const held = XInputRawState(leftStickX: 30000);
      expect(diffXInputState(null, held), [GamepadInputKind.stickRight]);
      expect(diffXInputState(held, held), isEmpty);
      expect(
        diffXInputState(held, _state(leftStickX: 32767)),
        isEmpty,
        reason: 'движение внутри зоны уже отклонённого стика — не событие',
      );
    });

    test('переход влево-вправо — отдельное событие', () {
      expect(
        diffXInputState(
          _state(leftStickX: -32768),
          _state(leftStickX: 32767),
        ),
        [GamepadInputKind.stickRight],
      );
    });

    test('возврат в мёртвую зону — нейтраль один раз', () {
      const held = XInputRawState(leftStickX: 32767);
      expect(
        diffXInputState(held, _state()),
        [GamepadInputKind.stickNeutral],
      );
      expect(diffXInputState(_state(), _state()), isEmpty);
    });

    test('смена оси без нейтрали не даёт ложного stickNeutral', () {
      expect(
        diffXInputState(
          _state(leftStickX: 32767),
          _state(leftStickY: 32767),
        ),
        [GamepadInputKind.stickUp],
        reason: 'стим ещё отклонён — нейтраль только когда всё в зоне',
      );
    });
  });

  group('parseXInputStateBytes', () {
    test('кнопки, триггеры и стики читаются по фиксированным оффсетам', () {
      // dwPacketNumber 1, wButtons A|B, триггеры 10/20, левый стик (1000, -1000).
      final bytes = [
        1, 0, 0, 0, // dwPacketNumber
        0x00, 0x30, // wButtons = 0x3000 (A|B)
        10, 20, // триггеры
        0xE8, 0x03, // leftStickX = 1000
        0x18, 0xFC, // leftStickY = -1000
        0, 0, 0, 0, // правый стик нейтрален
      ];
      final state = parseXInputStateBytes(bytes);
      expect(state.buttons, 0x3000);
      expect(state.leftTrigger, 10);
      expect(state.rightTrigger, 20);
      expect(state.leftStickX, 1000);
      expect(state.leftStickY, -1000);
      expect(state.rightStickX, 0);
    });

    test('отрицательные значения стиков восстанавливаются из int16', () {
      final bytes = List<int>.filled(16, 0);
      bytes[8] = 0x00;
      bytes[9] = 0x80; // -32768
      bytes[10] = 0xFF;
      bytes[11] = 0x7F; // 32767
      final state = parseXInputStateBytes(bytes);
      expect(state.leftStickX, -32768);
      expect(state.leftStickY, 32767);
    });
  });

  group('parseXInputCapabilitiesBytes', () {
    test('тип, подтип, флаги и кнопки', () {
      final bytes = [0, 1, 0x01, 0x00, 0x00, 0x10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
      final caps = parseXInputCapabilitiesBytes(bytes);
      expect(caps.type, 0);
      expect(caps.subtype, 1);
      expect(caps.flags, 1);
      expect(caps.buttons, 0x1000);
    });
  });

  group('XInputGamepadSource.pollOnce', () {
    test('подключение: статус connected, ввод эмиттится', () async {
      final backend = _FakeBackend();
      final source = XInputGamepadSource(backend: backend);
      addTearDown(source.dispose);

      final kinds = <GamepadInputKind>[];
      final statuses = <GamepadStatus>[];
      source.inputs.listen(kinds.add);
      source.status.listen(statuses.add);

      backend.states[0] = _state(buttons: xInputButtonA);
      source.pollOnce();
      await Future<void>.delayed(Duration.zero);

      expect(kinds, [GamepadInputKind.confirm]);
      expect(statuses.single.connected, isTrue);
      expect(statuses.single.name, 'XInput слот 0');
    });

    test('нет контроллера — статус не подключён', () async {
      final backend = _FakeBackend();
      final source = XInputGamepadSource(backend: backend);
      addTearDown(source.dispose);

      final statuses = <GamepadStatus>[];
      source.status.listen(statuses.add);

      source.pollOnce();
      await Future<void>.delayed(Duration.zero);

      expect(statuses.single.connected, isFalse);
      expect(statuses.single.note, contains('XInput'));
    });

    test('отключение гасит статус и сбрасывает предыдущее состояние', () async {
      final backend = _FakeBackend();
      final source = XInputGamepadSource(backend: backend);
      addTearDown(source.dispose);

      final kinds = <GamepadInputKind>[];
      final statuses = <GamepadStatus>[];
      source.inputs.listen(kinds.add);
      source.status.listen(statuses.add);

      backend.states[0] = _state(buttons: xInputButtonA);
      source.pollOnce();
      backend.states.remove(0);
      source.pollOnce();
      // Снова подключили: A уже зажата, но это «первый опрос» — фронт.
      backend.states[0] = _state(buttons: xInputButtonA);
      source.pollOnce();
      await Future<void>.delayed(Duration.zero);

      expect(kinds, [GamepadInputKind.confirm, GamepadInputKind.confirm]);
      expect(statuses[1].connected, isFalse);
      expect(statuses.last.connected, isTrue);
    });

    test('статус дедуплицируется при повторном опросе', () async {
      final backend = _FakeBackend();
      final source = XInputGamepadSource(backend: backend);
      addTearDown(source.dispose);

      final statuses = <GamepadStatus>[];
      source.status.listen(statuses.add);

      backend.states[0] = _state();
      source.pollOnce();
      source.pollOnce();
      source.pollOnce();
      await Future<void>.delayed(Duration.zero);

      expect(statuses, hasLength(1));
    });
  });
}

/// Фейк XInput без железа: состояния задаются напрямую.
class _FakeBackend implements XInputBackend {
  final Map<int, XInputRawState> states = <int, XInputRawState>{};

  bool disposed = false;

  @override
  XInputRawState? getState(int slot) => states[slot];

  @override
  XInputCapabilitiesInfo? getCapabilities(int slot) =>
      states.containsKey(slot)
          ? const XInputCapabilitiesInfo(type: 0, subtype: 1)
          : null;

  @override
  void dispose() => disposed = true;
}