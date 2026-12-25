/// Встроенный помощник автообновления десктопа.
///
/// Работающий `mwttt.exe` заблокирован системой, поэтому подменить его из
/// себя приложение не может. Раньше для этого генерировался внешний скрипт
/// (PowerShell/bash): он запускался detached-процессом, ждал выхода
/// приложения, распаковывал архив и перезапускал новую версию. Такой подход
/// хрупкий: скрипт пишется в каталог рядом с EXE (OneDrive/Program Files),
/// detached-запуск не гарантирован, а сам скрипт — чёрный ящик.
///
/// Теперь помощник — это сам `mwttt.exe`, запущенный со специальным флагом
/// `--mwttt-apply-update <архив> <каталог приложения>`. Никаких внешних
/// скриптов и интерпретаторов: распаковка делается пакетом `archive`
/// (zip / tar.gz), копирование — с повторами, а при заблокированном EXE
/// старый бинарник переносится в backup и заменяется новым.
///
/// Родитель запускает помощник и сразу завершается; помощник дожидается,
/// пока EXE перестанет быть заблокированным, заменяет файлы и запускает
/// новую версию.
library;

import 'dart:async';
import 'dart:io';

import 'package:archive/archive_io.dart';

import 'logger.dart';

/// Флаг, по которому `main` переключается в режим помощника.
const String kApplyUpdateFlag = '--mwttt-apply-update';

/// Через сколько секунд помощник перестаёт ждать освобождения EXE.
///
/// Дальше замена выполняется всё равно: приложение могло упасть.
const int kApplyWaitSeconds = 40;

/// Исполняемый файл внутри распакованного бандла (Windows).
const String kWindowsExeName = 'mwttt.exe';

/// Исполняемый файл внутри распакованного бандла (Linux/macOS).
const String kLinuxExeName = 'mwttt';

/// Запрос на применение обновления, распознанный из аргументов запуска.
class ApplyUpdateRequest {
  const ApplyUpdateRequest({required this.archivePath, required this.appDirectory});

  /// Путь к скачанному архиву (zip или tar.gz).
  final String archivePath;

  /// Каталог с установленным приложением (рядом с EXE).
  final String appDirectory;
}

/// Распознать режим помощника по аргументам запуска.
///
/// Возвращает null, если флаг отсутствует или аргументы неполные — тогда
/// `main` работает как обычное приложение.
ApplyUpdateRequest? parseApplyUpdateArgs(List<String> args) {
  final index = args.indexOf(kApplyUpdateFlag);
  if (index < 0 || index + 2 >= args.length) return null;
  final archivePath = args[index + 1].trim();
  final appDirectory = args[index + 2].trim();
  if (archivePath.isEmpty || appDirectory.isEmpty) return null;
  return ApplyUpdateRequest(archivePath: archivePath, appDirectory: appDirectory);
}

/// Имя исполняемого файла для платформы.
String exeNameForPlatform({required bool isWindows, required bool isLinux}) {
  if (isWindows) return kWindowsExeName;
  return kLinuxExeName;
}

/// Пауза между попытками (хук для тестов).
typedef ApplySleep = Future<void> Function(Duration duration);

/// Проверка, что файл можно открыть для записи (хук для тестов).
typedef ApplyProbe = bool Function(String path);

/// Запуск новой версии (хук для тестов).
typedef ApplyLauncher = Future<bool> Function(String exe, String workingDirectory);

/// Ждать, пока исполняемый файл перестанет быть заблокированным.
///
/// На Windows работающий EXE нельзя перезаписать; помощник опрашивает файл
/// до дедлайна. `FileMode.append` не усекает файл, в отличие от `write`.
Future<bool> waitForExecutableFree(
  String exePath, {
  Duration timeout = const Duration(seconds: kApplyWaitSeconds),
  Duration poll = const Duration(milliseconds: 500),
  ApplySleep? sleep,
  ApplyProbe? probe,
}) async {
  final test = probe ?? _probeWritable;
  final wait = sleep ?? Future<void>.delayed;
  final deadline = DateTime.now().add(timeout);
  while (true) {
    if (test(exePath)) return true;
    if (DateTime.now().isAfter(deadline)) return false;
    await wait(poll);
  }
}

bool _probeWritable(String path) {
  try {
    final file = File(path).openSync(mode: FileMode.append);
    file.closeSync();
    return true;
  } catch (_) {
    return false;
  }
}

/// Корневой каталог бандла внутри распакованного архива.
///
/// Архивы упакованы как `Compress-Archive -Path dist\\mwttt-windows` /
/// `tar -C dist mwttt-linux`, то есть содержат папку-контейнер. Если EXE
/// лежит прямо в корне распаковки — берём корень, если есть ровно одна
/// подпапка — её содержимое.
Directory findBundleRoot(Directory stage, {required String exeName}) {
  final separator = Platform.pathSeparator;
  if (File('${stage.path}$separator$exeName').existsSync()) return stage;
  final directories = stage
      .listSync(followLinks: false)
      .whereType<Directory>()
      .toList(growable: false);
  if (directories.length == 1) return directories.first;
  return stage;
}

/// Относительный путь файла внутри [root] (без разделителей платформы).
String _relativePath(Directory root, File file) {
  final prefix = root.path.endsWith(Platform.pathSeparator)
      ? root.path
      : '${root.path}${Platform.pathSeparator}';
  return file.path.startsWith(prefix) ? file.path.substring(prefix.length) : file.path;
}

/// Скопировать файл с повторами, пока система не отпустит заблокированные.
Future<void> _copyWithRetry(
  File source,
  File destination, {
  required int attempts,
  required Duration retryDelay,
  required ApplySleep sleep,
}) async {
  Object? lastError;
  for (var attempt = 0; attempt < attempts; attempt++) {
    try {
      await destination.parent.create(recursive: true);
      await source.copy(destination.path);
      return;
    } catch (error) {
      lastError = error;
      if (attempt < attempts - 1) await sleep(retryDelay);
    }
  }
  throw lastError ?? FileSystemException('копирование не удалось', source.path);
}

/// Перенести содержимое [source] поверх [target].
///
/// EXE копируется последним: пока он на месте, каталог выглядит целым.
/// Если EXE всё ещё заблокирован после повторов, старый бинарник
/// переносится в backup (`<exe>.old`) и заменяется новым.
Future<void> copyBundle({
  required Directory source,
  required Directory target,
  required String exeName,
  bool isWindows = true,
  int attempts = 6,
  Duration retryDelay = const Duration(milliseconds: 300),
  ApplySleep? sleep,
}) async {
  final wait = sleep ?? Future<void>.delayed;
  final files = source
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .toList(growable: false);
  bool isExecutable(File file) => _relativePath(source, file) == exeName;
  files.sort((a, b) {
    final aExe = isExecutable(a);
    final bExe = isExecutable(b);
    if (aExe == bExe) return a.path.compareTo(b.path);
    return aExe ? 1 : -1;
  });
  for (final file in files) {
    final destination = File(
      '${target.path}${Platform.pathSeparator}${_relativePath(source, file)}',
    );
    if (!isExecutable(file)) {
      await _copyWithRetry(file, destination, attempts: attempts, retryDelay: retryDelay, sleep: wait);
      continue;
    }
    try {
      await _copyWithRetry(file, destination, attempts: attempts, retryDelay: retryDelay, sleep: wait);
    } catch (_) {
      // EXE держит система: уводим старый бинарник в backup и ставим новый.
      final backup = File('${destination.path}.old');
      if (backup.existsSync()) await backup.delete();
      if (destination.existsSync()) await destination.rename(backup.path);
      await _copyWithRetry(file, destination, attempts: 2, retryDelay: retryDelay, sleep: wait);
    }
    if (!isWindows) await _makeExecutable(destination);
  }
}

Future<void> _makeExecutable(File file) async {
  try {
    await Process.run('chmod', <String>['+x', file.path]);
  } catch (_) {
    // Нет прав на chmod — запуск новой версии решит, что делать.
  }
}

/// Применить скачанное обновление: распаковать, заменить файлы, перезапустить.
///
/// Возвращает true, если новая версия запущена. Исключений не бросает —
/// неудача пишется в лог, а `main` завершается с кодом 1.
Future<bool> applyDesktopUpdate({
  required String archivePath,
  required String appDirectory,
  bool? isWindows,
  bool? isLinux,
  Duration waitTimeout = const Duration(seconds: kApplyWaitSeconds),
  ApplySleep? sleep,
  ApplyLauncher? launcher,
}) async {
  final windows = isWindows ?? Platform.isWindows;
  final linux = isLinux ?? Platform.isLinux;
  final exeName = exeNameForPlatform(isWindows: windows, isLinux: linux);
  final separator = Platform.pathSeparator;
  final exePath = '$appDirectory$separator$exeName';
  final launch = launcher ?? _launchDetached;
  Directory? stage;
  try {
    AppLog.stage('обновление: помощник запущен ($archivePath -> $appDirectory)');
    await waitForExecutableFree(exePath, timeout: waitTimeout, sleep: sleep);
    stage = Directory(
      '${Directory.systemTemp.path}$separator'
      'mwttt-unpack-${pid}-${DateTime.now().millisecondsSinceEpoch}',
    );
    await stage.create(recursive: true);
    await extractFileToDisk(archivePath, stage.path);
    final root = findBundleRoot(stage, exeName: exeName);
    if (!File('${root.path}$separator$exeName').existsSync()) {
      throw StateError('EXE не найден в архиве: $archivePath');
    }
    await copyBundle(
      source: root,
      target: Directory(appDirectory),
      exeName: exeName,
      isWindows: windows,
      sleep: sleep,
    );
    if (!File(exePath).existsSync()) {
      throw StateError('EXE не найден после обновления: $exePath');
    }
    final started = await launch(exePath, appDirectory);
    if (!started) {
      AppLog.warn('обновление: новая версия не запустилась');
      return false;
    }
    try {
      await File(archivePath).delete();
    } catch (_) {
      // Архив останется в папке загрузок — не критично.
    }
    AppLog.stage('обновление: новая версия запущена');
    return true;
  } catch (error, stack) {
    AppLog.error('обновление: помощник не справился', error, stack);
    return false;
  } finally {
    try {
      await stage?.delete(recursive: true);
    } catch (_) {
      // Временная папка подчистится системой.
    }
  }
}

/// Запуск процесса: сначала detached (переживает родителя), при ошибке — обычный.
///
/// ВАЖНО: у detached-процесса `exitCode` недоступен — геттер бросает
/// `BadStateError` синхронно при обращении. Раньше подписка на `exitCode`
/// кидала исключение в `catch`, и fallback спавнил ВТОРОЙ процесс: помощник
/// и новая версия запускались дважды (лог 0.7.17). Поэтому после успешного
/// `Process.start` в detached-режиме ничего больше не трогаем.
typedef ProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  ProcessStartMode mode,
});

Future<Process> _defaultProcessStarter(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  ProcessStartMode mode = ProcessStartMode.normal,
}) {
  return Process.start(
    executable,
    arguments,
    workingDirectory: workingDirectory,
    mode: mode,
  );
}

/// Запустить [executable] detached-процессом, чтобы он пережил родителя.
///
/// Возвращает true, если спавн состоялся. При ошибке detached-запуска
/// пробует обычный процесс (дочерний не убивается при выходе родителя,
/// если родитель завершается сразу).
Future<bool> launchProcessDetached(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  ProcessStarter? starter,
}) async {
  final start = starter ?? _defaultProcessStarter;
  try {
    await start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      mode: ProcessStartMode.detached,
    );
    // exitCode у detached недоступен — не читаем. Сам факт возврата
    // Process.start означает, что спавн состоялся.
    return true;
  } catch (detachedError) {
    AppLog.warn('обновление: detached недоступен ($detachedError), запускаю обычным процессом');
  }
  try {
    final process = await start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
    );
    unawaited(process.exitCode.then((_) {}, onError: (Object error) {
      AppLog.error('обновление: запущенный процесс не поднялся', error);
    }));
    return true;
  } catch (error) {
    AppLog.error('обновление: процесс не запустился', error);
    return false;
  }
}

/// Запустить новую версию detached-процессом, чтобы она пережила помощника.
Future<bool> _launchDetached(String exe, String workingDirectory) =>
    launchProcessDetached(exe, const <String>[], workingDirectory: workingDirectory);
