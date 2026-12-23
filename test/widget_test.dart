import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mwttt/gamepad.dart';
import 'package:mwttt/gamepad_source.dart';
import 'package:mwttt/main.dart';
import 'package:mwttt/sound.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mwttt/updater.dart';

/// Звук в тестах не нужен: плеер без аудиоустройства только мешает.
/// Геймпад тоже подставляется — реальный плагин в тестах не работает.
/// Проверка обновлений по умолчанию выключена: сеть в тестах не нужна.
Widget app({
  FakeGamepadSource? gamepad,
  UpdateChecker? updateChecker,
}) => TicTacToeApp(
      soundPlayer: SilentSoundPlayer(),
      gamepadSource: gamepad ?? FakeGamepadSource(),
      updateChecker: updateChecker ?? _NoUpdateChecker(),
    );

/// Обновлений нет: сеть не дёргаем.
class _NoUpdateChecker implements UpdateChecker {
  @override
  Future<ReleaseInfo?> check() async => null;
}

/// Экран вместо пустого окна: при падении пользователь должен видеть
/// причину, а не чёрный прямоугольник. Это ровно тот случай, который
/// выглядел как «пустое окно» на Windows.
void main() {
group('экран ошибки', () {
  testWidgets('CrashScreen показывает текст ошибки', (tester) async {
    await tester.pumpWidget(
      // Без const: StateError и StackTrace.current не являются константами.
      MaterialApp(
        home: CrashScreen(
          title: 'Ошибка интерфейса',
          error: StateError('плагин аудио упал'),
          stack: StackTrace.current,
        ),
      ),
    );

    expect(find.text('Ошибка интерфейса'), findsOneWidget);
    expect(find.textContaining('плагин аудио упал'), findsOneWidget);
  });
});

group('лог падений', () {
  test('CrashLog.write создаёт файл с версией и платформой', () {
    CrashLog.write(error: StateError('тестовая ошибка'));

    final file = CrashLog.path;
    expect(file, isNotNull);

    final content = File(file!).readAsStringSync();
    expect(content, contains('тестовая ошибка'));
    expect(content, contains('version: $kAppVersion'));
    expect(content, contains('platform:'));

    File(file).deleteSync();
  });

  test('CrashLog.write не бросает исключений', () {
    // Логирование не должно ронять приложение, которое уже падает.
    expect(() => CrashLog.write(error: 'строка вместо исключения'),
        returnsNormally);
  });
});

/// Проверка обновлений, включённая принудительно: по умолчанию она
/// работает только на Windows, а тесты гоняются на linux-раннере.
///
/// Ключ [debugDefaultTargetPlatformOverride] подменяет платформу, поэтому
/// плашку можно проверить на любой ОС.
///
/// [release] не обязателен: null моделирует недоступный GitHub (ошибка
/// сети, лимит API) — по этому случаю отдельно проверяется статус.
Widget appWithUpdate({ReleaseInfo? release}) => TicTacToeApp(
      soundPlayer: SilentSoundPlayer(),
      gamepadSource: FakeGamepadSource(),
      updateChecker: FakeUpdateChecker(release),
    );

  testWidgets('клик мышью ставит символ текущего игрока', (tester) async {
    await tester.pumpWidget(app());

    expect(find.text('Ход: X'), findsOneWidget);

    // Центральный клик по полю. Клетки ищутся по ключу: внутри кнопок
    // тоже есть InkWell, поэтому по типу они не надёжны.
    await tester.tap(find.byKey(const ValueKey<int>(4)));
    await tester.pumpAndSettle();

    expect(find.text('Ход: O'), findsOneWidget);
    expect(find.text('X'), findsOneWidget);
  });

  testWidgets('стрелки двигают клавиатурный курсор', (tester) async {
    await tester.pumpWidget(app());

    // Курсор стартует в центре (4), стрелка влево — клетка 3.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();

    // Enter в клетке 3 ставит X именно туда.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.text('Ход: O'), findsOneWidget);
    expect(find.text('X'), findsOneWidget);
  });

  testWidgets('Space делает ход в клетке под курсором', (tester) async {
    await tester.pumpWidget(app());

    // Из центра (4) вверх — клетка 1.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();

    expect(find.text('Ход: O'), findsOneWidget);
    expect(find.text('X'), findsOneWidget);
  });

  testWidgets('R начинает новую партию', (tester) async {
    await tester.pumpWidget(app());

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Ход: O'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pumpAndSettle();

    expect(find.text('Ход: X'), findsOneWidget);
  });

  testWidgets('кнопка звука переключается', (tester) async {
    await tester.pumpWidget(app());

    expect(find.byIcon(Icons.volume_up), findsOneWidget);

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.volume_off), findsOneWidget);
  });

  testWidgets('крестовина геймпада двигает курсор, кнопка делает ход',
      (tester) async {
    final gamepad = FakeGamepadSource();
    await tester.pumpWidget(app(gamepad: gamepad));

    // Курсор в центре (4); dpadLeft -> клетка 3, ход ставится туда.
    gamepad.emit(GamepadInputKind.dpadLeft);
    await tester.pump();

    gamepad.emit(GamepadInputKind.confirm);
    await tester.pumpAndSettle();

    expect(find.text('Ход: O'), findsOneWidget);
    expect(find.text('X'), findsOneWidget);
  });

  testWidgets('стик геймпада двигает курсор', (tester) async {
    final gamepad = FakeGamepadSource();
    await tester.pumpWidget(app(gamepad: gamepad));

    // Из центра (4) вверх -> клетка 1.
    gamepad.emit(GamepadInputKind.stickUp);
    await tester.pump();

    gamepad.emit(GamepadInputKind.confirm);
    await tester.pumpAndSettle();

    expect(find.text('Ход: O'), findsOneWidget);
    expect(find.text('X'), findsOneWidget);
  });

  testWidgets('Options на геймпаде начинает новую партию', (tester) async {
    final gamepad = FakeGamepadSource();
    await tester.pumpWidget(app(gamepad: gamepad));

    gamepad.emit(GamepadInputKind.confirm);
    await tester.pumpAndSettle();
    expect(find.text('Ход: O'), findsOneWidget);

    gamepad.emit(GamepadInputKind.options);
    await tester.pumpAndSettle();

    expect(find.text('Ход: X'), findsOneWidget);
  });

  testWidgets('кнопка звука на геймпаде переключается', (tester) async {
    final gamepad = FakeGamepadSource();
    await tester.pumpWidget(app(gamepad: gamepad));

    expect(find.byIcon(Icons.volume_up), findsOneWidget);

    gamepad.emit(GamepadInputKind.select);
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.volume_off), findsOneWidget);
  });

  testWidgets('нолик отличается по цвету от крестика', (tester) async {
    await tester.pumpWidget(app());

    // X: 0 | O: 3 — на поле одновременно есть оба символа.
    await tester.tap(find.byKey(const ValueKey<int>(0)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<int>(3)));
    await tester.pumpAndSettle();

    // Относительная яркость символа (0.0..1.0) — по ней сравниваем
    // различимость X и O на тёмной клетке.
    double luminanceOf(String text) => tester
        .widget<Text>(find.text(text))
        .style!
        .color!
        .computeLuminance();

    final x = luminanceOf('X');
    final o = luminanceOf('O');

    expect(x, isNot(o), reason: 'X и O должны различаться по яркости');
    // Оба символа читаемы на тёмной клетке (#2A2A33, относительная
    // яркость ~0.026): контраст не должен быть близок к нулю.
    expect(x, greaterThan(0.5));
    expect(o, greaterThan(0.5));
  });

  testWidgets('подключённый геймпад виден в статусе', (tester) async {
    final gamepad = FakeGamepadSource();
    await tester.pumpWidget(app(gamepad: gamepad));

    // До подключения контроллера статус сообщает об отсутствии.
    expect(find.text('Геймпад: не найден'), findsOneWidget);

    gamepad.emitStatus(const GamepadStatus(connected: true, name: 'Xbox 360'));
    await tester.pumpAndSettle();

    expect(find.text('Геймпад: Xbox 360'), findsOneWidget);
  });

  testWidgets('причина отсутствия геймпада видна в статусе', (tester) async {
    final gamepad = FakeGamepadSource();
    await tester.pumpWidget(app(gamepad: gamepad));

    // Пустой list() и сбой плагина раньше выглядели одинаково — теперь
    // в статусе видна причина, по которой контроллер не найден.
    gamepad.emitStatus(
      const GamepadStatus(note: 'list() не нашёл устройств'),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Геймпад: list() не нашёл устройств'),
      findsOneWidget,
    );
  });

  testWidgets('при отсутствии обновлений плашка не показывается', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('update-banner')), findsNothing);
  });

  testWidgets('GitHub недоступен — статус сообщает о причине и тапе', (tester) async {
    // Без этой строки «плашки нет» неотличимо от «проверка не работала».
    await tester.pumpWidget(appWithUpdate());
    await tester.pumpAndSettle();

    // Причина неизвестна (FakeUpdateChecker не пишет lastError) — текст
    // показывает общий статус и подсказку о повторной проверке тапом.
    // Новый текст статуса: версия + причина + подсказка повторить тапом.
    const expected =
        'Версия $kAppVersion — обновления: GitHub недоступен — тап для повторной проверки';
    expect(find.text(expected), findsOneWidget);
    // Тап по статусу запускает повторную проверку (не открывает браузер).
    await tester.tap(find.text(expected));
    await tester.pumpAndSettle();
    // Повторный запрос к FakeUpdateChecker снова вернул null — статус тот же.
    expect(find.text(expected), findsOneWidget);
  });

  testWidgets('403 от GitHub — статус показывает лимит API, а не общее «недоступен»', (tester) async {
    // Регрессия: _checker — геттер без кэша, и lastError читался с другого
    // экземпляра (всегда null), поэтому UI падал на общее «GitHub недоступен».
    // Теперь _checkForUpdate захватывает один экземпляр до await.
    await tester.pumpWidget(
      TicTacToeApp(
        soundPlayer: SilentSoundPlayer(),
        gamepadSource: FakeGamepadSource(),
        updateChecker: GithubUpdateChecker(
          client: MockClient((request) async => http.Response('{}', 403)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Версия $kAppVersion — обновления: ошибка (лимит API GitHub (403, подожди или поставь токен)) — тап для повторной проверки',
      ),
      findsOneWidget,
    );
  });

  testWidgets('актуальная версия — статус сообщает об этом', (tester) async {
    await tester.pumpWidget(
      appWithUpdate(
        release: const ReleaseInfo(
          tagName: 'v0.0.1',
          url: 'https://github.com/mwar-ru/mwTTT/releases/tag/v0.0.1',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('update-banner')), findsNothing);
    // Новый текст: «Версия X — обновления: актуальна».
    expect(
      find.text('Версия $kAppVersion — обновления: актуальна'),
      findsOneWidget,
    );
  });

  testWidgets('релиз новее текущей версии показывает плашку обновления', (tester) async {
    await tester.pumpWidget(
      appWithUpdate(
        release: const ReleaseInfo(
          tagName: 'v9.9.9',
          url: 'https://github.com/mwar-ru/mwTTT/releases/tag/v9.9.9',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('update-banner')), findsOneWidget);
    expect(find.text('Вышло обновление v9.9.9'), findsOneWidget);

    // Плашку можно скрыть.
    await tester.tap(find.byKey(const Key('update-dismiss')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('update-banner')), findsNothing);
  });

  testWidgets('плашка предлагает обновление на любой платформе', (tester) async {
    // Раньше проверка была только на Windows; теперь релиз один для всех
    // платформ, поэтому плашка обязательна везде.
    for (final platform in <TargetPlatform>[
      TargetPlatform.windows,
      TargetPlatform.android,
      TargetPlatform.linux,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      await tester.pumpWidget(
        appWithUpdate(
          release: const ReleaseInfo(
            tagName: 'v9.9.9',
            url: 'https://github.com/mwar-ru/mwTTT/releases/tag/v9.9.9',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('update-banner')),
        findsOneWidget,
        reason: 'на $platform плашка обязательна',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('текущая версия в релизе не предлагает обновление', (tester) async {
    await tester.pumpWidget(
      appWithUpdate(
        release: ReleaseInfo(
          tagName: 'v$kAppVersion',
          url: 'https://github.com/mwar-ru/mwTTT/releases',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('update-banner')), findsNothing);
  });

  testWidgets('победа по строке отображается и блокирует ходы', (tester) async {
    await tester.pumpWidget(app());

    // X: 0,1,2 | O: 3,4 — X выигрывает по верхней строке.
    for (final index in <int>[0, 3, 1, 4, 2]) {
      await tester.tap(find.byKey(ValueKey<int>(index)));
      await tester.pumpAndSettle();
    }

    expect(find.text('Победили X'), findsOneWidget);

    // Ход после победы запрещён: статус не меняется.
    await tester.tap(find.byKey(const ValueKey<int>(8)));
    await tester.pumpAndSettle();
    expect(find.text('Победили X'), findsOneWidget);
  });
}
