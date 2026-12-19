/// Проверка подготовки автообновления десктопа.
///
/// Реальные процессы и запись в каталог приложения не запускаются: путь
/// скрипта передаётся в хук [ScriptRunner], а выбор архива проверяется по
/// флагам платформы.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mwttt/desktop_updater.dart';
import 'package:mwttt/update_scripts.dart';

void main() {
  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('mwttt-update'));
  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  group('выбор архива по платформе', () {
    test('Windows — zip', () {
      expect(
        desktopArchiveName(isWindows: true, isLinux: false),
        'mwttt-windows.zip',
      );
    });

    test('Linux — tar.gz', () {
      expect(
        desktopArchiveName(isWindows: false, isLinux: true),
        'mwttt-linux.tar.gz',
      );
    });

    test('прочая платформа — обновления нет', () {
      expect(desktopArchiveName(isWindows: false, isLinux: false), isNull);
    });
  });

  group('каталог обновления', () {
    test('создаётся внутри переданного каталога', () {
      final dir = updateStagingDirectory(temp.path);

      expect(dir.path, startsWith(temp.path));
      expect(dir.path, contains(kUpdateStagingDirName));
    });

    test('убирается cleanupStaging', () {
      final dir = updateStagingDirectory(temp.path);
      dir.createSync(recursive: true);
      File('${dir.path}${Platform.pathSeparator}x').writeAsStringSync('x');

      cleanupStaging(temp.path);

      expect(dir.existsSync(), isFalse);
    });

    test('отсутствие каталога не бросает исключений', () {
      expect(() => cleanupStaging(temp.path), returnsNormally);
    });
  });

  group('запуск помощника', () {
    test('хук получает путь к скрипту', () {
      String? captured;

      final ok = launchApplyScript(
        '/tmp/mwttt-apply.sh',
        runner: (path) {
          captured = path;
          return true;
        },
      );

      expect(ok, isTrue);
      expect(captured, '/tmp/mwttt-apply.sh');
    });

    test('исключение в хуке не роняет вызывающий код', () {
      final ok = launchApplyScript(
        '/tmp/mwttt-apply.sh',
        runner: (_) => throw StateError('нет bash'),
      );

      expect(ok, isFalse);
    });
  });

  group('запись скрипта-помощника', () {
    test('скрипт создаётся в каталоге обновления', () async {
      final result = await writeApplyScript(
        archivePath: '${temp.path}${Platform.pathSeparator}a.zip',
        appDirectory: temp.path,
        isWindows: true,
        isLinux: false,
      );

      expect(result.ok, isTrue);
      expect(result.scriptPath, isNotNull);
      expect(result.scriptPath, contains(kUpdateStagingDirName));
      expect(File(result.scriptPath!).existsSync(), isTrue);
      // Тело скрипта содержит путь к архиву.
      expect(
        File(result.scriptPath!).readAsStringSync(),
        contains('a.zip'),
      );
    });

    test('Linux-скрипт выбирается по флагу платформы', () async {
      final result = await writeApplyScript(
        archivePath: '${temp.path}${Platform.pathSeparator}a.tar.gz',
        appDirectory: temp.path,
        isWindows: false,
        isLinux: true,
      );

      expect(result.ok, isTrue);
      expect(result.scriptPath, endsWith(kLinuxScriptName));
    });

    test('недоступный каталог — понятная ошибка, без исключения', () async {
      // Файл вместо каталога: создание скрипта внутри обязательно упадёт.
      final blocker = File('${temp.path}${Platform.pathSeparator}blocker')
        ..writeAsStringSync('x');

      final result = await writeApplyScript(
        archivePath: '${temp.path}${Platform.pathSeparator}a.zip',
        appDirectory: blocker.path,
        isWindows: true,
        isLinux: false,
      );

      expect(result.ok, isFalse);
      expect(result.message, isNotNull);
    });
  });
}
