import 'package:flutter_test/flutter_test.dart';
import 'package:mwttt/controls.dart';

/// Проверка раскладок управления и скрытия подсказок на мобильных.
///
/// Модуль controls.dart намеренно не зависит от dart:io: проверку
/// платформы (Android/iOS) делает вызывающий код, а сюда передаёт
/// результат через onMobile. Поэтому тесты гоняются на любой ОС.
void main() {
  group('раскладка по типу устройства', () {
    test('без геймпада — клавиатурная раскладка', () {
      expect(
        layoutForDevice(hasGamepad: false),
        ControlLayout.keyboard,
      );
    });

    test('геймпад Microsoft (0x045E) — Xbox-раскладка', () {
      expect(
        layoutForDevice(hasGamepad: true, vendorId: 0x045E),
        ControlLayout.xbox,
      );
    });

    test('геймпад Sony (0x054C) — PlayStation-раскладка', () {
      expect(
        layoutForDevice(hasGamepad: true, vendorId: 0x054C),
        ControlLayout.playstation,
      );
    });

    test('неизвестный производитель — Xbox по умолчанию', () {
      expect(
        layoutForDevice(hasGamepad: true, vendorId: 0xFFFF),
        ControlLayout.xbox,
        reason: 'Xbox-раскладка совпадает с дефолтом для Windows-игр',
      );
    });

    test('геймпад без vendorId — Xbox по умолчанию', () {
      expect(
        layoutForDevice(hasGamepad: true),
        ControlLayout.xbox,
      );
    });
  });

  group('подписи по раскладке', () {
    test('клавиатура: стрелки, Enter, R, M', () {
      final hints = hintsFor(hasGamepad: false);
      expect(hints.move.label, 'Стрелки');
      expect(hints.confirm.label, 'Enter');
      expect(hints.restart.label, 'R');
      expect(hints.sound.label, 'M');
    });

    test('Xbox: крестовина, A, Menu, View', () {
      final hints = hintsFor(hasGamepad: true, vendorId: 0x045E);
      expect(hints.confirm.label, 'A');
      expect(hints.restart.label, 'Menu');
      expect(hints.sound.label, 'View');
      expect(hints.restart.icon, ControlIcon.xboxMenu);
    });

    test('PlayStation: крестовина, Крест, Options, Share', () {
      final hints = hintsFor(hasGamepad: true, vendorId: 0x054C);
      expect(hints.confirm.label, 'Крест');
      expect(hints.restart.label, 'Options');
      expect(hints.sound.label, 'Share');
      expect(hints.confirm.icon, ControlIcon.psCross);
    });

    test('wide-кнопки только у Menu/Options/View/Share', () {
      final hints = hintsFor(hasGamepad: true, vendorId: 0x045E);
      expect(hints.move.wide, isFalse);
      expect(hints.confirm.wide, isFalse);
      expect(hints.restart.wide, isTrue);
      expect(hints.sound.wide, isTrue);
    });

    test('все четыре действия присутствуют', () {
      final hints = hintsFor(hasGamepad: false);
      expect(hints.all.length, 4);
      expect(hints.all.map((h) => h.action),
          containsAll(<String>['move', 'confirm', 'restart', 'sound']));
    });
  });

  group('видимость подсказок', () {
    test('на десктопе с клавиатурой подсказки видны', () {
      final hints = hintsFor(hasGamepad: false);
      expect(hints.visible, isTrue);
    });

    test('на десктопе с геймпадом подсказки видны', () {
      final hints = hintsFor(hasGamepad: true, vendorId: 0x045E);
      expect(hints.visible, isTrue);
    });

    test('на мобильном (onMobile: true) подсказки скрыты', () {
      // Ровно тот случай, из-за которого на Android показывались
      // клавиатурные хоткеи, неактуальные для касания.
      final hints = hintsFor(hasGamepad: false, onMobile: true);
      expect(hints.visible, isFalse);
    });

    test('onMobile скрывает подсказки даже при подключённом геймпаде', () {
      final hints = hintsFor(hasGamepad: true, vendorId: 0x045E, onMobile: true);
      expect(hints.visible, isFalse);
    });

    test('onMobile по умолчанию false — обратная совместимость', () {
      final hints = ControlHints(
        layout: ControlLayout.keyboard,
        kind: InputKind.keyboard,
      );
      expect(hints.onMobile, isFalse);
      expect(hints.visible, isTrue);
    });
  });
}
