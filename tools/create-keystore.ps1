<#
.SYNOPSIS
    Интерактивное создание Android keystore для подписи релиза mwTTT.

.DESCRIPTION
    Скрипт ведёт по шагам:
      1. Находит keytool.exe (Android Studio или JAVA_HOME/PATH).
      2. Спрашивает, куда положить keystore (путь запрашивается у пользователя).
      3. Спрашивает пароли (storepass/keypass/alias) — или генерирует их сам.
      4. Создаёт keystore через keytool.
      5. Показывает sha256-отпечаток (нужен для Google Play App Signing).
      6. Пишет шаблон android/key.properties и объясняет, что делать дальше.

    ВНИМАНИЕ: keystore и пароли НЕ коммитятся — они добавляются в .gitignore.
    Потеря файла ключа = невозможность выпускать обновления приложения.
    Сделай резервную копию в надёжном месте (облако/флешка).

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\create-keystore.ps1
#>

[CmdletBinding()]
param(
    # Пропустить интерактив и использовать значения по умолчанию.
    [switch]$NonInteractive,

    # Платформенный ключ по умолчанию (upload-key подходит для Google Play).
    [string]$Alias = 'upload',

    [string]$GroupName = 'MWTTT',
    [string]$Organization = 'mwar-ru',
    [string]$City = '',
    [string]$State = '',
    [string]$CountryCode = 'RU',

    [int]$ValidityYears = 25,
    [int]$KeySize = 2048
)

$ErrorActionPreference = 'Stop'

# --- Вспомогательные функции -------------------------------------------------

function Write-Step {
    param([string]$Message)
    Write-Host ''
    Write-Host "==> $Message" -ForegroundColor Cyan
}

function Write-Ok {
    param([string]$Message)
    Write-Host "    OK: $Message" -ForegroundColor Green
}

function Write-Warn {
    param([string]$Message)
    Write-Host "    !! $Message" -ForegroundColor Yellow
}

function Ask-String {
    <#
    Запрос строки у пользователя с проверкой и значением по умолчанию.
    Пустой ответ = значение по умолчанию.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Prompt,
        [string]$Default = '',
        [switch]$Mandatory,
        [scriptblock]$Validator = $null
    )

    while ($true) {
        $hint = if ($Default) { " [$Default]" } else { '' }
        $answer = Read-Host "$Prompt$hint"

        if ([string]::IsNullOrWhiteSpace($answer)) {
            $answer = $Default
        }

        if ($Mandatory -and [string]::IsNullOrWhiteSpace($answer)) {
            Write-Warn 'Поле обязательно — введите значение.'
            continue
        }

        if ($null -ne $Validator) {
            $error_ = & $Validator $answer
            if ($error_) {
                Write-Warn $error_
                continue
            }
        }

        return $answer
    }
}

function Ask-Secret {
    <#
    Запрос пароля без отображения вводимого текста.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Prompt,
        [switch]$Confirm
    )

    while ($true) {
        $secure = Read-Host $Prompt -AsSecureString
        $plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
            [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
        )

        if ([string]::IsNullOrWhiteSpace($plain)) {
            Write-Warn 'Пароль не может быть пустым.'
            continue
        }

        if ($Confirm) {
            $secure2 = Read-Host "$Prompt (повторите)" -AsSecureString
            $plain2 = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
                [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure2)
            )
            if ($plain -ne $plain2) {
                Write-Warn 'Пароли не совпадают — попробуйте ещё раз.'
                continue
            }
        }

        return $plain
    }
}

function New-RandomPassword {
    <#
    Генерация пароля: 24 случайных символа из безопасного набора.
    Набор без неоднозначных символов (0/O, 1/l/I), чтобы пароль можно было
    переписать от руки при необходимости.
    #>
    param([int]$Length = 24)

    $charset = 'abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789!#-_'
    $bytes = New-Object byte[] $Length
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)

    $result = New-Object System.Text.StringBuilder
    foreach ($b in $bytes) {
        [void]$result.Append($charset[$b % $charset.Length])
    }
    return $result.ToString()
}

function Find-Keytool {
    <#
    Поиск keytool.exe: PATH, JAVA_HOME, известные установки Android Studio.
    Возвращает полный путь или $null.
    #>

    # 1. Уже в PATH.
    $inPath = Get-Command keytool.exe -ErrorAction SilentlyContinue
    if ($inPath) { return $inPath.Source }

    # 2. JAVA_HOME / JDK_HOME.
    foreach ($varName in @('JAVA_HOME', 'JDK_HOME')) {
        $home_ = [Environment]::GetEnvironmentVariable($varName)
        if ($home_) {
            $candidate = Join-Path $home_ 'bin\keytool.exe'
            if (Test-Path $candidate) { return (Resolve-Path $candidate).Path }
        }
    }

    # 3. Известные расположения Android Studio (JBR внутри установки).
    $roots = @(
        'C:\Program Files\Android\Android Studio',
        'C:\Program Files (x86)\Android\Android Studio',
        "$env:LOCALAPPDATA\Android\Android Studio",
        "$env:ProgramFiles\Eclipse Adoptium",
        "$env:ProgramFiles\Java",
        "$env:ProgramFiles\Microsoft\jdk",
        "$env:ProgramFiles\Eclipse Foundation",
        "$env:ProgramFiles\Zulu",
        "$env:LOCALAPPDATA\Programs\Android Studio"
    )

    foreach ($root in $roots) {
        if (-not $root -or -not (Test-Path $root)) { continue }

        # Прямое попадание.
        $direct = Join-Path $root 'jbr\bin\keytool.exe'
        if (Test-Path $direct) { return (Resolve-Path $direct).Path }

        # Поиск внутри корня (ограниченный, чтобы не ждать долго).
        $found = Get-ChildItem -Path $root -Filter 'keytool.exe' -Recurse -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($found) { return $found.FullName }
    }

    return $null
}

function Test-KeytoolWorks {
    param([Parameter(Mandatory = $true)][string]$Path)

    try {
        $out = & $Path -help 2>&1 | Select-Object -First 3
        return ($LASTEXITCODE -eq 0 -or $out -join '' | Select-String -Pattern 'keytool' -Quiet)
    } catch {
        return $false
    }
}

function Get-ValidDir {
    <#
    Запрос каталога с проверкой: должен существовать или быть создаваемым.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Prompt,
        [string]$Default = ''
    )

    while ($true) {
        $path = Ask-String -Prompt $Prompt -Default $Default -Mandatory

        try {
            $full = [System.IO.Path]::GetFullPath($path)
        } catch {
            Write-Warn 'Некорректный путь — проверьте раскладку и символы.'
            continue
        }

        # Путь не должен выходить за пределы диска или быть корневым.
        if ([System.IO.Path]::GetPathRoot($full) -eq $full) {
            Write-Warn 'Укажите конкретную папку, а не корень диска.'
            continue
        }

        if (Test-Path $full) {
            return $full
        }

        $create = Ask-String -Prompt "Папки нет. Создать её? (y/n)" -Default 'y'
        if ($create -match '^(y|д|yes|да)$') {
            try {
                New-Item -ItemType Directory -Path $full -Force | Out-Null
                Write-Ok "Создана папка: $full"
                return $full
            } catch {
                Write-Warn "Не удалось создать папку: $($_.Exception.Message)"
                continue
            }
        }
        # Иначе повторяем запрос.
    }
}

# --- Основной сценарий --------------------------------------------------------

Clear-Host
Write-Host ''
Write-Host '===========================================================' -ForegroundColor Cyan
Write-Host '  Создание Android keystore для mwTTT (крестики-нолики)   ' -ForegroundColor Cyan
Write-Host '===========================================================' -ForegroundColor Cyan
Write-Host ''
Write-Host 'Что это и зачем нужно:' -ForegroundColor White
Write-Host '  Android требует, чтобы APK был подписан ключом. Без своего' -ForegroundColor Gray
Write-Host '  ключа приложение нельзя выпустить в Google Play, а обновление' -ForegroundColor Gray
Write-Host '  поверх установленной версии станет невозможным.' -ForegroundColor Gray
Write-Host ''
Write-Host 'Важно запомнить:' -ForegroundColor Yellow
Write-Host '  • Потеряете keystore или пароли — не сможете выпускать обновления.' -ForegroundColor Gray
Write-Host '  • Сделайте резервную копию файла в надёжном месте.' -ForegroundColor Gray
Write-Host '  • Файл ключа и пароли НЕ должны попадать в git.' -ForegroundColor Gray
Write-Host ''

if (-not $NonInteractive) {
    Read-Host 'Нажмите Enter, чтобы продолжить'
}

# Шаг 1: поиск keytool.
Write-Step 'Шаг 1 из 6. Поиск keytool.exe'

$keytool = Find-Keytool

if (-not $keytool) {
    Write-Host ''
    Write-Host '    keytool.exe не найден автоматически.' -ForegroundColor Yellow
    Write-Host ''
    Write-Host '    Где он лежит? Обычно это один из путей:' -ForegroundColor White
    Write-Host '      C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe' -ForegroundColor Gray
    Write-Host '      C:\Program Files\Java\jdk-<версия>\bin\keytool.exe' -ForegroundColor Gray
    Write-Host ''
    Write-Host '    Откройте проводник, найдите файл и вставьте полный путь.' -ForegroundColor White
    Write-Host ''

    $manual = Ask-String -Prompt 'Полный путь к keytool.exe' -Mandatory `
        -Validator {
            param($p)
            if (-not (Test-Path $p)) { return "Файл не найден: $p" }
            if ((Split-Path $p -Leaf) -notmatch 'keytool') {
                return 'Это не keytool.exe — укажите файл с именем keytool.exe'
            }
            return $null
        }

    $keytool = $manual
}

Write-Ok "Найден: $keytool"

if (-not (Test-KeytoolWorks -Path $keytool)) {
    Write-Warn 'keytool отвечает не так, как ожидается — но пробуем продолжить.'
}

# Шаг 2: место для keystore.
Write-Step 'Шаг 2 из 6. Куда сохранить keystore'

Write-Host ''
Write-Host '    Рекомендую папку вне проекта, например:' -ForegroundColor White
Write-Host '      C:\Users\<вы>\Documents\keystores' -ForegroundColor Gray
Write-Host '    или на внешнем диске / в облачной папке с синхронизацией.' -ForegroundColor Gray
Write-Host ''

$docs = [Environment]::GetFolderPath('MyDocuments')
$defaultDir = if ($docs) { Join-Path $docs 'keystores' } else { '' }

$storeDir = Get-ValidDir -Prompt 'Каталог для keystore' -Default $defaultDir

$keystoreName = 'mwttt-upload.jks'
$keystorePath = Join-Path $storeDir $keystoreName

if (Test-Path $keystorePath) {
    Write-Host ''
    Write-Warn "Файл уже существует: $keystorePath"
    Write-Host ''
    $overwrite = Ask-String -Prompt 'Перезаписать его? (y/n)' -Default 'n'
    if ($overwrite -notmatch '^(y|д|yes|да)$') {
        Write-Host ''
        Write-Host '    Прервано пользователем: существующий ключ не тронут.' -ForegroundColor Yellow
        Write-Host '    Выберите другой каталог или имя файла и запустите скрипт заново.' -ForegroundColor Gray
        exit 1
    }
    Write-Warn 'Старый файл будет перезаписан. Убедитесь, что у вас есть его копия!'
}

# Шаг 3: реквизиты подписанта.
Write-Step 'Шаг 3 из 6. Реквизиты подписанта (DN)'

Write-Host ''
Write-Host '    Эти данные видны в отчёте, но не в самом приложении.' -ForegroundColor Gray
Write-Host '    Можно оставить значения по умолчанию.' -ForegroundColor Gray
Write-Host ''

if (-not $City) {
    $City = Ask-String -Prompt 'Город' -Default 'Moscow'
}
if (-not $State) {
    $State = Ask-String -Prompt 'Область/регион' -Default 'Moscow'
}

$dn = "CN=$Alias, OU=$GroupName, O=$Organization, L=$City, ST=$State, C=$CountryCode"
Write-Ok "DN: $dn"

# Шаг 4: пароли.
Write-Step 'Шаг 4 из 6. Пароли'

Write-Host ''
Write-Host '    Пароль хранилища (storepass) и ключа (keypass) могут совпадать.' -ForegroundColor Gray
Write-Host '    Введите надёжный пароль или оставьте пустым для автогенерации.' -ForegroundColor Gray
Write-Host '    ОБЯЗАТЕЛЬНО сохраните его — восстановить нельзя.' -ForegroundColor Yellow
Write-Host ''

$genPassword = Ask-String -Prompt 'Сгенерировать пароли автоматически? (y/n)' -Default 'y'
$autoPasswords = $genPassword -match '^(y|д|yes|да)$'

if ($autoPasswords) {
    $storePass = New-RandomPassword
    $keyPass = $storePass
    Write-Ok 'Пароли сгенерированы.'
} else {
    $storePass = Ask-Secret -Prompt 'Пароль хранилища (storepass)' -Confirm
    $keyPass = Ask-Secret -Prompt 'Пароль ключа (keypass)' -Confirm
}

# Показ сгенерированного пароля — иначе его некуда взять.
if ($autoPasswords) {
    Write-Host ''
    Write-Host '    ┌─────────────────────────────────────────────┐' -ForegroundColor Yellow
    Write-Host '    │  СКОПИРУЙТЕ ПАРОЛЬ ПРЯМО СЕЙЧАС             │' -ForegroundColor Yellow
    Write-Host '    └─────────────────────────────────────────────┘' -ForegroundColor Yellow
    Write-Host ''
    Write-Host "    $storePass" -ForegroundColor White
    Write-Host ''

    if (-not $NonInteractive) {
        Read-Host 'Нажмите Enter, когда сохранили пароль'
    }

    # Предложение сохранить в файл рядом с keystore.
    $saveToFile = Ask-String -Prompt 'Сохранить пароль в файл рядом с keystore? (y/n)' -Default 'y'
    if ($saveToFile -match '^(y|д|yes|да)$') {
        $passFile = Join-Path $storeDir 'mwttt-keystore-password.txt'
        $passLines = @(
            "# Пароль keystore для mwTTT" ,
            "# Создан: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" ,
            "# ВНИМАНИЕ: не храните этот файл в git и не отправляйте по почте." ,
            "" ,
            "keystore: $keystoreName" ,
            "alias: $Alias" ,
            "storepass: $storePass" ,
            "keypass: $keyPass" ,
            "" ,
            "DN: $dn"
        )
        # Без BOM: файл для чтения обычными инструментами.
        [System.IO.File]::WriteAllLines($passFile, $passLines, (New-Object System.Text.UTF8Encoding($false)))
        Write-Ok "Пароль сохранён: $passFile"
        Write-Warn 'Переместите этот файл в надёжное место и не коммитьте его.'
    }
}

# Шаг 5: генерация.
Write-Step 'Шаг 5 из 6. Создание keystore'

$expiry = (Get-Date).AddYears($ValidityYears).ToString('dd.MM.yyyy')
$validityDays = $ValidityYears * 365

Write-Host ''
Write-Host "    Команда:" -ForegroundColor Gray
Write-Host "    keytool -genkeypair -v" -ForegroundColor DarkGray
Write-Host "      -keystore `"$keystorePath`"" -ForegroundColor DarkGray
Write-Host "      -alias $Alias" -ForegroundColor DarkGray
Write-Host "      -keyalg RSA -keysize $KeySize -validity $validityDays" -ForegroundColor DarkGray
Write-Host "      -dname `"$dn`"" -ForegroundColor DarkGray
Write-Host ''

$keytoolArgs = @(
    '-genkeypair',
    '-v',
    '-keystore', $keystorePath,
    '-storepass', $storePass,
    '-keypass', $keyPass,
    '-alias', $Alias,
    '-keyalg', 'RSA',
    '-keysize', $KeySize.ToString(),
    '-validity', $validityDays.ToString(),
    '-dname', $dn,
    '-sigalg', 'SHA256withRSA'
)

& $keytool @keytoolArgs
$exitCode = $LASTEXITCODE

Write-Host ''
if ($exitCode -ne 0) {
    Write-Host '    KEYSTORE НЕ создан (keytool вернул ошибку).' -ForegroundColor Red
    Write-Host ''
    Write-Host '    Частые причины:' -ForegroundColor White
    Write-Host '      • Нет прав на запись в каталог — выберите другой путь.' -ForegroundColor Gray
    Write-Host '      • Файл занят другим процессом.' -ForegroundColor Gray
    Write-Host '      • Неверный путь к keytool.' -ForegroundColor Gray
    Write-Host ''
    exit 1
}

if (-not (Test-Path $keystorePath)) {
    Write-Host '    Файл не появился — проверьте сообщения выше.' -ForegroundColor Red
    exit 1
}

$size = (Get-Item $keystorePath).Length
Write-Ok "Keystore создан: $keystorePath ($size байт)"
Write-Ok "Алиас: $Alias, срок действия до $expiry"

# Шаг 6: отпечаток и что дальше.
Write-Step 'Шаг 6 из 6. Отпечаток и следующие шаги'

Write-Host ''
Write-Host '    Отпечаток SHA-256 (нужен для Google Play App Signing):' -ForegroundColor White
Write-Host ''

$fpArgs = @(
    '-list',
    '-v',
    '-keystore', $keystorePath,
    '-storepass', $storePass,
    '-alias', $Alias
)

$fpOutput = & $keytool @fpArgs 2>&1
$fpOutput | ForEach-Object { Write-Host "      $_" -ForegroundColor DarkGray }

# Записываем key.properties для локальной сборки подписанного APK.
Write-Host ''

$propsPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'android\key.properties'
$propsDir = Split-Path $propsPath -Parent

$writeProps = Ask-String -Prompt 'Записать android/key.properties (для локальной сборки)? (y/n)' -Default 'y'

if ($writeProps -match '^(y|д|yes|да)$') {
    if (-not (Test-Path $propsDir)) {
        New-Item -ItemType Directory -Path $propsDir -Force | Out-Null
    }

    $props = @(
        '# Настройки подписи Android-сборки mwTTT.',
        '# Файл содержит пароли — он добавлен в .gitignore и не коммитится.',
        '# Документация Gradle signing configs: https://developer.android.com/studio/publish/app-signing',
        '',
        "storeFile=$($keystorePath -replace '\\', '/')" ,
        "storePassword=$storePass" ,
        "keyPassword=$keyPass" ,
        "keyAlias=$Alias"
    )
    [System.IO.File]::WriteAllLines($propsPath, $props, (New-Object System.Text.UTF8Encoding($false)))
    Write-Ok "Записан: $propsPath"
}

# Итоговая инструкция.
Write-Host ''
Write-Host '===========================================================' -ForegroundColor Green
Write-Host '  ГОТОВО. Что делать дальше:' -ForegroundColor Green
Write-Host '===========================================================' -ForegroundColor Green
Write-Host ''
Write-Host '  1. Сделайте резервную копию файла:' -ForegroundColor White
Write-Host "       $keystorePath" -ForegroundColor Gray
Write-Host '     и рядом лежащего файла с паролем (если создавали).' -ForegroundColor Gray
Write-Host '     Копия должна быть вне этого компьютера.' -ForegroundColor Gray
Write-Host ''
Write-Host '  2. Проверьте .gitignore — там должны быть строки:' -ForegroundColor White
Write-Host '       *.jks  *.keystore  android/key.properties' -ForegroundColor Gray
Write-Host ''
Write-Host '  3. Подписанная сборка в CI берёт секреты из GitHub Secrets:' -ForegroundColor White
Write-Host '     Settings -> Secrets and variables -> Actions, добавить:' -ForegroundColor Gray
Write-Host '       KEYSTORE_BASE64  — base64 файла keystore' -ForegroundColor Gray
Write-Host '       KEYSTORE_PASSWORD, KEY_PASSWORD, KEY_ALIAS' -ForegroundColor Gray
Write-Host ''
Write-Host '  4. Base64 можно получить командой (PowerShell):' -ForegroundColor White
Write-Host "       [Convert]::ToBase64String([IO.File]::ReadAllBytes('$keystorePath')) | Set-Clipboard" -ForegroundColor Gray
Write-Host '     — результат сразу окажется в буфере обмена.' -ForegroundColor Gray
Write-Host ''
Write-Host '  5. Локальная сборка подписанного APK:' -ForegroundColor White
Write-Host '       flutter build apk --release' -ForegroundColor Gray
Write-Host '     (Gradle подхватит android/key.properties, если он записан).' -ForegroundColor Gray
Write-Host ''
