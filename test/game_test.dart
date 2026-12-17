import 'package:flutter_test/flutter_test.dart';
import 'package:mwttt/game.dart';

Game playAll(Game start, List<int> moves) {
  var game = start;
  for (final move in moves) {
    final next = game.play(move);
    expect(next, isNotNull, reason: 'ход $move должен быть допустим');
    game = next!;
  }
  return game;
}

void main() {
  group('Game', () {
    test('новая игра: поле пусто, ходит X', () {
      final game = Game.newGame();
      expect(game.board.every((cell) => cell.isEmpty), isTrue);
      expect(game.current, Player.x);
      expect(game.currentPlayer, 'X');
      expect(game.isOver, isFalse);
    });

    test('ход ставит символ и передаёт ход сопернику', () {
      final game = Game.newGame().play(4)!;
      expect(game.board[4], 'X');
      expect(game.moveCount, 1);
      expect(game.current, Player.o);
    });

    test('нельзя сходить в занятую клетку и после конца партии', () {
      final game = Game.newGame().play(0)!;
      expect(game.play(0), isNull);
      expect(game.play(9), isNull);
      expect(game.play(-1), isNull);
    });

    test('победа по строке, столбцу и диагонали', () {
      expect(Game.newGame().play(0)!.winner, isNull);

      // строка 0: X X X
      final row = playAll(Game.newGame(), <int>[0, 3, 1, 4, 2]);
      expect(row.winner, 'X');
      expect(row.winningLine, <int>[0, 1, 2]);

      // столбец 0: X X X
      final col = playAll(Game.newGame(), <int>[0, 1, 3, 4, 6]);
      expect(col.winner, 'X');

      // диагональ 2-4-6 за O
      // X: 0,1,3 | O: 2,4,6
      final diag = playAll(Game.newGame(), <int>[0, 2, 1, 4, 3, 6]);
      expect(diag.winner, 'O');
      expect(diag.winningLine, <int>[2, 4, 6]);
    });

    test('после победы делать ходы нельзя', () {
      final over = playAll(Game.newGame(), <int>[0, 3, 1, 4, 2]);
      expect(over.isOver, isTrue);
      expect(over.play(8), isNull);
    });

    test('ничья при полностью заполненном поле', () {
      final draw = playAll(Game.newGame(), <int>[0, 1, 2, 4, 3, 5, 7, 6, 8]);
      expect(draw.isFull, isTrue);
      expect(draw.winner, isNull);
      expect(draw.isOver, isTrue);
      expect(draw.board.every((cell) => cell.isNotEmpty), isTrue);
    });

    test('состояние неизменяемо: старый объект не мутируется', () {
      final first = Game.newGame();
      final second = first.play(4)!;
      expect(first.board[4], isEmpty);
      expect(first.moveCount, 0);
      expect(second.moveCount, 1);
    });

    group('Game.moveCursor', () {
      test('стрелки двигают курсор по сетке', () {
        expect(Game.moveCursor(4, 0, -1), 3);
        expect(Game.moveCursor(4, 0, 1), 5);
        expect(Game.moveCursor(4, -1, 0), 1);
        expect(Game.moveCursor(4, 1, 0), 7);
      });

      test('курсор удерживается у краёв поля', () {
        expect(Game.moveCursor(0, -1, 0), 0); // вверх от верхнего ряда
        expect(Game.moveCursor(0, 0, -1), 0); // влево от левого столбца
        expect(Game.moveCursor(8, 1, 0), 8); // вниз от нижнего ряда
        expect(Game.moveCursor(2, 0, 1), 2); // вправо от правого столбца
      });

      test('диагональные сдвиги работают как обычные', () {
        expect(Game.moveCursor(0, 1, 1), 4);
        expect(Game.moveCursor(2, 1, -1), 4);
      });

      test('некорректный индекс возвращается без изменений', () {
        expect(Game.moveCursor(-1, 1, 1), -1);
        expect(Game.moveCursor(9, 1, 1), 9);
      });
    });
  });
}
