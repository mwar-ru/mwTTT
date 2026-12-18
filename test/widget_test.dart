import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mwttt/main.dart';
import 'package:mwttt/sound.dart';

/// Звук в тестах не нужен: плеер без аудиоустройства только мешает.
Widget app() => TicTacToeApp(soundPlayer: SilentSoundPlayer());

void main() {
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
