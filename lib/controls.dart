/// Тип активного устройства ввода.
///
/// Определяется в рантайме: подключённый геймпад переводит подсказки
/// в игровую раскладку, отключённый — обратно на клавиатуру.
enum InputKind { mouse, keyboard, gamepad }

/// Раскладка кнопок, которую показываем пользователю.
///
/// Xbox и PlayStation различаются не только подписями, но и формой
/// кнопок (буквы в кружках против символов), поэтому пиктограммы
/// живут в [controlIcons] и зависят от этой раскладки.
enum ControlLayout { keyboard, xbox, playstation }

/// Описание одного действия для конкретной раскладки.
///
/// [label] — текст под подписью, [icon] — ключ пиктограммы из
/// [ControlIcon], [wide] — рисовать широкую кнопку (Start/Back).
class ControlHint {
  const ControlHint({
    required this.action,
    required this.label,
    required this.icon,
    this.wide = false,
  });

  /// Идентификатор действия (move, confirm, restart, sound).
  final String action;

  /// Подпись для показа пользователю.
  final String label;

  /// Ключ пиктограммы. `null` — рисовать только текст.
  final ControlIcon? icon;

  /// Широкая кнопка (Start, Back) вместо круглой.
  final bool wide;
}

/// Подсказки управления для всех действий игры.
///
/// На мобильных устройствах подсказки не показываются вовсе —
/// там есть касание, а клавиатура и геймпад отсутствуют.
class ControlHints {
  const ControlHints({
    required this.layout,
    required this.kind,
    this.onMobile = false,
  });

  final ControlLayout layout;
  final InputKind kind;

  /// Мобильная платформа (Android/iOS): подсказки не нужны вовсе.
  ///
  /// Поле, а не Platform внутри класса — так модуль остаётся чистым Dart
  /// и тестируется без dart:io. Значение передаёт вызывающая сторона
  /// (см. hintsFor).
  final bool onMobile;

  /// Показывать ли подсказки вообще.
  ///
  /// На телефоне и планшете — нет: только касание, ничего объяснять
  /// не нужно, а место под подписями занимает игровое поле.
  bool get visible {
    if (onMobile) return false;
    return kind != InputKind.mouse || layout != ControlLayout.keyboard;
  }

  /// Все подсказки в порядке отображения.
  List<ControlHint> get all => [
        move,
        confirm,
        restart,
        sound,
      ];

  /// Перемещение курсора по полю.
  ControlHint get move => switch (layout) {
        ControlLayout.keyboard => const ControlHint(
            action: 'move',
            label: 'Стрелки',
            icon: ControlIcon.arrows,
          ),
        ControlLayout.xbox => const ControlHint(
            action: 'move',
            label: 'Крестовина',
            icon: ControlIcon.dpad,
          ),
        ControlLayout.playstation => const ControlHint(
            action: 'move',
            label: 'Крестовина',
            icon: ControlIcon.dpad,
          ),
      };

  /// Подтверждение хода.
  ControlHint get confirm => switch (layout) {
        ControlLayout.keyboard => const ControlHint(
            action: 'confirm',
            label: 'Enter',
            icon: ControlIcon.keyEnter,
          ),
        ControlLayout.xbox => const ControlHint(
            action: 'confirm',
            label: 'A',
            icon: ControlIcon.xboxA,
          ),
        ControlLayout.playstation => const ControlHint(
            action: 'confirm',
            label: 'Крест',
            icon: ControlIcon.psCross,
          ),
      };

  /// Новая партия.
  ControlHint get restart => switch (layout) {
        ControlLayout.keyboard => const ControlHint(
            action: 'restart',
            label: 'R',
            icon: ControlIcon.keyR,
          ),
        ControlLayout.xbox => const ControlHint(
            action: 'restart',
            label: 'Menu',
            icon: ControlIcon.xboxMenu,
            wide: true,
          ),
        ControlLayout.playstation => const ControlHint(
            action: 'restart',
            label: 'Options',
            icon: ControlIcon.psOptions,
            wide: true,
          ),
      };

  /// Включение и выключение звука.
  ControlHint get sound => switch (layout) {
        ControlLayout.keyboard => const ControlHint(
            action: 'sound',
            label: 'M',
            icon: ControlIcon.keyM,
          ),
        ControlLayout.xbox => const ControlHint(
            action: 'sound',
            label: 'View',
            icon: ControlIcon.xboxView,
            wide: true,
          ),
        ControlLayout.playstation => const ControlHint(
            action: 'sound',
            label: 'Share',
            icon: ControlIcon.psShare,
            wide: true,
          ),
      };
}

/// Ключ пиктограммы кнопки.
///
/// Разделён на клавиатурные глифы, кнопки Xbox и кнопки PlayStation:
/// у них разная форма и разная подпись, рисовать их одним классом
/// нельзя.
enum ControlIcon {
  arrows,
  dpad,
  keyEnter,
  keyR,
  keyM,
  xboxA,
  xboxB,
  xboxX,
  xboxY,
  xboxView,
  xboxMenu,
  psCross,
  psCircle,
  psSquare,
  psTriangle,
  psShare,
  psOptions,
}

/// Подсказки по умолчанию для клавиатуры.
const ControlHints kKeyboardHints = ControlHints(
  layout: ControlLayout.keyboard,
  kind: InputKind.keyboard,
);

/// Определение раскладки по типу подключённого устройства.
///
/// [vendorId] — идентификатор производителя из нативного слоя:
/// Microsoft (0x045E) — Xbox, Sony (0x054C) — PlayStation.
ControlLayout layoutForDevice({
  required bool hasGamepad,
  int? vendorId,
}) {
  if (!hasGamepad) return ControlLayout.keyboard;
  return switch (vendorId) {
    0x045E => ControlLayout.xbox,
    0x054C => ControlLayout.playstation,
    // Неизвестный производитель: считаем Xbox-раскладкой, она
    // совпадает с раскладкой по умолчанию для Windows-игр.
    _ => ControlLayout.xbox,
  };
}

/// Активные подсказки для текущего состояния ввода.
///
/// [onMobile] — запускаемся ли на телефоне/планшете. Модуль намеренно
/// не импортирует dart:io: проверку платформы делает вызывающий код
/// (см. _ControlHintsWidget в main.dart), так модуль тестируется.
ControlHints hintsFor({
  required bool hasGamepad,
  int? vendorId,
  bool onMobile = false,
}) {
  final layout = layoutForDevice(hasGamepad: hasGamepad, vendorId: vendorId);
  return ControlHints(
    layout: layout,
    kind: hasGamepad ? InputKind.gamepad : InputKind.keyboard,
    onMobile: onMobile,
  );
}
