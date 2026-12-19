# Собирает Windows .ico из PNG-мастера.
#
# Почему не PNG-записи для всех размеров: по спецификации ICO изображение
# внутри может быть PNG только для 256x256. Оболочка Windows (Проводник,
# ALT+TAB, диспетчер задач) для малых размеров ожидает BMP/DIB-запись и на
# PNG-записи может показать не ту картинку или дефолтную. Поэтому здесь
# 16..128 пишутся как BMP (32bpp, BGRA, снизу вверх + AND-маска), а 256 —
# как PNG (его оболочка и читает, и требует).
#
# Использование:
#   powershell -ExecutionPolicy Bypass -File tools\build-ico.ps1
#   (необязательно: -Source, -Output, -Sizes)

[CmdletBinding()]
param(
  [string]$Source = '',
  [string]$Output = '',
  [int[]]$Sizes = @(16, 20, 24, 32, 40, 48, 64, 128, 256)
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

# $PSScriptRoot бывает пуст в зависимости от способа запуска скрипта, и тогда
# относительный путь уходит в корень диска: CI ловил 'D:\assets\icon\app_icon.png'.
# Каталог проекта ищем перебором вверх — от каталога скрипта и от текущей
# директории — до первого вхождения мастера.
$startDirs = @()
if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) { $startDirs += $PSScriptRoot }
$cwd = (Get-Location).Path
if ($startDirs -notcontains $cwd) { $startDirs += $cwd }

function Find-Asset {
  param([string]$RelativePath, [string[]]$StartDirs)

  foreach ($start in $StartDirs) {
    $dir = $start
    for ($i = 0; $i -lt 6 -and -not [string]::IsNullOrWhiteSpace($dir); $i++) {
      $candidate = Join-Path $dir $RelativePath
      if (Test-Path -LiteralPath $candidate) { return (Resolve-Path -LiteralPath $candidate).Path }
      $parent = Split-Path -Path $dir -Parent
      if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $dir) { break }
      $dir = $parent
    }
  }
  return $null
}

if ([string]::IsNullOrWhiteSpace($Source)) {
  $Source = Find-Asset -RelativePath 'assets\icon\app_icon.png' -StartDirs $startDirs
  if ([string]::IsNullOrWhiteSpace($Source)) {
    throw "Не найден PNG-мастер assets\icon\app_icon.png. Искали из: $($startDirs -join ', ')"
  }
}

if ([string]::IsNullOrWhiteSpace($Output)) {
  $Output = Join-Path (Split-Path -Path $Source -Parent) 'app_icon.ico'
}

Write-Host "ICO: источник $Source -> $Output"
$srcPath = (Resolve-Path $Source).Path
$src = [System.Drawing.Image]::FromFile($srcPath)

function New-ResizedBitmap {
  param([System.Drawing.Image]$Image, [int]$Size)

  $bmp = New-Object System.Drawing.Bitmap($Size, $Size)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  try {
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
    # Фон во весь холст: без этого прозрачные края при масштабировании
    # дают тёмную кайму вокруг дизайна.
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.DrawImage($Image, 0, 0, $Size, $Size)
  } finally {
    $g.Dispose()
  }
  return $bmp
}

# BMP/DIB-запись для размера $Size из $Bitmap.
function New-BmpEntry {
  param([System.Drawing.Bitmap]$Bitmap, [int]$Size)

  $ms = New-Object System.IO.MemoryStream
  $w = New-Object System.IO.BinaryWriter($ms)
  try {
    # BITMAPINFOHEADER: biHeight удваивается — высота XOR-маски плюс AND-маска.
    $w.Write([UInt32]40)                       # biSize
    $w.Write([Int32]$Size)                     # biWidth
    $w.Write([Int32]($Size * 2))               # biHeight
    $w.Write([UInt16]1)                        # biPlanes
    $w.Write([UInt16]32)                       # biBitCount
    $w.Write([UInt32]0)                        # biCompression = BI_RGB
    $w.Write([UInt32]0)                        # biSizeImage
    $w.Write([Int32]0)                         # biXPelsPerMeter
    $w.Write([Int32]0)                         # biYPelsPerMeter
    $w.Write([UInt32]0)                        # biClrUsed
    $w.Write([UInt32]0)                        # biClrImportant

    # XOR-маска: BGRA, строки снизу вверх.
    for ($y = $Size - 1; $y -ge 0; $y--) {
      for ($x = 0; $x -lt $Size; $x++) {
        $c = $Bitmap.GetPixel($x, $y)
        $w.Write([Byte]$c.B)
        $w.Write([Byte]$c.G)
        $w.Write([Byte]$c.R)
        $w.Write([Byte]$c.A)
      }
    }

    # AND-маска: 1 бит на пиксель, строка выравнивается по 32 битам.
    # Прозрачность здесь не нужна (32bpp с альфой), поэтому нули.
    $andRowBytes = [int]([math]::Ceiling($Size / 32.0) * 4)
    $andBytes = $andRowBytes * $Size
    $w.Write((New-Object byte[] $andBytes))
  } finally {
    $w.Flush()
  }
  return $ms.ToArray()
}

function New-PngEntry {
  param([System.Drawing.Bitmap]$Bitmap)

  $ms = New-Object System.IO.MemoryStream
  try {
    $Bitmap.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
  } finally {
    $ms.Dispose()
  }
  return $ms.ToArray()
}

$pngSize = 256

# Имена нейтральные: PowerShell НЕ различает регистр в именах переменных, поэтому
# $sizes перезаписал бы параметр $Sizes пустым списком, и цикл foreach ниже не
# выполнился бы ни разу (CI: "Изображений: 0", на выходе 6 байт — один заголовок).
# Типы строгие (List[int]/List[byte[]]): через pscustomobject массив доезжал до
# BinaryWriter не как byte[], и в файл попадали одиночные байты вместо картинок.
$iconSizes = New-Object System.Collections.Generic.List[int]
$iconData = New-Object System.Collections.Generic.List[byte[]]

if ($Sizes.Count -lt 1) {
  throw "Список размеров ICO пуст: собирать нечего"
}

foreach ($sz in $Sizes) {
  $bmp = New-ResizedBitmap -Image $src -Size $sz
  try {
    if ($sz -eq $pngSize) {
      $data = New-PngEntry -Bitmap $bmp
    } else {
      $data = New-BmpEntry -Bitmap $bmp -Size $sz
    }
  } finally {
    $bmp.Dispose()
  }

  $bytes = [byte[]]$data
  if ($bytes.Length -lt 40) {
    throw "Изображение ${sz}x${sz} слишком маленькое: $($bytes.Length) байт"
  }
  $iconSizes.Add($sz)
  $iconData.Add($bytes)

  # Тернарный оператор не используется: скрипт должен запускаться и под
  # Windows PowerShell 5.1 (powershell.exe), где его нет.
  $kind = if ($sz -eq $pngSize) { 'PNG' } else { 'BMP' }
  Write-Host "  ${sz}x${sz}: $($bytes.Length) bytes ($kind)"
}
$src.Dispose()

$imagesSize = 0
foreach ($b in $iconData) { $imagesSize += $b.Length }
Write-Host "Изображений: $($iconSizes.Count), суммарно $($imagesSize) байт"
if ($iconSizes.Count -lt 1) {
  throw "Не собрано ни одного изображения"
}

# Сборка файла: ICONDIR + ICONDIRENTRY[] + изображения.
#
# Данные пишем через Write(buffer, index, count) и проверяем итоговый размер
# арифметически: раньше изображения доезжали до BinaryWriter не как byte[],
# и в файл попадали вместо картинок одиночные байты (9 изображений -> 159 байт
# при каталоге, где размеры записаны правильно).
$headerSize = 6
$dirSize = 16 * $iconSizes.Count
$expectedSize = $headerSize + $dirSize + $imagesSize

$outStream = New-Object System.IO.MemoryStream
$writer = New-Object System.IO.BinaryWriter($outStream)
try {
  $writer.Write([UInt16]0)                        # reserved
  $writer.Write([UInt16]1)                        # type = ICO
  $writer.Write([UInt16][int]$iconSizes.Count)

  $offset = $headerSize + $dirSize
  for ($i = 0; $i -lt $iconSizes.Count; $i++) {
    # Размер 256 хранится как 0 (байт диапазона 1..255).
    $szByte = $iconSizes[$i]
    if ($szByte -ge 256) { $szByte = 0 }
    $writer.Write([Byte][int]$szByte)
    $writer.Write([Byte][int]$szByte)
    $writer.Write([Byte]0)                        # color count
    $writer.Write([Byte]0)                        # reserved
    $writer.Write([UInt16]1)                      # planes
    $writer.Write([UInt16]32)                     # bit count
    $writer.Write([UInt32][int]$iconData[$i].Length)
    $writer.Write([UInt32][int]$offset)
    $offset += $iconData[$i].Length
  }

  for ($i = 0; $i -lt $iconData.Count; $i++) {
    $buf = $iconData[$i]
    $writer.Write($buf, 0, $buf.Length)
  }
  $writer.Flush()

  $fileBytes = $outStream.ToArray()
} finally {
  $writer.Dispose()
  $outStream.Dispose()
}

if ($fileBytes.Length -ne $expectedSize) {
  throw "ICO собран неверно: получено $($fileBytes.Length) байт, ожидалось $expectedSize"
}

$outPath = (Join-Path (Split-Path -Parent $Output) ([System.IO.Path]::GetFileName($Output)))
[System.IO.File]::WriteAllBytes($outPath, $fileBytes)
Write-Host "ICO written: $outPath ($($fileBytes.Length) bytes, $($iconSizes.Count) images)"

# Проверка результата по заголовку и каталогу записей.
$bytes = [System.IO.File]::ReadAllBytes($outPath)
$reserved = [BitConverter]::ToUInt16($bytes, 0)
$type = [BitConverter]::ToUInt16($bytes, 2)
$count = [BitConverter]::ToUInt16($bytes, 4)
if ($reserved -ne 0 -or $type -ne 1 -or $count -ne $iconSizes.Count) {
  throw "Malformed ICO header: reserved=$reserved type=$type count=$count"
}
for ($i = 0; $i -lt $count; $i++) {
  $o = 6 + $i * 16
  $bw = $bytes[$o]; if ($bw -eq 0) { $bw = 256 }
  $size = [BitConverter]::ToUInt32($bytes, $o + 8)
  $off = [BitConverter]::ToUInt32($bytes, $o + 12)
  if ($off + $size -gt $bytes.Length) {
    throw "ICO entry $i points past end of file (offset=$off size=$size)"
  }
  # PNG-запись начинается с сигнатуры 89 50 4E 47, BMP-запись — с biSize=40.
  $magic = $bytes[$off]
  $kind = if ($bytes[$off] -eq 0x89) { 'PNG' } else { 'BMP' }
  Write-Host "  entry ${bw}x${bw}: $size bytes, $kind"
  if ($kind -ne 'PNG' -and $magic -ne 40) {
    throw "ICO entry $i has unexpected format byte $magic"
  }
}
Write-Host 'ICO structure verified.'
