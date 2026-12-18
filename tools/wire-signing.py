#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Подключение signing config к Android-сборке mwTTT.

Скрипт вызывается из CI (шаг *Wire signing config*) после того, как ключ
восстановлен из GitHub Secrets и рядом записан key.properties.

Поддерживаются оба варианта шаблона Flutter: Groovy (build.gradle) и Kotlin DSL
(build.gradle.kts). Если секреты не заданы, CI не вызывает этот скрипт вообще —
APK собирается подписью по умолчанию.

Использование:
    python3 tools/wire-signing.py <путь к gradle-файлу> <путь к key.properties>
"""

from __future__ import annotations

import re
import sys
from pathlib import Path


def _groovy_block(properties_path: str) -> list[str]:
    """Блок signingConfigs для Groovy-шаблона (4 пробела внутри android {})."""
    return [
        'signingConfigs {',
        '    release {',
        '        def props = new Properties()',
        '        file("%s").withInputStream { props.load(it) }' % properties_path,
        '        storeFile file(props.getProperty("storeFile"))',
        '        storePassword props.getProperty("storePassword")',
        '        keyPassword props.getProperty("keyPassword")',
        '        keyAlias props.getProperty("keyAlias")',
        '    }',
        '}',
        '',
    ]


def _kts_block(properties_path: str) -> list[str]:
    """Блок signingConfigs для Kotlin DSL (KTS)."""
    return [
        'signingConfigs {',
        '    create("release") {',
        '        val props = java.util.Properties()',
        '        file("%s").inputStream().use { props.load(it) }' % properties_path,
        '        storeFile = file(props.getProperty("storeFile"))',
        '        storePassword = props.getProperty("storePassword")',
        '        keyPassword = props.getProperty("keyPassword")',
        '        keyAlias = props.getProperty("keyAlias")',
        '    }',
        '}',
        '',
    ]


def is_kts(gradle_path: Path) -> bool:
    return gradle_path.name.endswith('.kts')


def find_default_config(text: str) -> re.Match[str] | None:
    """Первое вхождение defaultConfig { в блоке android."""
    return re.search(r'(?m)^(\s*)defaultConfig\s*\{', text)


def wire_groovy(text: str, properties_path: str) -> tuple[str, str]:
    """Правка Groovy build.gradle. Возвращает (новый текст, отчёт)."""
    if 'signingConfigs' in text:
        return text, 'signingConfigs уже есть — правка не нужна'

    match = find_default_config(text)
    if match is None:
        raise SystemExit('::error::в build.gradle не найден defaultConfig')

    indent = match.group(1)
    block_lines = _groovy_block(properties_path)
    block = '\n'.join(indent + line if line else '' for line in block_lines)
    text = text[: match.start()] + block + text[match.start():]

    # Шаблон Flutter ставит для release подпись по умолчанию — меняем её.
    if 'signingConfig = signingConfigs.debug' in text:
        text = text.replace(
            'signingConfig = signingConfigs.debug',
            'signingConfig = signingConfigs.release',
            1,
        )
        note = 'release переведён с signingConfigs.debug на release'
    elif 'buildTypes {' in text:
        # Резервный путь: если шаблоном подпись не задана, добавляем release.
        text = text.replace(
            'buildTypes {\n',
            'buildTypes {\n' + indent + '    release {\n'
            + indent + '        signingConfig signingConfigs.release\n'
            + indent + '    }\n',
            1,
        )
        note = 'добавлен release buildType с signingConfig'
    else:
        raise SystemExit('::error::в build.gradle не найден buildTypes')

    return text, note


def wire_kts(text: str, properties_path: str) -> tuple[str, str]:
    """Правка Kotlin DSL build.gradle.kts."""
    if 'signingConfigs' in text:
        return text, 'signingConfigs уже есть — правка не нужна'

    match = find_default_config(text)
    if match is None:
        raise SystemExit('::error::в build.gradle.kts не найден defaultConfig')

    indent = match.group(1)
    block_lines = _kts_block(properties_path)
    block = '\n'.join(indent + line if line else '' for line in block_lines)
    text = text[: match.start()] + block + text[match.start():]

    if 'signingConfigs.debug' in text:
        text = text.replace('signingConfigs.debug', 'signingConfigs.release', 1)
        note = 'release переведён с signingConfigs.debug на release'
    elif 'buildTypes {' in text:
        text = text.replace(
            'buildTypes {\n',
            'buildTypes {\n' + indent + '    getByName("release") {\n'
            + indent + '        signingConfig = signingConfigs.getByName("release")\n'
            + indent + '    }\n',
            1,
        )
        note = 'добавлен release с signingConfig'
    else:
        raise SystemExit('::error::в build.gradle.kts не найден buildTypes')

    return text, note


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print('Использование: wire-signing.py <gradle-файл> <key.properties>')
        return 2

    gradle_path = Path(argv[1])
    properties_path = argv[2]

    if not gradle_path.is_file():
        raise SystemExit('::error::файл не найден: %s' % gradle_path)
    if not Path(properties_path).is_file():
        raise SystemExit('::error::key.properties не найден: %s' % properties_path)

    text = gradle_path.read_text(encoding='utf-8')

    if is_kts(gradle_path):
        new_text, note = wire_kts(text, properties_path)
    else:
        new_text, note = wire_groovy(text, properties_path)

    gradle_path.write_text(new_text, encoding='utf-8')
    print('OK: %s — %s' % (gradle_path, note))
    return 0


if __name__ == '__main__':
    raise SystemExit(main(sys.argv))
