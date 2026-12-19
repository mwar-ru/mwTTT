import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'game.dart';
import 'gamepad.dart';
import 'gamepad_source.dart';
import 'logger.dart';
import 'sound.dart';
import 'updater.dart';

/// Цвета символов на клетке.
///
/// Под подобраны по контрасту к тёмным клеткам (#2A2A33) и к подсветке
/// выигрышной линии: O раньше рисовался primaryContainer и сливался с фоном.
const Color kMarkXColor = Color(0xFFFFFFFF);
const Color kMarkOColor = Color(0xFFFFB300);

/// Акцент плашки обновления.
const Color kUpdateAccent = Color(0xFF4DD0E1);

void main() {
  // Лог открываем ПЕРВЫМ делом: если окно пустое, единственная зацепка —
  // записи в файле рядом с EXE. До runApp и на каждом этапе пишем сюда же.
  AppLog.init();
  AppLog.stage('main() начат, версия $kAppVersion');

  WidgetsFlutterBinding.ensureInitialized();
  AppLog.stage('WidgetsFlutterBinding инициализирован');

  // Пустое окно вместо ошибки — худший сценарий: пользователь не знает,
  // что произошло. Любое падение показываем на экране, а не только в логе:
  // в release-сборке Windows консоль рядом с EXE никто не открывает.
  ErrorWidget.builder = (details) => CrashScreen(
        title: 'Ошибка интерфейса',
        error: details.exception,
        stack: details.stack,
      );

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    _reportStartupError(details.exception, details.stack);
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    _reportStartupError(error, stack);
    return true;
  };

  try {
    AppLog.stage('runApp() вызывается');
    runApp(const TicTacToeApp());
    AppLog.stage('runApp() вернулся');
  } catch (error, stack) {
    AppLog.error('исключение в runApp', error, stack);
    _reportStartupError(error, stack);
    rethrow;
  }

  // Первый кадр отрисован — значит движок жив, и пустой экран это уже
  // проблема содержимого, а не инициализации.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    AppLog.stage('первый кадр отрисован');
  });
}

/// Печатает ошибку в консоль (видна при запуске EXE из терминала) и
/// дублирует её в файл.
///
/// Файл нужен потому, что в release-сборке консоль рядом с EXE никто не
/// открывает: без лога «пустое окно» остаётся необъяснимым.
void _reportStartupError(Object error, StackTrace? stack) {
  debugPrint('mwTTT: ошибка времени выполнения: $error');
  if (stack != null) debugPrint(stack.toString());
  AppLog.error('ошибка времени выполнения', error, stack);
  CrashLog.write(error: error, stack: stack);
}

/// Файл падений приложения.
///
/// Пишется вне каталога установки (в Program Files писать может не быть
/// прав), путь вычисляется по переменным окружения с запасными вариантами.
class CrashLog {
  const CrashLog._();

  /// Каталог, доступный на запись, или null.
  static Directory? get _dir {
    for (final candidate in <String?>[
      Platform.environment['LOCALAPPDATA'], // Windows
      Platform.environment['XDG_DATA_HOME'],
      Platform.environment['HOME'],
    ]) {
      if (candidate == null || candidate.isEmpty) continue;
      try {
        final dir = Directory('$candidate${Platform.pathSeparator}mwTTT');
        if (!dir.existsSync()) dir.createSync(recursive: true);
        return dir;
      } catch (_) {
        // Каталог недоступен — пробуем следующий.
      }
    }
    try {
      return Directory.systemTemp;
    } catch (_) {
      return null;
    }
  }

  /// Путь к файлу лога (для подсказки в интерфейсе и для тестов).
  static String? get path {
    final dir = _dir;
    return dir == null ? null : '${dir.path}${Platform.pathSeparator}crash.log';
  }

  /// Дописать ошибку в файл. Никогда не бросает исключений: логирование
  /// не должно ронять приложение, которое уже падает.
  static void write({required Object error, StackTrace? stack}) {
    try {
      final file = path;
      if (file == null) return;
      final buffer = StringBuffer()
        ..writeln('--- ${DateTime.now().toIso8601String()} ---')
        ..writeln('version: $kAppVersion')
        ..writeln('platform: ${defaultTargetPlatform.name}')
        ..writeln('error: $error')
        ..writeln(stack?.toString() ?? '(no stack)')
        ..writeln();
      File(file).writeAsStringSync(
        buffer.toString(),
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // Логируем молча: вторичное падение скрыло бы первичную причину.
    }
  }
}

/// Экран вместо пустого окна: показывает причину падения.
///
/// Нужен, потому что падение нативного плагина (аудио, геймпад) на Windows
/// раньше давало просто белое/чёрное окно без единой подсказки.
class CrashScreen extends StatelessWidget {
  const CrashScreen({
    super.key,
    required this.title,
    required this.error,
    this.stack,
  });

  final String title;
  final Object error;
  final StackTrace? stack;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF1B1B22),
      child: Scaffold(
        backgroundColor: const Color(0xFF1B1B22),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                title,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFFF8A80),
                ),
              ),
              const SizedBox(height: 12),
              SelectableText(
                '$error',
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 13,
                  color: Colors.white70,
                ),
              ),
              if (stack != null) ...<Widget>[
                const SizedBox(height: 16),
                SelectableText(
                  stack.toString(),
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: Colors.white38,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class TicTacToeApp extends StatelessWidget {
  const TicTacToeApp({
    super.key,
    this.soundPlayer,
    this.gamepadSource,
    this.updateChecker,
  });

  /// Плеер звуков; по умолчанию — audioplayers.
  /// В тестах подставляется SilentSoundPlayer.
  final SoundPlayer? soundPlayer;

  /// Источник событий геймпада; по умолчанию — плагин gamepads.
  /// В тестах подставляется FakeGamepadSource.
  final GamepadSource? gamepadSource;

  /// Проверка обновлений; по умолчанию — GitHub Releases (только Windows).
  final UpdateChecker? updateChecker;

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
      home: HomePage(
        soundPlayer: soundPlayer,
        gamepadSource: gamepadSource,
        updateChecker: updateChecker,
      ),
    );
  }
}

/// Режим hot-seat: два игрока ходят по очереди на одном устройстве.
///
/// Управление мышью/тапом и клавиатурой равноправны: стрелки двигают
/// курсор, Enter или Space ставят текущий символ.
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    this.soundPlayer,
    this.gamepadSource,
    this.updateChecker,
  });

  /// Внешний плеер звуков (для тестов); null — создать AudioplayersSoundPlayer.
  final SoundPlayer? soundPlayer;

  /// Внешний источник геймпада (для тестов); null — PluginGamepadSource.
  final GamepadSource? gamepadSource;

  /// Внешняя проверка обновлений (для тестов); null — GithubUpdateChecker
  /// на Windows и ничего на остальных платформах.
  final UpdateChecker? updateChecker;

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

  late final SoundPlayer _sound = _initSound();
  late final GamepadSource _gamepad = _initGamepad();

  /// Нативный плагин может упасть на платформе без реализации — тогда игра
  /// продолжает работать без звука/контроллера вместо пустого экрана.
  SoundPlayer _initSound() {
    AppLog.stage('инициализация звука');
    try {
      final player = widget.soundPlayer ?? AudioplayersSoundPlayer();
      AppLog.stage('звук готов: ${player.runtimeType}');
      return player;
    } catch (error, stack) {
      AppLog.error('звук упал, используется заглушка', error, stack);
      return SilentSoundPlayer();
    }
  }

  GamepadSource _initGamepad() {
    AppLog.stage('инициализация геймпада');
    try {
      final source = widget.gamepadSource ?? PluginGamepadSource();
      AppLog.stage('геймпад готов: ${source.runtimeType}');
      return source;
    } catch (error, stack) {
      AppLog.error('геймпад упал, используется заглушка', error, stack);
      return FakeGamepadSource();
    }
  }

  StreamSubscription<GamepadInputKind>? _gamepadSub;
  StreamSubscription<GamepadStatus>? _gamepadStatusSub;

  /// Состояние контроллера для диагностики в интерфейсе.
  GamepadStatus _gamepadStatus = const GamepadStatus();

  /// Найденный релиз новее текущего; null — обновлений нет.
  ReleaseInfo? _update;

  /// Идёт запрос к GitHub (плашка «проверяем…» не показывается).
  bool _checkingUpdate = false;

  /// Проверка закрыта пользователем — больше не предлагаем.
  bool _updateDismissed = false;

  /// Почему обновления не предлагаются: нет сети, лимит API, версия
  /// актуальна. Нужен, чтобы «плашки нет» не выглядело поломкой.
  String? _updateNote;

  /// Источник проверок: внедрённый (тесты) или GitHub по умолчанию.
  UpdateChecker get _checker => widget.updateChecker ?? GithubUpdateChecker();

  /// Автоповтор при удержании стика: таймер первого срабатывания и таймер
  /// интервала. Сбрасываются, когда стик вернулся в мёртвую зону.
  Timer? _stickInitialTimer;
  Timer? _stickRepeatTimer;

  /// Последняя команда стика — её же таймеры повторяют.
  GamepadInputKind? _heldStick;

  @override
  void initState() {
    super.initState();
    AppLog.stage('HomePage.initState');
    // Плагины поднимаются после первого кадра: синхронный вызов в initState
    // ронял виджет целиком и давал пустое окно на Windows.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Звук — ленивый late final; без явного обращения он поднимался
      // только по первому ходу (в логе это «инициализация звука» на
      // десятках секунд). Прогреваем при старте, чтобы звук был готов.
      AppLog.stage('postFrameCallback: прогрев звука');
      try {
        // ignore: unused_local_variable
        final warmup = _sound;
      } catch (_) {}
      AppLog.stage('postFrameCallback: подписка на геймпад');
      try {
        _gamepadSub = _gamepad.inputs.listen(_onGamepadInput);
        _gamepadStatusSub = _gamepad.status.listen(_onGamepadStatus);
        AppLog.stage('подписка на геймпад установлена');
      } catch (error, stack) {
        // Контроллер недоступен на этой платформе — играем без него.
        AppLog.error('подписка на геймпад упала', error, stack);
      }
      AppLog.stage('gamepad.prime()');
      unawaited(_gamepad.prime());
      // Windows отдаёт устройства Windows.Gaming.Input только когда окно
      // в фокусе: перепрашиваем список периодически и при возврате фокуса.
      // Локальная переменная вместо поля — тогда is-check промоутит тип,
      // и приведение не требуется (analyzer ругался на unnecessary_cast).
      final gamepad = _gamepad;
      if (gamepad is PluginGamepadSource) {
        gamepad.startPolling();
      }
      _appLifecycle = AppLifecycleListener(onResume: _onAppResumed);
      WidgetsBinding.instance.addObserver(_appLifecycle!);
      AppLog.stage('запуск проверки обновлений');
      unawaited(_checkForUpdate());
      AppLog.stage('initState полностью завершён');
    });
  }

  /// Подключение/отключение контроллера — только для диагностики.
  void _onGamepadStatus(GamepadStatus status) {
    if (!mounted) return;
    setState(() => _gamepadStatus = status);
  }

  /// Спросить GitHub Releases: релиз у проекта один для всех платформ, поэтому
  /// проверка включена везде. Любая ошибка молча игнорируется — игра не
  /// должна зависеть от сети.
  Future<void> _checkForUpdate() async {
    if (!kSupportsUpdateCheck) return;

    setState(() => _checkingUpdate = true);
    final release = await _checker.check();
    if (!mounted) return;

    final available = release != null &&
        isUpdateAvailable(
          latestTag: release.tagName,
          currentVersion: kAppVersion,
        );

    setState(() {
      _checkingUpdate = false;
      _update = available ? release : null;
      _updateNote = switch ((release, available)) {
        // Запрос не удался: сети нет, 403/лимит API или ответ не разобран.
        (null, _) => 'Обновления: GitHub недоступен',
        // Релиз есть, но он не новее нашей версии — обновляться нечего.
        (_, false) => 'Обновления: версия $kAppVersion актуальна',
        (_, true) => null,
      };
    });
  }

  /// Строка статуса проверки обновлений для интерфейса.
  String get _updateStatusText =>
      _checkingUpdate ? 'Обновления: проверяем…' : (_updateNote ?? '');

  /// Наблюдатель за жизненным циклом приложения (возврат в фокус).
  AppLifecycleListener? _appLifecycle;

  /// Окно получило фокус: перепрашиваем список контроллеров.
  void _onAppResumed() {
    final gamepad = _gamepad;
    if (gamepad is PluginGamepadSource) {
      unawaited(gamepad.prime());
    }
  }

  @override
  void dispose() {
    _stickInitialTimer?.cancel();
    _stickRepeatTimer?.cancel();
    _gamepadSub?.cancel();
    _gamepadStatusSub?.cancel();
    _sound.dispose();
    _focusNode.dispose();
    if (_appLifecycle != null) {
      WidgetsBinding.instance.removeObserver(_appLifecycle!);
    }
    super.dispose();
  }

  /// Обработка события геймпада.
  ///
  /// Крестовина и кнопки срабатывают по нажатию; стик — однократно, а затем
  /// повторяется через [kStickRepeatIntervalMs] после [kStickRepeatInitialDelayMs]
  /// удержания (иначе сетку 3x3 приходилось бы «тыкать» джойстиком).
  void _onGamepadInput(GamepadInputKind kind) {
    if (!mounted) return;

    switch (kind) {
      case GamepadInputKind.dpadUp:
        setState(() => _cursor = Game.moveCursor(_cursor, -1, 0));
      case GamepadInputKind.dpadDown:
        setState(() => _cursor = Game.moveCursor(_cursor, 1, 0));
      case GamepadInputKind.dpadLeft:
        setState(() => _cursor = Game.moveCursor(_cursor, 0, -1));
      case GamepadInputKind.dpadRight:
        setState(() => _cursor = Game.moveCursor(_cursor, 0, 1));
      case GamepadInputKind.confirm:
        _tap(_cursor);
      case GamepadInputKind.options:
        _reset();
      case GamepadInputKind.select:
        _toggleSound();
      case GamepadInputKind.cancel:
        break;
      case GamepadInputKind.stickLeft:
      case GamepadInputKind.stickRight:
      case GamepadInputKind.stickUp:
      case GamepadInputKind.stickDown:
      case GamepadInputKind.stickNeutral:
        _onStick(kind);
      case GamepadInputKind.unknown:
        break;
    }
  }

  /// Сдвиг курсора стиком с автоповтором при удержании.
  void _onStick(GamepadInputKind kind) {
    // Стиг вернулся в мёртвую зону — гасим автоповтор.
    if (kind == GamepadInputKind.stickNeutral) {
      _stickInitialTimer?.cancel();
      _stickRepeatTimer?.cancel();
      _heldStick = null;
      return;
    }

    _moveCursorByStick(kind);

    _heldStick = kind;
    _stickInitialTimer?.cancel();
    _stickRepeatTimer?.cancel();
    _stickInitialTimer = Timer(
      const Duration(milliseconds: kStickRepeatInitialDelayMs),
      () => _stickRepeatTimer = Timer.periodic(
        const Duration(milliseconds: kStickRepeatIntervalMs),
        (_) => _moveCursorByStick(_heldStick!),
      ),
    );
  }

  void _moveCursorByStick(GamepadInputKind kind) {
    final delta = switch (kind) {
      GamepadInputKind.stickUp => (-1, 0),
      GamepadInputKind.stickDown => (1, 0),
      GamepadInputKind.stickLeft => (0, -1),
      GamepadInputKind.stickRight => (0, 1),
      _ => (0, 0),
    };
    setState(() => _cursor = Game.moveCursor(_cursor, delta.$1, delta.$2));
  }

  void _toggleSound() {
    setState(() {
      _soundOn = !_soundOn;
      _sound.enabled = _soundOn;
    });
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

  /// Закрыть плашку обновления до следующего запуска.
  void _dismissUpdate() => setState(() => _updateDismissed = true);

  /// Плашку видно только если найден релиз и пользователь её не скрыл.
  bool get _showUpdateBanner =>
      _update != null && !_updateDismissed && !_checkingUpdate;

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
    AppLog.stage('HomePage.build вызван');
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
                    const SizedBox(height: 12),
                    if (_showUpdateBanner) ...<Widget>[
                      _UpdateBanner(
                        release: _update!,
                        onDismiss: _dismissUpdate,
                      ),
                      const SizedBox(height: 6),
                    ],
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        FilledButton.tonal(
                          onPressed: _reset,
                          child: const Text('Новая игра'),
                        ),
                        const SizedBox(width: 12),
                        IconButton.outlined(
                          onPressed: _toggleSound,
                          icon: Icon(_soundOn ? Icons.volume_up : Icons.volume_off),
                          tooltip: _soundOn ? 'Выключить звук (M)' : 'Включить звук (M)',
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // Статус контроллера: по нему видно, дошёл ли геймпад
                    // до приложения (на Windows события идут только при
                    // фокусе окна).
                    Text(
                      _gamepadStatus.describe(),
                      style: TextStyle(
                        fontSize: 12,
                        color: _gamepadStatus.connected
                            ? kUpdateAccent
                            : Colors.white30,
                      ),
                    ),
                    // Статус проверки обновлений: без него «плашки нет»
                    // неотличимо от «проверка вообще не работала» — а это
                    // разные случаи (нет сети, лимит API, версия актуальна).
                    Text(
                      _updateStatusText,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white30,
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Клавиатура: стрелки — выбор клетки, Enter/Space — ход, R — заново, M — звук.\n'
                      'Геймпад: крестовина или стик — выбор, X/квадрат — ход, Options — заново.',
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

/// Плашка «вышло обновление» со ссылкой на страницу релиза.
///
/// Ссылка открывается в браузере через url_launcher; автоматической установки
/// нет — без MSI-установщика и Play Store честнее открыть страницу релиза,
/// чем молча менять файлы.
class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({required this.release, required this.onDismiss});

  final ReleaseInfo release;
  final VoidCallback onDismiss;

  /// Имя артефакта для текущей платформы (подсказка, что качать).
  String? get asset => updateAssetForPlatform(defaultTargetPlatform);

  @override
  Widget build(BuildContext context) {
    // Геттер не промоутится в non-null: нужен локальный снимок значения.
    final assetName = asset;

    return Material(
      key: const Key('update-banner'),
      color: kUpdateAccent.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: <Widget>[
            const Icon(Icons.system_update_alt, size: 20, color: kUpdateAccent),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Вышло обновление ${release.tagName}',
                    style: const TextStyle(fontSize: 13),
                  ),
                  // На какой платформе какой файл — чтобы не гадать.
                  if (assetName != null) ...<Widget>[
                    Text(
                      assetName,
                      style: const TextStyle(fontSize: 11, color: Colors.white54),
                    ),
                  ],
                ],
              ),
            ),
            TextButton(
              key: const Key('update-open'),
              onPressed: () => openReleaseUrl(release.url),
              child: const Text('Скачать'),
            ),
            IconButton(
              key: const Key('update-dismiss'),
              visualDensity: VisualDensity.compact,
              onPressed: onDismiss,
              icon: const Icon(Icons.close, size: 16),
              tooltip: 'Скрыть',
            ),
          ],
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
                  fontWeight: FontWeight.w700,
                  color: value == 'X' ? kMarkXColor : kMarkOColor,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
