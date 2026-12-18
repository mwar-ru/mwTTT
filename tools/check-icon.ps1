# check-icon.ps1 - диагностика иконки mwTTT на Windows.
#
# Отвечает на два разных вопроса:
#   1. Правильно ли собрана иконка (заголовок .ico, полный набор размеров).
#   2. Не показывает ли Explorer закешированную старую картинку.
#
# Запуск из корня проекта:
#   powershell -ExecutionPolicy Bypass -File tools\check-icon.ps1
#
# С указанием своего EXE:
#   powershell -ExecutionPolicy Bypass -File tools\check-icon.ps1 -ExePath C:\mwTTT\mwttt.exe

[CmdletBinding()]
param(
    [string]$ExePath = '',
    [string]$IcoPath = ''
)

$ErrorActionPreference = 'Stop'

function Step([string]$m) {
    Write-Host ''
    Write-Host "=== $m ===" -ForegroundColor Cyan
}
function Ok([string]$m)   { Write-Host "  [OK]   $m" -ForegroundColor Green }
function Bad([string]$m)  { Write-Host "  [FAIL] $m" -ForegroundColor Red }
function Inf([string]$m)  { Write-Host "  [..]   $m" -ForegroundColor DarkGray }

$root = Split-Path -Parent $PSScriptRoot
if (-not $IcoPath) { $IcoPath = Join-Path $root 'assets\icon\app_icon.ico' }

if (-not $ExePath) {
    $hit = Get-ChildItem -Path (Join-Path $root 'build\windows') -Recurse -Filter 'mwttt.exe' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($hit) { $ExePath = $hit.FullName }
}

Write-Host 'Диагностика иконки mwTTT' -ForegroundColor White
Inf "Проект: $root"
Inf "ICO:    $IcoPath"
if ($ExePath) { Inf "EXE:    $ExePath" } else { Inf 'EXE:    не найден (проверю только .ico)' }

Step '1. Заголовок .ico'

if (-not (Test-Path $IcoPath)) {
    Bad "файл не найден: $IcoPath"
    exit 1
}

$bytes    = [System.IO.File]::ReadAllBytes($IcoPath)
$reserved = [BitConverter]::ToUInt16($bytes, 0)
$type     = [BitConverter]::ToUInt16($bytes, 2)
$count    = [BitConverter]::ToUInt16($bytes, 4)

Inf "размер:      $($bytes.Length) байт"
Inf "reserved:    $reserved (ожидается 0)"
Inf "type:        $type (1 = ICO)"
Inf "изображений: $count"

$problems = @()
if ($reserved -ne 0) { $problems += "reserved = $reserved, должно быть 0" }
if ($type -ne 1)     { $problems += "type = $type, должно быть 1" }
if ($count -lt 1)    { $problems += 'в файле нет изображений' }

if ($problems.Count -gt 0) {
    foreach ($p in $problems) { Bad $p }
    Bad 'Заголовок .ico битый - Windows покажет дефолтную иконку.'
    exit 1
}
Ok 'Заголовок корректен.'

Step '2. Размеры внутри .ico'

$required = @(16, 20, 24, 32, 40, 48, 64, 128, 256)
$found    = @()

for ($i = 0; $i -lt $count; $i++) {
    $o  = 6 + $i * 16
    $w  = $bytes[$o]
    $h  = $bytes[$o + 1]
    $sz = [BitConverter]::ToUInt32($bytes, $o + 8)
    if ($w -eq 0) { $w = 256 }
    if ($h -eq 0) { $h = 256 }
    $found += $w
    Inf ("{0}x{1}: {2} байт" -f $w, $h, $sz)
}

$missing = $required | Where-Object { $found -notcontains $_ }
if ($missing) {
    Bad "нет размеров: $($missing -join ', ')"
    Bad 'Explorer под 125/150/200% DPI масштабирует ближайший размер - иконка выглядит не той.'
} else {
    Ok "все размеры на месте: $($found -join ', ')"
}

Step '3. Формат изображений'

$pngCount = 0
$bmpCount = 0
for ($i = 0; $i -lt $count; $i++) {
    $o = 6 + $i * 16 + 12
    if ($o + 4 -ge $bytes.Length) { continue }
    $off = [BitConverter]::ToUInt32($bytes, $o)
    if ($off + 4 -ge $bytes.Length) { continue }
    $isPng = ($bytes[$off] -eq 0x89) -and ($bytes[$off + 1] -eq 0x50) -and
             ($bytes[$off + 2] -eq 0x4E) -and ($bytes[$off + 3] -eq 0x47)
    if ($isPng) { $pngCount++ } else { $bmpCount++ }
}

Inf "PNG-изображений: $pngCount"
Inf "BMP-изображений: $bmpCount"
if ($pngCount -gt 0 -and $bmpCount -eq 0) {
    Ok 'все изображения - PNG (поддерживается Vista+).'
} elseif ($bmpCount -gt 0) {
    Inf "есть $bmpCount BMP-изображений - это нормально для мелких размеров."
}

Step '4. Ресурс иконки внутри EXE'

if ($ExePath -and (Test-Path $ExePath)) {
    $exeInfo = Get-Item $ExePath
    Inf "файл:    $($exeInfo.FullName)"
    Inf "изменён: $($exeInfo.LastWriteTime)"

    $exeBytes = [System.IO.File]::ReadAllBytes($ExePath)
    $hits = 0
    $limit = $exeBytes.Length - 4
    for ($i = 0; $i -lt $limit; $i++) {
        if ($exeBytes[$i] -eq 0 -and $exeBytes[$i + 1] -eq 1 -and
            $exeBytes[$i + 2] -eq 0 -and $exeBytes[$i + 3] -eq 0) {
            $hits++
        }
    }
    Inf "кандидатов на ICO-заголовок в EXE: $hits"
    if ($hits -gt 0) {
        Ok 'в EXE присутствует структура ICO-заголовка.'
    } else {
        Bad 'в EXE не найдено ни одного ICO-заголовка - ресурс не вкомпилирован.'
    }
    Inf "эталонный .ico: $($bytes.Length) байт, $count изображений"
} else {
    Inf 'EXE не указан и не найден в build\windows - шаг пропущен.'
    Inf 'Собери локально (flutter build windows --release) или передай -ExePath.'
}

Step '5. Кэш иконок Windows'

Inf 'Windows кэширует иконки в двух местах:'
Inf "  $env:LOCALAPPDATA\IconCache.db"
Inf '  %LOCALAPPDATA%\Microsoft\Windows\Explorer'

if ($ExePath -and (Test-Path $ExePath)) {
    Write-Host ''
    Write-Host 'Как отличить кэш от реальной проблемы:' -ForegroundColor Yellow
    Write-Host '  1. Распакуй новый архив в НОВУЮ пустую папку - кэш привязан к пути файла.' -ForegroundColor Yellow
    Write-Host '  2. Если там иконка верная, в старой папке был кэш, а не баг сборки.' -ForegroundColor Yellow
    Write-Host '  3. Пересобрать кэш без перезапуска Explorer:' -ForegroundColor Yellow
    Write-Host '       ie4uinit.exe -show' -ForegroundColor White
    Write-Host '  4. Жёсткий сброс (перезапуск Explorer):' -ForegroundColor Yellow
    Write-Host '       Stop-Process -Name explorer -Force; Start-Process explorer' -ForegroundColor White
}

Step 'Итог'
if ($problems.Count -eq 0 -and -not $missing) {
    Write-Host '  Иконка собрана правильно.' -ForegroundColor Green
    Write-Host '  Если в проводнике видна старая картинка - это кэш Explorer (шаг 5).' -ForegroundColor Green
} else {
    Write-Host '  Обнаружены замечания - см. вывод выше.' -ForegroundColor Yellow
}
exit 0
