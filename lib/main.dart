import 'package:flutter/material.dart';

import 'game.dart';

void main() => runApp(const TicTacToeApp());

class TicTacToeApp extends StatelessWidget {
  const TicTacToeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Крестики-нолики',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF26C6DA),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

/// Режим hot-seat: два игрока ходят по очереди на одном устройстве.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Game _game = Game.newGame();

  void _tap(int index) {
    final next = _game.play(index);
    if (next == null) return;
    setState(() => _game = next);
  }

  void _reset() => setState(() => _game = Game.newGame());

  String get _status {
    final winner = _game.winner;
    if (winner != null) return 'Победили $winner';
    if (_game.isFull) return 'Ничья';
    return 'Ход: ${_game.currentPlayer}';
  }

  @override
  Widget build(BuildContext context) {
    final line = _game.winningLine;

    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Text(
                  'Крестики-нолики',
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Text(
                  _status,
                  style: const TextStyle(fontSize: 18, color: Colors.white70),
                ),
                const SizedBox(height: 18),
                AspectRatio(
                  aspectRatio: 1,
                  child: Column(
                    children: <Widget>[
                      for (var row = 0; row < Game.size; row++)
                        Expanded(
                          child: Row(
                            children: <Widget>[
                              for (var col = 0; col < Game.size; col++)
                                Expanded(
                                  child: _CellView(
                                    value: _game.board[row * Game.size + col],
                                    highlighted: line?.contains(row * Game.size + col) ?? false,
                                    onTap: () => _tap(row * Game.size + col),
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton.tonal(
                  onPressed: _reset,
                  child: const Text('Новая игра'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CellView extends StatelessWidget {
  const _CellView({
    required this.value,
    required this.highlighted,
    required this.onTap,
  });

  final String value;
  final bool highlighted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.all(4),
      child: Material(
        color: highlighted ? scheme.primary : const Color(0xFF2A2A33),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Center(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 40,
                fontWeight: FontWeight.w600,
                color: value == 'X' ? Colors.white : scheme.primaryContainer,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
