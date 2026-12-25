import 'package:flutter_test/flutter_test.dart';
import 'package:mwttt/gamepad.dart';

void main() {
/// Watchdog молчания потока: решение о пересоздании контроллеров.
group('shouldRespawnGamepads', () {
  test('нет ни одного события — пересоздаём', () {
    expect(
      shouldRespawnGamepads(
        lastEventMs: null,
        nowMs: 1000,
        respawnCount: 0,
        maxRespawns: 3,
        silenceMs: 10000,
      ),
      isTrue,
    );
  });

  test('событие было недавно — поток жив, не пересоздаём', () {
    expect(
      shouldRespawnGamepads(
        lastEventMs: 9000,
        nowMs: 10000,
        respawnCount: 0,
        maxRespawns: 3,
        silenceMs: 10000,
      ),
      isFalse,
    );
  });

  test('молчание дольше порога — пересоздаём', () {
    expect(
      shouldRespawnGamepads(
        lastEventMs: 1000,
        nowMs: 11001,
        respawnCount: 1,
        maxRespawns: 3,
        silenceMs: 10000,
      ),
      isTrue,
    );
  });

  test('лимит пересозданий исчерпан — не трогаем', () {
    expect(
      shouldRespawnGamepads(
        lastEventMs: null,
        nowMs: 1000,
        respawnCount: 3,
        maxRespawns: 3,
        silenceMs: 10000,
      ),
      isFalse,
    );
  });

  test('событий ещё нет, но контроллер только что найден — не пересоздаём', () {
    // Лог 0.7.14: единственное событие было дрейфом оси 0.0117, метка
    // осталась null, и watchdog пересоздавал контроллеры каждые 2 с.
    // Молчание без событий отсчитывается от находки, а не от старта.
    expect(
      shouldRespawnGamepads(
        lastEventMs: null,
        nowMs: 2000,
        respawnCount: 0,
        maxRespawns: 3,
        silenceMs: 10000,
        foundAtMs: 1000,
      ),
      isFalse,
    );
  });

  test('контроллер найден давно и событий не было — пересоздаём', () {
    expect(
      shouldRespawnGamepads(
        lastEventMs: null,
        nowMs: 12001,
        respawnCount: 0,
        maxRespawns: 3,
        silenceMs: 10000,
        foundAtMs: 1000,
      ),
      isTrue,
    );
  });
});

group('isSignificantGamepadInput', () {
  test('дрейф и неразобранное — не значимы', () {
    expect(isSignificantGamepadInput(GamepadInputKind.stickNeutral), isFalse);
    expect(isSignificantGamepadInput(GamepadInputKind.unknown), isFalse);
  });

  test('нажатия и выход за мёртвую зону — значимы', () {
    expect(isSignificantGamepadInput(GamepadInputKind.dpadUp), isTrue);
    expect(isSignificantGamepadInput(GamepadInputKind.confirm), isTrue);
    expect(isSignificantGamepadInput(GamepadInputKind.stickRight), isTrue);
  });
});

  group('крестовина', () {
    test('нажатие dpad распознаётся', () {
      expect(
        parseGamepadInput(button: 'dpadUp', value: 1.0),
        GamepadInputKind.dpadUp,
      );
      expect(
        parseGamepadInput(button: 'dpadDown', value: 1.0),
        GamepadInputKind.dpadDown,
      );
      expect(
        parseGamepadInput(button: 'dpadLeft', value: 1.0),
        GamepadInputKind.dpadLeft,
      );
      expect(
        parseGamepadInput(button: 'dpadRight', value: 1.0),
        GamepadInputKind.dpadRight,
      );
    });

    test('отпускание кнопки (value 0.0) игнорируется', () {
      expect(
        parseGamepadInput(button: 'dpadUp', value: 0.0),
        GamepadInputKind.unknown,
      );
    });
  });

  group('левый стик', () {
    test('выход за мёртвую зону даёт направление', () {
      expect(
        parseGamepadInput(axis: 'leftStickX', value: 0.9),
        GamepadInputKind.stickRight,
      );
      expect(
        parseGamepadInput(axis: 'leftStickX', value: -0.9),
        GamepadInputKind.stickLeft,
      );
      // Конвенция gamepads: Down = -1, Up = +1.
      expect(
        parseGamepadInput(axis: 'leftStickY', value: -0.9),
        GamepadInputKind.stickDown,
      );
      expect(
        parseGamepadInput(axis: 'leftStickY', value: 0.9),
        GamepadInputKind.stickUp,
      );
    });

    test('дрейдж внутри мёртвой зоны не даёт направления', () {
      // Значение остаётся в мёртвой зоне, поэтому курсором это двигать не
      // должно: возвращается stickNeutral (сигнал «стика нет»), а не
      // stickLeft/stickRight/stickUp/stickDown.
      for (final kind in <GamepadInputKind>[
        parseGamepadInput(axis: 'leftStickX', value: 0.1),
        parseGamepadInput(axis: 'leftStickX', value: -0.1),
        parseGamepadInput(axis: 'leftStickY', value: 0.14),
        parseGamepadInput(axis: 'leftStickY', value: -0.14),
      ]) {
        expect(
          kind,
          anyOf(GamepadInputKind.stickNeutral, GamepadInputKind.unknown),
          reason: 'дрейдж $kind не должен двигать курсор',
        );
      }
    });

    test('порог мёртвой зоны настраивается', () {
      expect(
        parseGamepadInput(
          axis: 'leftStickX',
          value: 0.5,
          deadZone: 0.4,
        ),
        GamepadInputKind.stickRight,
      );
    });

    test('правый стик не управляется игрой', () {
      expect(
        parseGamepadInput(axis: 'rightStickX', value: 0.95),
        GamepadInputKind.unknown,
      );
    });

    test('возврат стика в мёртвую зону даёт stickNeutral', () {
      expect(
        parseGamepadInput(axis: 'leftStickX', value: 0.0),
        GamepadInputKind.stickNeutral,
        reason: 'по этому событию UI гасит автоповтор',
      );
      expect(
        parseGamepadInput(axis: 'leftStickY', value: 0.1),
        GamepadInputKind.stickNeutral,
      );
    });
  });

  group('кнопки', () {
    test('X (Xbox) и A (DualSense крест) — подтверждение хода', () {
      expect(
        parseGamepadInput(button: 'x', value: 1.0),
        GamepadInputKind.confirm,
      );
      expect(
        parseGamepadInput(button: 'a', value: 1.0),
        GamepadInputKind.confirm,
      );
    });

    test('start/options — новая партия', () {
      expect(
        parseGamepadInput(button: 'start', value: 1.0),
        GamepadInputKind.options,
      );
      expect(
        parseGamepadInput(button: 'menu', value: 1.0),
        GamepadInputKind.options,
      );
    });

    test('back/select — переключение звука', () {
      expect(
        parseGamepadInput(button: 'back', value: 1.0),
        GamepadInputKind.select,
      );
      expect(
        parseGamepadInput(button: 'view', value: 1.0),
        GamepadInputKind.select,
      );
    });

    test('B/круг — отмена', () {
      expect(
        parseGamepadInput(button: 'b', value: 1.0),
        GamepadInputKind.cancel,
      );
    });

    test('неизвестная кнопка не даёт команды', () {
      expect(
        parseGamepadInput(button: 'touchpad', value: 1.0),
        GamepadInputKind.unknown,
      );
      expect(parseGamepadInput(), GamepadInputKind.unknown);
      expect(
        parseGamepadInput(button: null, axis: null, value: 1.0),
        GamepadInputKind.unknown,
      );
    });
  });

  test('константы автоповтора заданы разумно', () {
    expect(kStickRepeatInitialDelayMs, greaterThan(0));
    expect(kStickRepeatIntervalMs, greaterThan(0));
    expect(
      kStickRepeatIntervalMs,
      lessThan(kStickRepeatInitialDelayMs),
      reason: 'интервал повтора должен быть короче задержки',
    );
    expect(kGamepadDeadZone, greaterThan(0.0));
    expect(kGamepadDeadZone, lessThan(1.0));
  });
}
