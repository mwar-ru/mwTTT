/// Файловое логирование хода выполнения приложения.
///
/// Отладка «пустого окна» на Windows: в release-сборке консоль рядом с EXE
/// никто не открывает, а CrashLog пишет только падения. Этот лог пишется по
/// мере выполнения, поэтому по нему видно, дошёл ли запуск до runApp, до
/// первого кадра и до инициализации нативных плагинов.
///
/// Каталог выбирается по порядку:
/// 1. рядом с исполняемым файлом (основной случай для десктопа);
/// 2. каталог данных пользователя (%LOCALAPPDATA%\mwTTT, ~/.local/share/mwTTT);
/// 3. системный временный каталог.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';

/// Уровень записи.
enum LogLevel { trace, info, warn, error }

/// Имя файла лога.
const String kLogFileName = 'mwttt-run.log';

/// Подкаталог в каталоге данных пользователя (запасной вариант).
const String kLogDataSubdir = 'mwTTT';

/// Лог в файл рядом с приложением.
///
/// Все методы молчат при недоступном логе: логирование не должно ронять
/// приложение, тем более уже падающее.
class AppLog {
  const AppLog._();

  static RandomAccessFile? _file;
  static String? _path;
  static String? _initError;
  static List<String> _candidates = <String>[];
  static DateTime _startedAt = DateTime.now();
  static bool _echo = true;
  static int _lines = 0;

  /// Путь к открытому логу (null, если лог не создан).
  static String? get path => _path;

  /// Причина, по которой лог не удалось создать.
  static String? get initError => _initError;

  /// Число записанных строк (для тестов).
  static int get lines => _lines;

  /// Каталог, которые перебираются при открытии лога.
  static List<String> get candidates => List<String>.unmodifiable(_candidates);

  /// Каталог рядом с исполняемым файлом (null, если не определить).
  static String? get executableDirectory {
    try {
      final executable = Platform.resolvedExecutable;
      if (executable.isEmpty) return null;
      return File(executable).parent.path;
    } catch (_) {
      return null;
    }
  }

  /// Запасные каталоги: данные пользователя, затем временный.
  static List<String> fallbackDirectories() {
    final result = <String>[];
    for (final candidate in <String?>[
      Platform.environment['LOCALAPPDATA'],
      Platform.environment['XDG_DATA_HOME'],
      Platform.environment['HOME'],
    ]) {
      if (candidate == null || candidate.isEmpty) continue;
      result.add('$candidate${Platform.pathSeparator}$kLogDataSubdir');
    }
    try {
      result.add(Directory.systemTemp.path);
    } catch (_) {
      // Временный каталог недоступен — остаётся то, что уже собрано.
    }
    return result;
  }

  /// Открыть лог. Никогда не бросает исключений.
  ///
  /// [directory] позволяет указать каталог явно (тесты).
  /// [echo] — дублировать записи в stdout; по умолчанию берётся из
  /// переменной окружения MWTTT_LOG_ECHO (в CI её выключают: сотни строк
  /// в логе скрывают реальную причину падения).
  static void init({Directory? directory, bool? echo}) {
    _echo = echo ?? _echoFromEnvironment();
    _candidates = <String>[
      if (directory != null) directory.path,
      ...fallbackDirectories(),
    ];
    // Каталог рядом с EXE — первый кандидат. Добавляется отдельно, а не
    // через spread: executableDirectory может быть null, и spread
    // List<String?> в List<String> — ошибка типов.
    if (directory == null) {
      final exeDir = executableDirectory;
      if (exeDir != null) _candidates.insert(0, exeDir);
    }

    for (final candidate in _candidates) {
      if (_tryOpen(candidate)) return;
    }
    _initError = 'не удалось создать $kLogFileName ни в одном каталоге';
    if (_echo) debugPrint('mwTTT: $_initError');
  }

  static bool _tryOpen(String directory) {
    try {
      final dir = Directory(directory);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final file = File('${dir.path}${Platform.pathSeparator}$kLogFileName');
      // Синхронный доступ с немедленным flush: лог должен оставаться
      // читаемым даже если приложение упадёт на следующем шаге.
      _file = file.openSync(mode: FileMode.append);
      _path = file.path;
      _initError = null;
      info('лог открыт: ${file.path}');
      return true;
    } catch (_) {
      _file = null;
      _path = null;
      return false;
    }
  }

  /// Эхо в stdout включено, если MWTTT_LOG_ECHO не выставлен в false.
  static bool _echoFromEnvironment() {
    try {
      final value = Platform.environment['MWTTT_LOG_ECHO'];
      if (value == null) return true;
      return value.trim().toLowerCase() != 'false';
    } catch (_) {
      return true;
    }
  }

  /// Записать этап запуска.
  static void stage(String name) => info('stage: $name');

  static void info(String message) => _write(LogLevel.info, message);

  static void warn(String message) => _write(LogLevel.warn, message);

  static void trace(String message) => _write(LogLevel.trace, message);

  static void error(String message, [Object? error, StackTrace? stack]) {
    _write(LogLevel.error, error == null ? message : '$message: $error');
    if (stack != null) _write(LogLevel.error, stack.toString());
  }

  static void _write(LogLevel level, String message) {
    final now = DateTime.now();
    final elapsed = now.difference(_startedAt).inMilliseconds;
    final line =
        '${now.toIso8601String()} +${elapsed}ms [${level.name.toUpperCase()}] $message';

    if (_echo) debugPrint('mwTTT: $line');

    final file = _file;
    if (file == null) return;
    try {
      file.writeStringSync('$line\n');
      file.flushSync();
      _lines++;
    } catch (_) {
      // Ошибка записи лога не должна мешать работе приложения.
    }
  }

  /// Закрыть лог (тесты, завершение работы).
  static void close() {
    final file = _file;
    _file = null;
    _path = null;
    _initError = null;
    _lines = 0;
    try {
      file?.closeSync();
    } catch (_) {
      // Уже закрыт.
    }
  }
}
