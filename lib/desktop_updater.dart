/// Автообновление десктопа (Windows / Linux / macOS) без установщика.
///
/// Ограничение платформы: работающий mwttt.exe заблокирован системой, поэтому
/// подменить его из себя приложение не может. Схема такая:
///
/// 1. скачанный архив и скрипт-помощник кладутся во временный каталог
///    (в постоянных папках до применения обновления ничего не появляется);
/// 2. помощник запускается отдельным процессом и доживает до выхода
///    приложения (ждёт, пока бинарник перестанет быть заблокированным);
/// 3. распаковывает архив поверх каталога с EXE, перезапускает новую версию
///    и удаляет временный каталог вместе с собой.
///
/// Функции раздельные и без побочных эффектов там, где это возможно: генерация
/// скриптов покрыта тестами в update_scripts_test.dart, здесь остаются
/// только файловые и процессные операции.
library;

import 'dart:io';

import 'logger.dart';
import 'update_scripts.dart';

/// Результат подготовки автообновления.
class DesktopUpdateResult {
  const DesktopUpdateResult({required this.ok, this.message, this.scriptPath});

  /// Помощник запущен и приложение может завершаться.
  final bool ok;

  /// Что показать пользователю при неудаче.
  final String? message;

  /// Путь к созданному скрипту-помощнику (для теста и лога).
  final String? scriptPath;
}

/// Функция-хук для тестов: реальный запуск процесса подменяется.
typedef ScriptRunner = bool Function(String scriptPath);

/// Каталог-хранилище обновления: во временных файлах, а не в постоянных
/// папках — до применения там ничего не остаётся.
Directory updateStagingDirectory(String baseDirectory) {
  return Directory('$baseDirectory${Platform.pathSeparator}$kUpdateStagingDirName');
}

/// Имя файла архива обновления для текущей платформы.
///
/// null — платформа не поддерживается (например, Android, где обновление
/// идёт через системный установщик пакетов).
String? desktopArchiveName({required bool isWindows, required bool isLinux}) {
  if (isWindows) return 'mwttt-windows.zip';
  if (isLinux) return 'mwttt-linux.tar.gz';
  return null;
}

/// Сгенерировать и записать скрипт-помощник, вернуть его путь.
///
/// Исключений не бросает: неудача записи — обычная ситуация (нет прав, диск),
/// и о ней лучше сообщить текстом, чем уронить интерфейс.
Future<DesktopUpdateResult> writeApplyScript({
  required String archivePath,
  required String appDirectory,
  required bool isWindows,
  required bool isLinux,
}) async {
  final script = isWindows
      ? windowsApplyScript(archivePath: archivePath, appDirectory: appDirectory)
      : linuxApplyScript(archivePath: archivePath, appDirectory: appDirectory);
  final name = isWindows ? kWindowsScriptName : kLinuxScriptName;
  final path =
      '$appDirectory${Platform.pathSeparator}$kUpdateStagingDirName${Platform.pathSeparator}$name';

  try {
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsString(script, flush: true);
    AppLog.stage('обновление: скрипт-помощник записан — $path');
    return DesktopUpdateResult(ok: true, scriptPath: path);
  } catch (error) {
    AppLog.error('обновление: не удалось записать скрипт-помощник', error);
    return DesktopUpdateResult(
      ok: false,
      message: 'не удалось подготовить обновление: $error',
    );
  }
}

/// Запустить помощник detached-процессом.
///
/// На Windows это powershell с обходом ExecutionPolicy для одного процесса,
/// на Unix — bash. Возвращает false, если процесс не запустился.
bool launchApplyScript(String scriptPath, {ScriptRunner? runner}) {
  final run = runner ?? _runDetached;
  try {
    final ok = run(scriptPath);
    if (ok) {
      AppLog.stage('обновление: помощник запущен, можно завершать работу');
    } else {
      AppLog.warn('обновление: помощник не запустился');
    }
    return ok;
  } catch (error) {
    AppLog.error('обновление: запуск помощника упал', error);
    return false;
  }
}

/// Командные аргументы запуска помощника по платформе.
List<String> _applyArguments(String scriptPath) {
  if (Platform.isWindows) {
    return <String>[
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      scriptPath,
    ];
  }
  return <String>[scriptPath];
}

/// Исполняемый файл помощника по платформе.
String get _applyExecutable => Platform.isWindows ? 'powershell.exe' : 'bash';

/// Реальный запуск помощника, который доживёт до выхода приложения.
///
/// Сначала пробуем detached-режим: он гарантированно переживает родителя.
/// Если платформа его не поддерживает (исключение от dart:io) — запускаем
/// обычным процессом: приложение сразу завершается через exit(0), а дочерний
/// процесс на Windows и Unix не убивается автоматически при выходе родителя,
/// поэтому помощник всё равно отработает распаковку.
///
/// Future из Process.start намеренно не ожидается: приложение завершается
/// сразу после вызова, и ждать завершения процесса бессмысленно. Но ошибки
/// запуска (нет powershell.exe, нет прав) перехватываются синхронно.
bool _runDetached(String scriptPath) {
  final executable = _applyExecutable;
  final arguments = _applyArguments(scriptPath);
  try {
    final process = Process.start(
      executable,
      arguments,
      mode: ProcessStartMode.detached,
    );
    // Падение Future (например, исполняемый файл не найден) иначе
    // осталось бы необработанным и молча пропало бы из лога.
    process.then(
      (_) {},
      onError: (Object error) {
        AppLog.warn('обновление: detached-процесс не поднялся ($error)');
      },
    );
    return true;
  } catch (detachedError) {
    AppLog.warn(
      'обновление: detached недоступен ($detachedError), запускаю обычным процессом',
    );
  }
  try {
    final process = Process.start(executable, arguments);
    process.then(
      (_) {},
      onError: (Object error) {
        AppLog.error('обновление: помощник не запустился', error);
      },
    );
    return true;
  } catch (error) {
    AppLog.error('обновление: помощник не запустился', error);
    return false;
  }
}

/// Удалить временный каталог обновления (если приложение не обновилось).
void cleanupStaging(String appDirectory) {
  try {
    final dir = Directory(updateStagingDirectory(appDirectory).path);
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
      AppLog.stage('обновление: временный каталог убран');
    }
  } catch (error) {
    AppLog.warn('обновление: временный каталог не убран ($error)');
  }
}
