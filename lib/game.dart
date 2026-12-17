/// Чистая логика крестиков-ноликов.
///
/// Никаких зависимостей от Flutter — этот файл покрывается юнит-тестами,
/// которые гоняются в CI на каждой сборке.
library;

enum Player { x, o }

const List<List<int>> _lines = <List<int>>[
  // строки
  [0, 1, 2],
  [3, 4, 5],
  [6, 7, 8],
  // столбцы
  [0, 3, 6],
  [1, 4, 7],
  [2, 5, 8],
  // диагонали
  [0, 4, 8],
  [2, 4, 6],
];

/// Состояние партии. Все объекты неизменяемы: ход возвращает новую игру.
class Game {
  Game._({required List<String> board, required this.moveCount})
      : board = List<String>.unmodifiable(board);

  factory Game.newGame() =>
      Game._(board: List<String>.filled(9, ''), moveCount: 0);

  /// 9 клеток: пустая строка — клетка свободна, иначе 'X' или 'O'.
  final List<String> board;

  /// Сколько ходов уже сделано (чётное — ход 'X', нечётное — 'O').
  final int moveCount;

  static const int size = 3;

  Player get current => moveCount.isEven ? Player.x : Player.o;

  String get currentPlayer => current == Player.x ? 'X' : 'O';

  bool get isFull => moveCount == size * size;

  bool get isOver => winner != null || isFull;

  /// Линия из трёх одинаковых символов, либо null.
  List<int>? get winningLine {
    for (final line in _lines) {
      final head = board[line[0]];
      if (head.isNotEmpty && head == board[line[1]] && head == board[line[2]]) {
        return line;
      }
    }
    return null;
  }

  /// Победивший символ ('X'/'O') либо null.
  String? get winner {
    final line = winningLine;
    return line == null ? null : board[line[0]];
  }

  /// Смещение курсора по сетке с зажимом у краёв поля.
  ///
  /// [deltaRow] и [deltaCol] — на сколько строк/столбцов сдвинуться
  /// (стрелки клавиатуры дают ±1 или 0). Индекс вне поля не меняется.
  static int moveCursor(int index, int deltaRow, int deltaCol) {
    if (index < 0 || index >= size * size) return index;
    final row = (index ~/ size + deltaRow).clamp(0, size - 1);
    final col = (index % size + deltaCol).clamp(0, size - 1);
    return row * size + col;
  }

  /// Сыграть ход в клетку [index].
  ///
  /// Возвращает новую игру; `null`, если ход недопустим
  /// (партия окончена, клетка занята или индекс вне поля).
  Game? play(int index) {
    if (index < 0 || index >= board.length) return null;
    if (isOver || board[index].isNotEmpty) return null;

    final next = List<String>.from(board)..[index] = currentPlayer;
    return Game._(board: next, moveCount: moveCount + 1);
  }
}
