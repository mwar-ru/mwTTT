/// Проверка генерации скриптов-помощников автообновления.
///
/// Скрипты подставляют пути пользователя, поэтому проверяется именно
/// подстановка: экранирование кавычек и попадание путей в тело скрипта.
/// Процессы и файловую систему эти функции не трогают.
import 'package:flutter_test/flutter_test.dart';
import 'package:mwttt/update_scripts.dart';

void main() {
  group('экранирование кавычек', () {
    test('PowerShell удваивает одинарную кавычку', () {
      expect(psQuote("it's"), "'it''s'");
    });

    test('POSIX-shell кодирует кавычку как \'\\\'', () {
      expect(shQuote("it's"), r"'it'\''s'");
    });

    test('обычный путь не меняется', () {
      expect(psQuote(r'C:\games\mwttt'), r"'C:\games\mwttt'");
    });
  });

  group('скрипт Windows', () {
    const archive = r'C:\temp\mwttt-update\mwttt-windows.zip';
    const appDir = r'C:\games\mwttt';

    test('содержит путь к архиву и каталог приложения', () {
      final script = windowsApplyScript(
        archivePath: archive,
        appDirectory: appDir,
      );

      expect(script, contains(archive));
      expect(script, contains(appDir));
      // Исполняемый файл склеивается из каталога приложения.
      expect(script, contains('mwttt.exe'));
    });

    test('распаковывает содержимое папки-контейнера', () {
      final script = windowsApplyScript(
        archivePath: archive,
        appDirectory: appDir,
      );

      // Архив упакован как Compress-Archive -Path dist\mwttt-windows, то есть
      // распаковывается в папку-контейнер: брать нужно её содержимое.
      expect(script, contains('Expand-Archive'));
      expect(script, contains('Get-ChildItem'));
      expect(script, contains('Move-Item'));
    });

    test('вычищает временный каталог вместе с собой', () {
      final script = windowsApplyScript(
        archivePath: archive,
        appDirectory: appDir,
      );

      expect(script, contains('Remove-Item'));
      expect(script, contains('-Recurse'));
    });

    test('ожидание выхода приложения настраивается', () {
      final script = windowsApplyScript(
        archivePath: archive,
        appDirectory: appDir,
        waitSeconds: 7,
      );

      expect(script, contains('AddSeconds(7)'));
    });
  });

  group('скрипт Linux', () {
    test('содержит пути и распаковку tar.gz', () {
      final script = linuxApplyScript(
        archivePath: '/tmp/mwttt-update/mwttt-linux.tar.gz',
        appDirectory: '/opt/mwttt',
      );

      expect(script, contains('tar -xzf'));
      expect(script, contains('/opt/mwttt'));
      expect(script, contains('mwttt'));
    });

    test('удаляет временный каталог', () {
      final script = linuxApplyScript(
        archivePath: '/tmp/a.tar.gz',
        appDirectory: '/opt/mwttt',
      );

      expect(script, contains('rm -rf'));
    });

    test('распаковывает содержимое папки-контейнера mwttt-linux', () {
      final script = linuxApplyScript(
        archivePath: '/tmp/a.tar.gz',
        appDirectory: '/opt/mwttt',
      );

      // tar упакован как tar -czf ... -C dist mwttt-linux.
      expect(script, contains('mwttt-linux'));
      expect(script, contains('cp -a'));
    });
  });

  group('имена файлов', () {
    test('скрипты называются по-разному для платформ', () {
      expect(kWindowsScriptName, endsWith('.ps1'));
      expect(kLinuxScriptName, endsWith('.sh'));
    });

    test('каталог обновления лежит во временных файлах', () {
      expect(kUpdateStagingDirName, isNotEmpty);
      // Это имя подкаталога, а не абсолютный путь: он создаётся рядом с EXE.
      expect(kUpdateStagingDirName, isNot(contains(r'\')));
      expect(kUpdateStagingDirName, isNot(contains('/')));
    });
  });
}
