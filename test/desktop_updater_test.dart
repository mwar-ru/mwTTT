/// Проверка запуска встроенного помощника автообновления десктопа.
///
/// Реальный процесс не запускается: аргументы передаются в хук
/// [HelperRunner], а выбор архива проверяется по флагам платформы.
import 'package:flutter_test/flutter_test.dart';
import 'package:mwttt/desktop_updater.dart';
import 'package:mwttt/update_apply.dart';

void main() {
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

  group('запуск помощника', () {
    test('хук получает флаг, архив и каталог приложения', () {
      List<String>? captured;

      final ok = launchApplyHelper(
        '/tmp/mwttt-windows.zip',
        r'C:\games\mwttt',
        runner: (arguments) {
          captured = arguments;
          return true;
        },
      );

      expect(ok, isTrue);
      expect(captured, <String>[
        kApplyUpdateFlag,
        '/tmp/mwttt-windows.zip',
        r'C:\games\mwttt',
      ]);
    });

    test('исключение в хуке не роняет вызывающий код', () {
      final ok = launchApplyHelper(
        '/tmp/a.zip',
        '/opt/mwttt',
        runner: (_) => throw StateError('нет процесса'),
      );

      expect(ok, isFalse);
    });

    test('хук, вернувший false, даёт false', () {
      final ok = launchApplyHelper(
        '/tmp/a.zip',
        '/opt/mwttt',
        runner: (_) => false,
      );

      expect(ok, isFalse);
    });
  });

  group('распознавание режима помощника', () {
    test('флаг с архивом и каталогом', () {
      final request = parseApplyUpdateArgs(<String>[
        kApplyUpdateFlag,
        '/tmp/a.zip',
        r'C:\games\mwttt',
      ]);

      expect(request, isNotNull);
      expect(request!.archivePath, '/tmp/a.zip');
      expect(request.appDirectory, r'C:\games\mwttt');
    });

    test('без флага — обычное приложение', () {
      expect(parseApplyUpdateArgs(const <String>[]), isNull);
      expect(parseApplyUpdateArgs(const <String>['--help']), isNull);
    });

    test('неполные аргументы — обычное приложение', () {
      expect(parseApplyUpdateArgs(<String>[kApplyUpdateFlag, '/tmp/a.zip']), isNull);
      expect(parseApplyUpdateArgs(<String>[kApplyUpdateFlag, '', '/x']), isNull);
    });

    test('флаг может стоять не первым', () {
      final request = parseApplyUpdateArgs(<String>[
        '--verbose',
        kApplyUpdateFlag,
        '/tmp/a.tar.gz',
        '/opt/mwttt',
      ]);

      expect(request, isNotNull);
      expect(request!.archivePath, '/tmp/a.tar.gz');
    });
  });

  group('имя исполняемого файла', () {
    test('Windows — mwttt.exe', () {
      expect(exeNameForPlatform(isWindows: true, isLinux: false), kWindowsExeName);
    });

    test('Linux — mwttt', () {
      expect(exeNameForPlatform(isWindows: false, isLinux: true), kLinuxExeName);
    });
  });
}
