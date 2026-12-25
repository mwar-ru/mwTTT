import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'apk_downloader.dart';
import 'apk_installer.dart';
import 'bundle_check.dart';
import 'control_icons.dart';
import 'controls.dart';
import 'desktop_updater.dart';
import 'game.dart';
import 'gamepad.dart';
import 'gamepad_source.dart';
import 'xinput_source.dart';
import 'logger.dart';

import 'sound.dart';
import 'update_apply.dart';
import 'updater.dart';

/// Цвета символов на клетке.
///
/// Под подобраны по контрасту к тёмным клеткам (#2A2A33) и к подсветке
/// выигрышной линии: O раньше рисовался primaryContainer и сливался с фоном.
const Color kMarkXColor = Color(0xFFFFFFFF);
const Color kMarkOColor = Color(0xFFFFB300);

/// Акцент плашки обновления.
const Color kUpdateAccent = Color(0xFF4DD0E1);

/// Проверка бандла рядом с EXE, выполненная до запуска UI.
///
/// null — расхождений нет или платформа не десктопная.
BundleCheck? _bundleCheck;

void main(List<String> args) {
  // Режим помощника обновления: второй экземпляр EXE со флагом
  // --mwttt-apply-update. UI не поднимаем: дождаться выхода родителя,
  // заменить файлы и запустить новую версию.
  final applyRequest = parseApplyUpdateArgs(args);
  if (applyRequest != null) {
    unawaited(_runApplyHelper(applyRequest));
    return;
  }
  // Лог открываем ПЕРВЫМ делом: если окно пустое, единственная зацепка —
  // записи в файле рядом с EXE. До runApp и на каждом этапе пишем сюда же.
  AppLog.init();
  AppLog.stage('main() начат, версия $kAppVersion');

  // Кейс «пустое окно без падения»: новый бандл распаковывали в папку, где
  // уже лежала прошлая версия, часть файлов не перезаписалась. Проверка
  // близости EXE к ожидаемой структуре пишет расхождения в лог и позволяет
  // показать экран с причиной вместо пустого окна.
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    _bundleCheck = checkBundle(AppLog.executableDirectory);
    for (final line in _bundleCheck!.report) {
      AppLog.stage(line);
    }
    for (final problem in _bundleCheck!.problems) {
      AppLog.warn('проверка бандла: $problem');
    }
    if (_bundleCheck!.fatal) {
      AppLog.error('бандл неполный — интерфейс будет пустым');
    }
  }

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
    runApp(TicTacToeApp(bundleCheck: _bundleCheck));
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

/// Режим помощника обновления: дождаться выхода родителя, заменить файлы
/// и запустить новую версию. UI не поднимаем.
Future<void> _runApplyHelper(ApplyUpdateRequest request) async {
  AppLog.init();
  AppLog.stage('обновление: режим помощника');
  final ok = await applyDesktopUpdate(
    archivePath: request.archivePath,
    appDirectory: request.appDirectory,
  );
  AppLog.close();
  exit(ok ? 0 : 1);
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

/// Виджет подсказок управления с пиктограммами.
///
/// Показывает раскладку в зависимости от типа подключённого устройства:
/// Xbox-контроллер — буквы в цветных кружках, PlayStation — символы,
/// клавиатура — серые кнопки. На мобильных устройствах подсказки скрыты.
class _ControlHintsWidget extends StatelessWidget {
  const _ControlHintsWidget({required this.gamepadStatus});

  final GamepadStatus gamepadStatus;

  @override
  Widget build(BuildContext context) {
    // На Android и iOS подсказки не нужны вовсе: там только касание,
    // клавиатуры и геймпада у пользователя нет, а место под подписями
    // занимает игровое поле. Проверка здесь, а не в controls.dart —
    // модуль остаётся чистым Dart без dart:io.
    final bool onMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);

    final hints = hintsFor(
      hasGamepad: gamepadStatus.connected,
      vendorId: gamepadStatus.vendorId,
      onMobile: onMobile,
    );

    if (!hints.visible) return const SizedBox.shrink();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: hints.all.map((hint) => _buildHint(hint)).toList(),
        ),
      ],
    );
  }

  Widget _buildHint(ControlHint hint) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hint.icon != null)
          SizedBox(
            width: hint.wide ? 48 : 32,
            height: 32,
            child: CustomPaint(
              painter: ControlIconPainter(hint.icon!, wide: hint.wide),
            ),
          ),
        if (hint.icon != null) const SizedBox(width: 6),
        Text(
          hint.label,
          style: const TextStyle(fontSize: 12, color: Colors.white38),
        ),
      ],
    );
  }
}

class TicTacToeApp extends StatelessWidget {
  const TicTacToeApp({
    super.key,
    this.soundPlayer,
    this.gamepadSource,
    this.updateChecker,
    this.bundleCheck,
  });

  /// Плеер звуков; по умолчанию — audioplayers.
  /// В тестах подставляется SilentSoundPlayer.
  final SoundPlayer? soundPlayer;

  /// Источник событий геймпада; по умолчанию — плагин gamepads.
  /// В тестах подставляется FakeGamepadSource.
  final GamepadSource? gamepadSource;

  /// Проверка обновлений; по умолчанию — GitHub Releases (только Windows).
  final UpdateChecker? updateChecker;

  /// Результат проверки бандла рядом с EXE; при fatal — экран с причиной.
  final BundleCheck? bundleCheck;

  @override
  Widget build(BuildContext context) {
    final check = bundleCheck;
    // Пустое окно — худший сценарий: непонятно, что случилось. Если файлы
    // рядом с EXE не на месте, показываем причину и путь к логу.
    if (check != null && check.fatal) {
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
        home: CrashScreen(
          title: 'Бандл распакован неполно',
          // StackTrace сюда не передать: подсказка уходит в error, а путь
          // к логу и каталогу дописываем в текст ошибки.
          error:
              '${check.describe()}\n\n'
              'Перепакуйте архив в чистую папку и запускайте оттуда.\n'
              'Файлы рядом с EXE: ${AppLog.executableDirectory ?? 'не определён'}\n'
              'Лог: ${AppLog.path ?? 'не создан'}',
        ),
      );
    }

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

  /// Плеер и источник геймпада поднимаются при первом обращении.
  ///
  /// `late final` здесь был ошибкой: dispose() обращался к ним и, если они
  /// ещё не были инициализированы, заводил нативный плагин только затем,
  /// чтобы сразу его выбросить. Отдельно `_gamepad` не диспоунлся вовсе —
  /// Timer.periodic опроса списка контроллеров продолжал тикать вечно.
  SoundPlayer? _soundInstance;
  GamepadSource? _gamepadInstance;

  /// Нативный плагин может упасть на платформе без реализации — тогда игра
  /// продолжает работать без звука/контроллера вместо пустого экрана.
  SoundPlayer get _sound => _soundInstance ??= _initSound();

  GamepadSource get _gamepad => _gamepadInstance ??= _initGamepad();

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
    // Геймпад на десктопе; на Android/iOS его нет по определению —
    // не поднимаем нативный плагин, чтобы не ловить «геймпад не найден».
    final bool gamepadOnMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
    if (gamepadOnMobile) {
      AppLog.stage('геймпад отключён на мобильной платформе');
      return FakeGamepadSource();
    }
    AppLog.stage('инициализация геймпада');
    try {
      if (widget.gamepadSource != null) {
        return widget.gamepadSource!;
      }
      // На Windows основной источник — XInput (xinput*.dll): Steam
      // виртуализирует DualSense именно через XInput, а Windows.Gaming.Input
      // (плагин gamepads) такой ввод не отдаёт (логи 0.6.8–0.7.16).
      // Если DLL недоступна — откатываемся на плагин.
      if (!kIsWeb && Platform.isWindows) {
        final xinput = XInputGamepadSource.tryCreate();
        if (xinput != null) {
          AppLog.stage('геймпад готов: ${xinput.runtimeType}');
          return xinput;
        }
      }
      final source = PluginGamepadSource();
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

  /// Первый build уже записан в лог.
  bool _buildLogged = false;

  /// Найденный релиз новее текущего; null — обновлений нет.
  ReleaseInfo? _update;

  /// Идёт запрос к GitHub (плашка «проверяем…» не показывается).
  bool _checkingUpdate = false;

  /// Проверка закрыта пользователем — больше не предлагаем.
  bool _updateDismissed = false;

  /// Почему обновления не предлагаются: нет сети, лимит API, версия
  /// актуальна. Нужен, чтобы «плашки нет» не выглядело поломкой.
  String? _updateNote;

  /// Прогресс скачивания артефакта обновления.
  DownloadProgress _download = const DownloadProgress();

  /// Скачанный файл готов к установке (Android).
  String? _downloadedPath;

  /// Источник проверок: внедрённый (тесты) или GitHub по умолчанию.
  UpdateChecker get _checker => widget.updateChecker ?? GithubUpdateChecker();

  /// Активный загрузчик обновления: нужен кнопке «Отменить», чтобы она
  /// действительно останавливала передачу, а не только обнуляла прогресс.
  ApkDownloader? _downloader;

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
        // Обращение к геттеру поднимает плеер заранее: без него
        // AudioPlayer создавался только по первому ходу (в логе это
        // «инициализация звука» на десятках секунд после старта).
        // play(SoundEffect.moveX) здесь не годится — он бы отыграл звук.
        _sound.enabled = _soundOn;
      } catch (_) {}
      // Геймпад не поднимаем на мобильных: нативный плагин там не работает,
      // а статус «геймпад не найден» только смущает пользователя.
      final bool gamepadOnMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
      if (!gamepadOnMobile) {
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
      }
      _appLifecycle = AppLifecycleListener(
        onResume: _onAppResumed,
        onStateChange: _onAppStateChanged,
      );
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
    if (!mounted) return;
    // Повторный клик не должен запускать параллельные запросы: если проверка
    // уже идёт — просто выходим (тап по статусу при этом игнорируется).
    if (_checkingUpdate) return;

    setState(() => _checkingUpdate = true);
    // Один экземпляр на всю проверку: геттер _checker без кэша создаёт
    // новый GithubUpdateChecker при каждом обращении, и lastError, записанный
    // в check(), читался бы с другого экземпляра (всегда null) — UI падал
    // на общее «GitHub недоступен». Захватываем до await и читаем с него.
    final checker = _checker;
    final release = await checker.check();
    if (!mounted) return;

    final available = release != null &&
        isUpdateAvailable(
          latestTag: release.tagName,
          currentVersion: kAppVersion,
        );

    setState(() {
      _checkingUpdate = false;
      _update = available ? release : null;
      // Причина «GitHub недоступен»: берём из чекера, если он её знает,
      // чтобы пользователь видел 403/лимит или отсутствие сети, а не просто
      // «недоступен».
      final String? reason;
      if (release == null && checker is GithubUpdateChecker) {
        reason = checker.lastError;
      } else {
        reason = null;
      }
      _updateNote = switch ((release, available)) {
        // Запрос не удался: показываем конкретную причину (403/лимит API,
        // отсутствие сети, HTTP-код) и подсказку повторить тапом. Если причину
        // чекер не вернул — общее «GitHub недоступен».
        (null, _) => reason == null
            ? 'GitHub недоступен — тап для повторной проверки'
            : 'ошибка ($reason) — тап для повторной проверки',
        // Релиз есть, но он не новее нашей версии — обновляться нечего.
        // Версия показывается в _updateStatusText, здесь только статус.
        (_, false) => 'актуальна',
        (_, true) => null,
      };
    });

    AppLog.stage(
      'проверка обновлений: релиз=${release?.tagName ?? 'нет'} '
      'текущая=$kAppVersion доступно=$available '
      'артефакт=${release?.assetUrl ?? 'нет'}',
    );
  }

  /// Скачать артефакт обновления в файл.
  ///
  /// До этой версии кнопка «Скачать» открывала браузер: файл искал
  /// пользователь. Теперь скачивание делает приложение — с прогрессом,
  /// проверкой ссылки и отменой.
  Future<void> _startDownload() async {
    final release = _update;
    final url = release?.assetUrl;
    if (url == null || _download.running) {
      AppLog.warn('скачивание APK: ссылка на артефакт отсутствует');
      return;
    }

    final assetName = updateAssetForPlatform(defaultTargetPlatform) ?? 'update.bin';
    // Каталог кэша приложения запрашиваем у нативного кода: на Android
    // именно он покрывается FileProvider, а systemTemp — нет.
    final cacheDir = await apkCacheDirectory();
    // После await виджет мог быть выгружен: setState из мёртвого State —
    // исключение, а к этому моменту приложение уже может быть закрыто.
    if (!mounted) return;
    if (cacheDir == null) {
      AppLog.warn('скачивание APK: каталог для файла не определён');
      setState(() {
        _download = const DownloadProgress(
          error: 'не удалось определить папку для файла',
        );
      });
      return;
    }
    final destination = apkDownloadPath(cacheDir, assetName);
    setState(() {
      _download = const DownloadProgress(running: true);
      _downloadedPath = null;
    });

    final downloader = ApkDownloader();
    _downloader = downloader;
    final path = await downloader.download(
      url: url,
      destination: destination,
      onProgress: (progress) {
        if (!mounted) return;
        setState(() => _download = progress);
      },
    );
    // Close обязательно и при отмене: иначе сокет остаётся открытым.
    _downloader = null;
    downloader.dispose();

    if (!mounted) return;
    // Отменённое/неудачное скачивание не должно превращаться в готовый
    // файл: path здесь null, а сообщение об отмене остаётся в прогрессе.
    if (path != null) {
      setState(() {
        _downloadedPath = path;
        _download = DownloadProgress(
          path: path,
          received: _download.received,
          total: _download.total,
        );
      });
    }

    // Android: сразу отдаём файл системному установщику пакетов — он сам
    // попросит разрешение на установку из источника, если его не выдано.
    if (path != null && installSupported) {
      await _runInstall(path);
      return;
    }

    // Десктоп: файл уже лежит во временном каталоге, дальше нужно только
    // подтвердить запуск помощника — сам себя подменить процесс не может.
    if (path != null && desktopUpdateSupported) {
      setState(() {
        _download = DownloadProgress(
          path: path,
          received: _download.received,
          total: _download.total,
        );
      });
    }
  }

  /// Подготовить и запустить помощник автообновления на десктопе.
  ///
  /// Помощник ждёт выхода приложения, распаковывает архив поверх каталога
  /// с EXE и перезапускает новую версию. До подтверждения ничего не
  /// запускается: файл остаётся во временных файлах.
  Future<void> _applyDesktopUpdate(String path) async {
    final appDirectory = AppLog.executableDirectory;
    if (appDirectory == null || appDirectory.isEmpty) {
      AppLog.warn('обновление: каталог приложения не определён');
      if (!mounted) return;
      setState(() {
        _download = const DownloadProgress(
          error: 'не удалось определить папку с приложением',
        );
      });
      return;
    }

    final started = await launchApplyHelper(path, appDirectory);
    AppLog.stage('обновление: помощник запущен=$started ($path)');
    if (!started) {
      if (!mounted) return;
      setState(() {
        _download = const DownloadProgress(
          error: 'не удалось запустить помощник обновления',
        );
      });
      return;
    }

    if (!mounted) return;
    // Помощник дождётся выхода и подменит файлы: приложение завершается
    // сразу, поэтому UI больше не обновляем.
    exit(0);
  }

  /// Отменить скачивание.
  ///
  /// Бывшая версия только обнуляла `_download`: файл продолжал писаться на
  /// диск, а кнопка «Отменить» выглядела нажатой впустую. Теперь вызывается
  /// cancel() загрузчика — он рвёт стрим и сообщает результат.
  void _cancelDownload() {
    final downloader = _downloader;
    if (downloader == null) {
      if (!mounted) return;
      setState(() => _download = const DownloadProgress());
      return;
    }
    AppLog.stage('пользователь отменил скачивание обновления');
    downloader.cancel();
  }

  /// Передать скачанный APK системному установщику.
  Future<void> _runInstall(String path) async {
    final result = await installApk(path);
    if (!mounted) return;
    setState(() {
      _download = DownloadProgress(
        error: result.ok ? null : result.message,
        path: result.ok ? path : _downloadedPath,
      );
    });
  }

  /// Строка статуса проверки обновлений для интерфейса.
  ///
  /// Всегда содержит текущую версию приложения: пользователь сразу видит,
  /// на каком релизе работает, и может сверить его с последней версией на
  /// GitHub. Версия дублируется в pubspec.yaml и [kAppVersion].
  String get _updateStatusText {
    final status =
        _checkingUpdate ? 'проверяем…' : (_updateNote ?? 'актуальна');
    return 'Версия $kAppVersion — обновления: $status';
  }

  /// Наблюдатель за жизненным циклом приложения (возврат в фокус).
  AppLifecycleListener? _appLifecycle;

  /// Окно получило фокус: сообщаем источнику о фокусе.
  ///
  /// На Windows Windows.Gaming.Input отдаёт устройства и события только
  /// при фокусе окна, поэтому без активации окна list() пуст всегда.
  /// Перепрашивание списка делает setFocused() сам при переходе
  /// фокус=false -> true; здесь prime() не вызываем — иначе два list()
  /// подряд создавали конфликтующие подписки и убивали поток событий.
  void _onAppResumed() {
    final gamepad = _gamepad;
    if (gamepad is PluginGamepadSource) {
      gamepad.setFocused(true);
    }
  }

  /// Смена фокуса окна: сообщаем источнику геймпада.
  void _onAppStateChanged(AppLifecycleState state) {
    final focused = state == AppLifecycleState.resumed;
    final gamepad = _gamepad;
    if (gamepad is PluginGamepadSource) {
      gamepad.setFocused(focused);
    }
  }

  @override
  void dispose() {
    _stickInitialTimer?.cancel();
    _stickInitialTimer = null;
    _stickRepeatTimer?.cancel();
    _stickRepeatTimer = null;
    _heldStick = null;
    _gamepadSub?.cancel();
    _gamepadSub = null;
    _gamepadStatusSub?.cancel();
    _gamepadStatusSub = null;
    _focusNode.dispose();
    if (_appLifecycle != null) {
      WidgetsBinding.instance.removeObserver(_appLifecycle!);
      _appLifecycle = null;
    }
    // Скачивание могло идти в момент закрытия окна: dispose() помечает
    // загрузчик отменённым, обрывает стрим и гасит колбэк прогресса —
    // setState из уже выгруженного State вызвал бы исключение.
    final downloader = _downloader;
    _downloader = null;
    downloader?.dispose();
    // Только если плагин уже поднят: раньше здесь стоял `late final _sound`,
    // и dispose() заводил AudioPlayer лишь затем, чтобы сразу выбросить его.
    _soundInstance?.dispose();
    // Источник геймпада обязан освободиться: внутри PluginGamepadSource живёт
    // Timer.periodic опроса списка контроллеров, и без dispose() он тикал бы
    // после закрытия виджета.
    _gamepadInstance?.dispose();
    super.dispose();
  }

  /// Реакция на ввод геймпада.
  ///
  /// Крестовина и кнопки срабатывают по нажатию; стик — однократно, а затем
  /// повторяется через [kStickRepeatIntervalMs] после [kStickRepeatInitialDelayMs]
  /// удержания (иначе сетку 3x3 приходилось бы «тыкать» джойстиком).
  void _onGamepadInput(GamepadInputKind kind) {
    if (!mounted) return;
    AppLog.trace('gamepad: нормализованный ввод: $kind');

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
        _toggleSound();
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
    // Каждый build пишется только один раз: раньше лог заполнялся
    // одинаковыми строками и реальные события в нём не находились.
    if (!_buildLogged) {
      _buildLogged = true;
      AppLog.stage('HomePage.build вызван');
    }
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
                        download: _startDownload,
                        cancel: _cancelDownload,
                        install: _runInstall,
                        applyDesktop: _applyDesktopUpdate,
                        progress: _download,
                        downloadedPath: _downloadedPath,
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
                     if (!kIsWeb && (Platform.isAndroid || Platform.isIOS))
                       const SizedBox.shrink()
                     else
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
                    MouseRegion(
                      cursor: _updateNote == null
                          ? SystemMouseCursors.basic
                          : SystemMouseCursors.click,
                      child: GestureDetector(
                        // Повторная проверка: если запрос к GitHub не удался,
                        // тап по статусу запускает _checkForUpdate ещё раз, а не
                        // открывает браузер — это самый быстрый путь «попробовать
                        // снова» для пользователя.
                        onTap: _updateNote == null || _checkingUpdate
                            ? null
                            : () => unawaited(_checkForUpdate()),
                        child: Text(
                          _updateStatusText,
                          style: TextStyle(
                            fontSize: 12,
                            color: _updateNote == null
                                ? Colors.white30
                                : kUpdateAccent,
                            decoration: _updateNote == null || _checkingUpdate
                                ? TextDecoration.none
                                : TextDecoration.underline,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    _ControlHintsWidget(gamepadStatus: _gamepadStatus),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
  }
}

/// Плашка «вышло обновление» со скачиванием артефакта.
///
/// До этой версии кнопка открывала страницу релиза в браузере, и файл
/// искал пользователь. Теперь приложение само скачивает артефакт текущей
/// платформы (кнопка с прогрессом), а на Android сразу отдаёт его
/// системному установщику пакетов.
///
/// Тихой установки нет и не может быть: Android требует, чтобы человек
/// разрешил установку из источника и подтвердил её в системном диалоге.
class _UpdateBanner extends StatefulWidget {
  const _UpdateBanner({
    required this.release,
    required this.onDismiss,
    required this.download,
    required this.cancel,
    required this.install,
    required this.applyDesktop,
    required this.progress,
    required this.downloadedPath,
  });

  final ReleaseInfo release;
  final VoidCallback onDismiss;
  final VoidCallback download;
  final VoidCallback cancel;
  final void Function(String path) install;

  /// Десктоп: запустить помощник и заменить файлы новой версией.
  final void Function(String path) applyDesktop;
  final DownloadProgress progress;
  final String? downloadedPath;

  /// Имя артефакта для текущей платформы (подсказка, что качать).
  String? get asset => updateAssetForPlatform(defaultTargetPlatform);

  @override
  State<_UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends State<_UpdateBanner> {
  /// Инструкция для Android: без неё «разрешите установку» выглядит
  /// необъяснимым системным экраном.
  static const String _androidHint =
      'Откроется системный установщик. Если он попросит разрешение — '
      'включите «Разрешить из этого источника» и подтвердите установку.';

  @override
  Widget build(BuildContext context) {
    // Геттер не промоутится в non-null: нужен локальный снимок значения.
    final assetName = widget.asset;
    final progress = widget.progress;
    final running = progress.running;
    final path = widget.downloadedPath;
    final canDownload = widget.release.assetUrl != null && !running;

    return Material(
      key: const Key('update-banner'),
      color: kUpdateAccent.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(
                  Icons.system_update_alt,
                  size: 20,
                  color: kUpdateAccent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Вышло обновление ${widget.release.tagName}',
                        style: const TextStyle(fontSize: 13),
                      ),
                      // На какой платформе какой файл — чтобы не гадать.
                      if (assetName != null) ...<Widget>[
                        Text(
                          assetName,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white54,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (running)
                  TextButton(
                    key: const Key('update-cancel'),
                    onPressed: widget.cancel,
                    child: const Text('Отмена'),
                  )
                else if (path != null && installSupported)
                  TextButton(
                    key: const Key('update-install'),
                    onPressed: () => widget.install(path),
                    child: const Text('Установить'),
                  )
                else if (path != null && desktopUpdateSupported)
                  TextButton(
                    key: const Key('update-apply-desktop'),
                    // Помощник подменит файлы и перезапустит приложение:
                    // подтверждение обязательно, тихой замены не бывает.
                    onPressed: () => widget.applyDesktop(path),
                    child: const Text('Установить и перезапустить'),
                  )
                else
                  TextButton(
                    key: const Key('update-download'),
                    // Без прямой ссылки на артефакт качать нечего —
                    // остаётся открыть страницу релиза.
                    onPressed: canDownload
                        ? widget.download
                        : () => openReleaseUrl(widget.release.url),
                    child: Text(canDownload ? 'Скачать' : 'Открыть'),
                  ),
                IconButton(
                  key: const Key('update-dismiss'),
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onDismiss,
                  icon: const Icon(Icons.close, size: 16),
                  tooltip: 'Скрыть',
                ),
              ],
            ),
            // Прогресс: виден и во время скачивания, и после него.
            if (running || progress.error != null || path != null) ...<Widget>[
              const SizedBox(height: 4),
              if (running)
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    key: const Key('update-progress'),
                    value: progress.fraction,
                    minHeight: 4,
                  ),
                ),
              const SizedBox(height: 4),
              Text(
                progress.error ?? progress.describe(),
                style: TextStyle(
                  fontSize: 11,
                  color: progress.error == null
                      ? Colors.white54
                      : const Color(0xFFFF8A80),
                ),
              ),
              if (path != null && installSupported)
                const Text(
                  _androidHint,
                  style: TextStyle(fontSize: 11, color: Colors.white38),
                ),
            ],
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
