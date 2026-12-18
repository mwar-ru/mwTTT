import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'game.dart';
import 'sound.dart';

void main() => runApp(const TicTacToeApp());

class TicTacToeApp extends StatelessWidget {
  const TicTacToeApp({super.key, this.soundPlayer});

  /// Плеер звуков; по умолчанию — audioplayers.
  /// В тестах подставляется SilentSoundPlayer.
  final SoundPlayer? soundPlayer;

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
      home: HomePage(soundPlayer: soundPlayer),
    );
  }
}

/// Режим hot-seat: два игрока ходят по очереди на одном устройстве.
///
/// Управление мышью/тапом и клавиатурой равноправны: стрелки двигают
/// курсор, Enter или Space ставят текущий символ.
class HomePage extends StatefulWidget {
  const HomePage({super.key, this.soundPlayer});

  /// Внешний плеер звуков (для тестов); null — создать AudioplayersSoundPlayer.
  final SoundPlayer? soundPlayer;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final FocusNode _focusNode = FocusNode();

  Game _game = Game.newGame();

  /// Клетка под клавиатурным курсором.
  int _cursor = 4;

  /// Звук включён по умолчанию.
  bool _soundOn = true;

  late final SoundPlayer _sound =
      widget.soundPlayer ?? AudioplayersSoundPlayer();

  @override
  void dispose() {
    _sound.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  /// Сыграть ход и проиграть звук результата.
  Future<void> _tap(int index) async {
    final next = _game.play(index);
    if (next == null) return;

    setState(() {
      _game = next;
      _cursor = index;
    });

    if (next.winner != null) {
      await _sound.play(SoundEffect.win);
    } else if (next.isFull) {
      await _sound.play(SoundEffect.draw);
    } else {
      await _sound.play(
        next.current == Player.x ? SoundEffect.moveX : SoundEffect.moveO,
      );
    }
  }

  void _reset() => setState(() {
        _game = Game.newGame();
        _cursor = 4;
      });

  /// Обработка клавиш: стрелки, Enter/Space, R для новой партии.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        setState(() => _cursor = Game.moveCursor(_cursor, 0, -1));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowRight:
        setState(() => _cursor = Game.moveCursor(_cursor, 0, 1));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        setState(() => _cursor = Game.moveCursor(_cursor, -1, 0));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        setState(() => _cursor = Game.moveCursor(_cursor, 1, 0));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.numpadEnter:
      case LogicalKeyboardKey.space:
        _tap(_cursor);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyR:
        _reset();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyM:
        setState(() {
          _soundOn = !_soundOn;
          _sound.enabled = _soundOn;
        });
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  String get _status {
    final winner = _game.winner;
    if (winner != null) return 'Победили $winner';
    if (_game.isFull) return 'Ничья';
    return 'Ход: ${_game.currentPlayer}';
  }

  @override
  Widget build(BuildContext context) {
    final line = _game.winningLine;

    return Focus(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Scaffold(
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
                    // Поле занимает оставшееся место и вписывается в квадрат:
                    // на низких окнах оно сжимается вместо переполнения Column.
                    Flexible(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final side = constraints.hasBoundedHeight
                              ? math.min(constraints.maxWidth, constraints.maxHeight)
                              : constraints.maxWidth;
                          return Center(
                            child: SizedBox(
                              width: side,
                              height: side,
                              child: Column(
                                children: <Widget>[
                                  for (var row = 0; row < Game.size; row++)
                                    Expanded(
                                      child: Row(
                                        children: <Widget>[
                                          for (var col = 0; col < Game.size; col++)
                                            Expanded(
                                              child: _CellView(
                                                key: ValueKey<int>(row * Game.size + col),
                                                value: _game.board[row * Game.size + col],
                                                highlighted:
                                                    line?.contains(row * Game.size + col) ??
                                                        false,
                                                focused: _cursor == row * Game.size + col,
                                                onTap: () => _tap(row * Game.size + col),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        FilledButton.tonal(
                          onPressed: _reset,
                          child: const Text('Новая игра'),
                        ),
                        const SizedBox(width: 12),
                        IconButton.outlined(
                          onPressed: () => setState(() {
                            _soundOn = !_soundOn;
                            _sound.enabled = _soundOn;
                          }),
                          icon: Icon(_soundOn ? Icons.volume_up : Icons.volume_off),
                          tooltip: _soundOn ? 'Выключить звук (M)' : 'Включить звук (M)',
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Стрелки — выбор клетки, Enter или Space — ход, R — заново, M — звук',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.white38),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
  }
}

class _CellView extends StatelessWidget {
  const _CellView({
    super.key,
    required this.value,
    required this.highlighted,
    required this.focused,
    required this.onTap,
  });

  final String value;
  final bool highlighted;

  /// Клетка под клавиатурным курсором.
  final bool focused;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.all(4),
      child: Material(
        color: highlighted
            ? scheme.primary
            : focused
                ? scheme.primaryContainer
                : const Color(0xFF2A2A33),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: focused && !highlighted
                    ? scheme.primary.withValues(alpha: 0.9)
                    : Colors.transparent,
                width: 2,
              ),
            ),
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
      ),
    );
  }
}
