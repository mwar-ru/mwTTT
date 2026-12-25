/// Автообновление десктопа (Windows / Linux / macOS) без установщика.
///
/// Ограничение платформы: работающий mwttt.exe заблокирован системой, поэтому
/// подменить его из себя приложение не может. Схема такая:
///
/// 1. скачанный архив лежит во временных файлах;
/// 2. родитель запускает второй экземпляр самого mwttt.exe со флагом
///    `--mwttt-apply-update <архив> <каталог приложения>` и сразу завершается;
/// 3. помощник дожидается освобождения EXE, распаковывает архив пакетом
///    `archive`, заменяет файлы и запускает новую версию.
///
/// Внешних скриптов и интерпретаторов (PowerShell/bash) больше нет: вся
/// логика помощника — в `update_apply.dart`, а здесь только запуск процесса.
library;

import 'dart:async';
import 'dart:io';

import 'logger.dart';
import 'update_apply.dart';

/// Имя файла архива обновления для текущей платформы.
///
/// null — платформа не поддерживается (например, Android, где обновление
/// идёт через системный установщик пакетов).
String? desktopArchiveName({required bool isWindows, required bool isLinux}) {
  if (isWindows) return 'mwttt-windows.zip';
  if (isLinux) return 'mwttt-linux.tar.gz';
  return null;
}

/// Функция-хук для тестов: реальный запуск процесса подменяется.
typedef HelperRunner = Future<bool> Function(List<String> arguments);

/// Запустить встроенного помощника — второй экземпляр этого же EXE.
///
/// Помощник переживает родителя: `ProcessStartMode.detached` гарантирует это
/// на Windows и Unix. Если платформа detached не поддерживает — запускаем
/// обычным процессом: дочерний процесс не убивается при выходе родителя, а
/// родитель завершается сразу через `exit(0)`, поэтому помощник всё равно
/// отработает замену. Ожидаем только спавн процесса (`Process.start`), а не
/// его завершение: приложение завершается сразу после возврата, но ошибки
/// запуска перехватываются через `onError`.
Future<bool> launchApplyHelper(String archivePath, String appDirectory, {HelperRunner? runner}) async {
  final run = runner ?? _runDetached;
  final arguments = <String>[kApplyUpdateFlag, archivePath, appDirectory];
  try {
    final ok = await run(arguments);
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

/// Реальный запуск помощника, который доживёт до выхода приложения.
Future<bool> _runDetached(List<String> arguments) async {
  final executable = Platform.resolvedExecutable;
  try {
    final process = await Process.start(
      executable,
      arguments,
      mode: ProcessStartMode.detached,
    );
    unawaited(process.exitCode.then(
      (_) {},
      onError: (Object error) {
        AppLog.warn('обновление: detached-процесс не поднялся ($error)');
      },
    ));
    return true;
  } catch (detachedError) {
    AppLog.warn(
      'обновление: detached недоступен ($detachedError), запускаю обычным процессом',
    );
  }
  try {
    final process = await Process.start(executable, arguments);
    unawaited(process.exitCode.then(
      (_) {},
      onError: (Object error) {
        AppLog.error('обновление: помощник не запустился', error);
      },
    ));
    return true;
  } catch (error) {
    AppLog.error('обновление: помощник не запустился', error);
    return false;
  }
}
