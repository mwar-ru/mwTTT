/// Проверка встроенного помощника обновления: ожидание освобождения EXE,
/// поиск корня бандла, копирование файлов с повторами и применение zip.
///
/// Сеть и реальный запуск процессов не трогаем: паузы, проверка файла
/// и запуск новой версии подменяются хуками.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mwttt/update_apply.dart';

void main() {
  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('mwttt-apply'));
  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  group('ожидание освобождения исполняемого файла', () {
    test('сразу свободен — без пауз', () async {
      var polls = 0;
      final free = await waitForExecutableFree(
        'x',
        probe: (_) => true,
        sleep: (_) async => polls++,
      );

      expect(free, isTrue);
      expect(polls, 0);
    });

    test('освобождается после нескольких опросов', () async {
      var attempts = 0;
      final free = await waitForExecutableFree(
        'x',
        timeout: const Duration(seconds: 5),
        poll: const Duration(milliseconds: 1),
        probe: (_) => ++attempts > 3,
        sleep: (_) async {},
      );

      expect(free, isTrue);
      expect(attempts, 4);
    });

    test('не освободился за дедлайн — false', () async {
      final free = await waitForExecutableFree(
        'x',
        timeout: Duration.zero,
        poll: const Duration(milliseconds: 1),
        probe: (_) => false,
        sleep: (_) async {},
      );

      expect(free, isFalse);
    });
  });

  group('поиск корня бандла', () {
    test('EXE в корне распаковки', () {
      File('${temp.path}${Platform.pathSeparator}mwttt.exe').writeAsStringSync('x');

      expect(findBundleRoot(temp, exeName: kWindowsExeName).path, temp.path);
    });

    test('ровно одна подпапка — её содержимое', () {
      final inner = Directory('${temp.path}${Platform.pathSeparator}mwttt-windows')
        ..createSync();
      File('${inner.path}${Platform.pathSeparator}mwttt.exe').writeAsStringSync('x');

      expect(findBundleRoot(temp, exeName: kWindowsExeName).path, inner.path);
    });
  });

  group('копирование бандла', () {
    test('файлы и подпапки переносятся', () async {
      final source = Directory('${temp.path}${Platform.pathSeparator}src')
        ..createSync();
      final target = Directory('${temp.path}${Platform.pathSeparator}dst')
        ..createSync();
      File('${source.path}${Platform.pathSeparator}data.txt').writeAsStringSync('data');
      File('${source.path}${Platform.pathSeparator}mwttt.exe').writeAsStringSync('exe');
      Directory('${source.path}${Platform.pathSeparator}data')..createSync();
      File('${source.path}${Platform.pathSeparator}data${Platform.pathSeparator}icon.png')
          .writeAsStringSync('png');

      await copyBundle(
        source: source,
        target: target,
        exeName: kWindowsExeName,
        sleep: (_) async {},
      );

      expect(
        File('${target.path}${Platform.pathSeparator}data.txt').readAsStringSync(),
        'data',
      );
      expect(
        File('${target.path}${Platform.pathSeparator}mwttt.exe').readAsStringSync(),
        'exe',
      );
      expect(
        File('${target.path}${Platform.pathSeparator}data${Platform.pathSeparator}icon.png')
            .readAsStringSync(),
        'png',
      );
    });
  });

  group('launchProcessDetached', () {
    test('успешный detached — ровно один запуск, без fallback', () async {
      var calls = 0;
      ProcessStartMode? usedMode;
      final ok = await launchProcessDetached('mwttt.exe', const <String>[], starter: (exe, args, {workingDirectory, mode = ProcessStartMode.normal}) async {
        calls++;
        usedMode = mode;
        return _FakeProcess();
      });
      expect(ok, isTrue);
      expect(calls, 1);
      expect(usedMode, ProcessStartMode.detached);
    });

    test('ошибка detached — fallback обычным процессом', () async {
      final modes = <ProcessStartMode>[];
      final ok = await launchProcessDetached('mwttt.exe', const <String>[], starter: (exe, args, {workingDirectory, mode = ProcessStartMode.normal}) async {
        modes.add(mode);
        if (mode == ProcessStartMode.detached) {
          throw StateError('detached недоступен');
        }
        return _FakeProcess();
      });
      expect(ok, isTrue);
      expect(modes, [ProcessStartMode.detached, ProcessStartMode.normal]);
    });

    test('обе попытки упали — false', () async {
      final ok = await launchProcessDetached('mwttt.exe', const <String>[], starter: (exe, args, {workingDirectory, mode = ProcessStartMode.normal}) async {
        throw StateError('не запустился');
      });
      expect(ok, isFalse);
    });
  });

  group('применение обновления из zip', () {
    test('распаковывает, заменяет файлы и запускает новую версию', () async {
      final appDir = Directory('${temp.path}${Platform.pathSeparator}app')
        ..createSync();
      File('${appDir.path}${Platform.pathSeparator}mwttt.exe').writeAsStringSync('old');
      final archivePath = '${temp.path}${Platform.pathSeparator}mwttt-windows.zip';
      final archive = Archive();
      archive.addFile(
        ArchiveFile('mwttt-windows/mwttt.exe', 3, utf8.encode('new')),
      );
      archive.addFile(
        ArchiveFile('mwttt-windows/data.txt', 5, utf8.encode('fresh')),
      );
      final bytes = ZipEncoder().encode(archive);
      await File(archivePath).writeAsBytes(bytes);

      var launched = <String>[];
      final ok = await applyDesktopUpdate(
        archivePath: archivePath,
        appDirectory: appDir.path,
        isWindows: true,
        isLinux: false,
        waitTimeout: Duration.zero,
        sleep: (_) async {},
        launcher: (exe, workingDirectory) async {
          launched = <String>[exe, workingDirectory];
          return true;
        },
      );

      expect(ok, isTrue);
      expect(
        File('${appDir.path}${Platform.pathSeparator}mwttt.exe').readAsStringSync(),
        'new',
      );
      expect(
        File('${appDir.path}${Platform.pathSeparator}data.txt').readAsStringSync(),
        'fresh',
      );
      expect(launched, <String>[exePathOf(appDir), appDir.path]);
    });
  });
}

class _FakeProcess extends Fake implements Process {
  @override
  Future<int> get exitCode => Future<int>.value(0);
}

String exePathOf(Directory dir) =>
    '${dir.path}${Platform.pathSeparator}$kWindowsExeName';
