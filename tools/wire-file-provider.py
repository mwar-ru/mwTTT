"""Добавить FileProvider в AndroidManifest.xml Flutter-проекта.

Нужен для установки APK: системный установщик пакетов с Android 7 не
принимает file:// URI, поэтому скачанный файл отдаётся через content://
от FileProvider.

Скрипт вынесен из workflow отдельно: встраивать Python с triple-quoted
строками прямо в YAML хрупко — `${applicationId}` внутри блока `run: |`
ломал разбор workflow (сборка падала за 4 секунды без единого job).
"""

from __future__ import annotations

import sys
from pathlib import Path

# Путь к file_paths.xml в ресурсах приложения.
RESOURCES = "@xml/file_paths"

# Формируется вне строки: литерал ${applicationId} в YAML ломает разбор.
AUTHORITY_PREFIX = "$" + "{applicationId}"

PROVIDER = """        <provider
            android:name="androidx.core.content.FileProvider"
            android:authorities="AUTHORITY_PLACEHOLDER"
            android:exported="false"
            android:grantUriPermissions="true">
            <meta-data
                android:name="android.support.FILE_PROVIDER_PATHS"
                android:resource="RESOURCES_PLACEHOLDER" />
        </provider>"""


def build_provider() -> str:
    return (PROVIDER
            .replace("AUTHORITY_PLACEHOLDER", AUTHORITY_PREFIX + ".fileprovider")
            .replace("RESOURCES_PLACEHOLDER", RESOURCES))


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print("::error::нужен путь к AndroidManifest.xml")
        return 1

    manifest = Path(argv[1])
    if not manifest.is_file():
        print(f"::error::{manifest} не найден")
        return 1

    text = manifest.read_text(encoding="utf-8")

    # Повторный прогон не должен плодить дубли provider.
    if "FileProvider" in text and "FILE_PROVIDER_PATHS" in text:
        print("FileProvider уже в манифесте")
        return 0

    closing = "    </application>"
    if closing not in text:
        print("::error::в AndroidManifest.xml нет закрывающего тега application")
        return 1

    text = text.replace(closing, build_provider() + "\n" + closing, 1)
    manifest.write_text(text, encoding="utf-8")
    print(f"FileProvider добавлен в {manifest}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
