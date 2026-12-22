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
    });

    test('переносит файлы robocopy, а не Move-Item', () {
      // Move-Item переносит по одному файлу: на заблокированном EXE или
      // DLL перенос обрывается, и бандл остаётся неполным — следующий
      // запуск даёт пустое окно. robocopy перебирает заблокированные
      // файлы на повторных попытках и переносит каталог целиком.
      final script = windowsApplyScript(
        archivePath: archive,
        appDirectory: appDir,
      );

      expect(script, contains('robocopy'));
      expect(script, contains('/R:3'));
      expect(script, isNot(contains('Move-Item -Destination')));
    });

    test('пишет ошибку в лог вместо проглатывания', () {
      // SilentlyContinue скрывал сбой распаковки: обновление выглядело
      // успешным, а бандл оставался битым.
      final script = windowsApplyScript(
        archivePath: archive,
        appDirectory: appDir,
      );

      // Лог пишется в каталог приложения рядом с EXE, а не в %TEMP с
      // GUID-именем: путь в TEMP пользователь не найдёт, и сценарий
      // «закрылось, но не установилось» остался бы без объяснения.
      expect(script, contains('mwttt-update.log'));
      expect(script, contains(r'Join-Path $app'));
      // Raw-строка: $log в Dart без экранирования стал бы интерполяцией.
      expect(script, contains(r'Out-File -FilePath $log'));
      expect(script, contains('exit 1'));
      // Глобальный SilentlyContinue подавил бы ошибку распаковки.
      expect(script, isNot(contains(r'$ErrorActionPreference')));
    });

    test('перезапускает EXE из каталога приложения', () {
      // Без -WorkingDirectory новая версия стартовала бы с чужим CWD
      // (например, C:\Windows\System32) и относительные пути бы сломались.
      final script = windowsApplyScript(
        archivePath: archive,
        appDirectory: appDir,
      );

      expect(script, contains(r'Start-Process -FilePath $exe -WorkingDirectory $app'));
      // Перед запуском проверяем, что EXE реально на месте после robocopy.
      expect(script, contains(r'Test-Path -LiteralPath $exe'));
    });

    test('самоочистка через cmd, а не прямым удалением рабочего каталога', () {
      // PowerShell держит свой .ps1 открытым, поэтому $here (каталог со
      // скриптом) через Remove-Item не удалить — временные файлы копились.
      // Удаление делегируется cmd, который отработает после выхода PS.
      final script = windowsApplyScript(
        archivePath: archive,
        appDirectory: appDir,
      );

      expect(script, contains('cmd.exe'));
      expect(script, contains('rmdir /s /q'));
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

    test('падает при ошибке распаковки или копирования', () {
      // cp -a обрывается на первом заблокированном файле: без проверки
      // кода возврата бандл остаётся неполным и окно оказывается пустым.
      final script = linuxApplyScript(
        archivePath: '/tmp/a.tar.gz',
        appDirectory: '/opt/mwttt',
      );

      expect(script, contains('if ! tar -xzf'));
      expect(script, contains('if ! cp -a'));
      expect(script, contains('exit 1'));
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
