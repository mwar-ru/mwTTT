/// Генерация скриптов-помощников для автообновления десктопа.
///
/// Автообновление без установщика упирается в одно ограничение: работающий
/// mwttt.exe заблокирован операционной системой, поэтому подменить его из
/// себя приложение не может. Выход — отдельный процесс-помощник, который
/// доживает до выхода приложения, распаковывает скачанный архив поверх
/// каталога с EXE и вычищает за собой временные файлы.
///
/// Здесь только генерация текста скриптов: чистые функции без процессов и
/// файловой системы, поэтому они покрыты юнит-тестами.
library;

import 'dart:io';

/// Имя файла скрипта-помощника для Windows.
const String kWindowsScriptName = 'mwttt-apply-update.ps1';

/// Имя файла скрипта-помощника для Linux.
const String kLinuxScriptName = 'mwttt-apply-update.sh';

/// Каталог, куда кладутся скачанный архив и скрипт-помощник.
///
/// Лежит во временных файлах и удаляется помощником сам: пока обновление не
/// применено, в постоянных папках ничего не появляется.
const String kUpdateStagingDirName = 'mwttt-update';

/// Исполняемый файл внутри распакованного бандла (Windows).
const String kWindowsExeName = 'mwttt.exe';

/// Исполняемый файл внутри распакованного бандла (Linux).
const String kLinuxExeName = 'mwttt';

/// Через сколько секунд помощник перестаёт ждать выхода приложения.
///
/// Дальше распаковка всё равно выполняется: приложение могло упасть.
const int kApplyWaitSeconds = 40;

/// Значение в одинарных кавычках для PowerShell (`'` удваивается).
String psQuote(String value) => "'${value.replaceAll("'", "''")}'";

/// Значение в одинарных кавычках для POSIX-shell.
///
/// В одинарных кавычках escape-последовательностей нет: кавычка кодируется
/// закрытием, экранированной кавычкой и открытием заново (один backslash).
///
/// Историческая запись: `'` кодируется как '\\'').
String shQuote(String value) => "'${value.replaceAll("'", r"'\''")}'";

/// Скрипт-помощник для Windows (PowerShell).
///
/// Ждёт, пока mwttt.exe перестанет быть заблокированным (приложение
/// вышло), распаковывает архив поверх каталога с EXE, запускает новую
/// версию и удаляет временный каталог вместе с собой.
String windowsApplyScript({
  required String archivePath,
  required String appDirectory,
  String exeName = kWindowsExeName,
  int waitSeconds = kApplyWaitSeconds,
}) {
  final exe = '\$appDirectory${Platform.pathSeparator}$exeName';
  return r'''
$ErrorActionPreference = 'SilentlyContinue'
Start-Sleep -Milliseconds 1500
$exe = <EXE>
$app = <APP>
$zip = <ZIP>
$deadline = (Get-Date).AddSeconds(<WAIT>)
while ((Get-Date) -lt $deadline) {
    try {
        $fs = [System.IO.File]::Open($exe, 'Open', 'ReadWrite', 'None')
        $fs.Close()
        break
    } catch {
        Start-Sleep -Milliseconds 500
    }
}
Start-Sleep -Milliseconds 800
# Архив упакован как Compress-Archive -Path dist\mwttt-windows, то есть
# распаковывается в папку-контейнер. Берём содержимое этой папки: иначе
# EXE оказался бы на уровень глубже и запуск упал бы.
$stage = Join-Path $env:TEMP ('mwttt-unpack-' + [guid]::NewGuid().ToString('N'))
Expand-Archive -LiteralPath $zip -DestinationPath $stage -Force
$inner = Get-ChildItem -LiteralPath $stage -Directory | Select-Object -First 1
$source = if ($inner) { $inner.FullName } else { $stage }
Get-ChildItem -LiteralPath $source -Force | Move-Item -Destination $app -Force
Remove-Item -LiteralPath $stage -Recurse -Force
Start-Process -FilePath $exe
Start-Sleep -Seconds 2
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Remove-Item -LiteralPath $here -Recurse -Force
'''
      .replaceAll('<EXE>', psQuote(exe))
      .replaceAll('<APP>', psQuote(appDirectory))
      .replaceAll('<ZIP>', psQuote(archivePath))
      .replaceAll('<WAIT>', '$waitSeconds');
}

/// Скрипт-помощник для Linux (bash).
///
/// Аналог windowsApplyScript: ждёт освобождения бинарника, распаковывает
/// tar.gz поверх каталога, перезапускает приложение и вычищает себя.
String linuxApplyScript({
  required String archivePath,
  required String appDirectory,
  String exeName = kLinuxExeName,
  int waitSeconds = kApplyWaitSeconds,
}) {
  final exe = '\$appDirectory${Platform.pathSeparator}$exeName';
  return r'''
#!/usr/bin/env bash
set -u
sleep 1.5
EXE=<EXE>
APP=<APP>
ARCHIVE=<ZIP>
DEADLINE=$(( $(date +%s) + <WAIT> ))
while [ "$(date +%s)" -lt "$DEADLINE" ]; do
    if command -v fuser >/dev/null 2>&1; then
        fuser -s "$EXE" 2>/dev/null || break
    else
        break
    fi
    sleep 0.5
done
sleep 0.8
# Архив упакован как tar -czf ... -C dist mwttt-linux, то есть содержит
# папку-контейнер. Распаковываем её во временный каталог и переносим
# содержимое: иначе EXE оказался бы на уровень глубже.
STAGE="$(mktemp -d)"
tar -xzf "$ARCHIVE" -C "$STAGE"
SRC="$STAGE"
if [ -d "$STAGE/mwttt-linux" ]; then SRC="$STAGE/mwttt-linux"; fi
mkdir -p "$APP"
cp -a "$SRC/." "$APP/"
rm -rf "$STAGE"
chmod +x "$EXE" 2>/dev/null
nohup "$EXE" >/dev/null 2>&1 &
sleep 2
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
rm -rf "$HERE"
'''
      .replaceAll('<EXE>', shQuote(exe))
      .replaceAll('<APP>', shQuote(appDirectory))
      .replaceAll('<ZIP>', shQuote(archivePath))
      .replaceAll('<WAIT>', '$waitSeconds');
}
