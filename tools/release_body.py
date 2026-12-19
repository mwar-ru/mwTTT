#!/usr/bin/env python3
"""Извлекает описание релиза из CHANGELOG.md для тела GitHub Release.

Зачем: `generate_release_notes: true` у softprops/action-gh-release собирает
автоматическое описание из заголовков PR и коммитов — получается технический
список, непонятный человеку. Мы же пишем в CHANGELOG.md связный текст на
человеческом языке (что сломалось, почему, как починили) и хотим, чтобы
он же попадал в описание релиза на GitHub.

Скрипт находит в CHANGELOG.md секцию `## [X.Y.Z] - ДАТА` и выводит её
содержимое (без заголовка версии) в stdout. Если секции нет — печатает
заглушку, чтобы релиз всё равно вышел с внятным текстом.

Использование:
    python3 tools/release_body.py 0.7.2 > release_body.md
"""
import re
import sys


def _normalize_version(version: str) -> str:
    """Очищает версию от префикса `v` и тега-суффикса.

    GitHub Release может создаваться по тегу `v0.7.2-1` (когда основной тег
    занят), но в CHANGELOG секция называется `## [0.7.2]`. Отрезаем всё,
    что идёт после дефиса в номере версии, чтобы `0.7.2-1` → `0.7.2`.
    """
    core = version.lstrip('v')
    # Номер версии — это X.Y.Z; отрезаем хвост вида -1, -hotfix и т.п.
    m = re.match(r'^(\d+\.\d+\.\d+)', core)
    return m.group(1) if m else core


def extract_version_section(changelog_text: str, version: str) -> str:
    """Возвращает текст секции `## [version]` без заголовка.

    Секция начинается строкой вида `## [0.7.2] - 2026-12-19` (допускаются
    префиксы `v`, пробелы) и заканчивается следующей секцией `## [` или
    концом файла. Версия может приходить с тег-суффиксом (`0.7.2-1`).
    """
    # Ищем заголовок нужной версии; номер может быть с префиксом v и
    # тег-суффиксом после дефиса.
    core = _normalize_version(version)
    header_pattern = re.compile(
        r'^##\s*\[v?' + re.escape(core) + r'\].*$',
        re.MULTILINE,
    )
    match = header_pattern.search(changelog_text)
    if not match:
        return ''

    body_start = match.end()
    # Тело — до следующего заголовка `## [` или конца файла.
    next_section = re.compile(r'^##\s*\[', re.MULTILINE)
    tail = changelog_text[body_start:]
    next_match = next_section.search(tail)
    if next_match:
        body = tail[:next_match.start()]
    else:
        body = tail

    return body.strip()


def main() -> int:
    if len(sys.argv) < 2:
        print('Использование: release_body.py <версия>', file=sys.stderr)
        return 2

    version = sys.argv[1]
    try:
        with open('CHANGELOG.md', encoding='utf-8') as fh:
            changelog = fh.read()
    except OSError as exc:
        print(f'Не удалось прочитать CHANGELOG.md: {exc}', file=sys.stderr)
        return 1

    body = extract_version_section(changelog, version)
    if not body:
        # Заглушка: релиз должен выйти с внятным текстом, даже если
        # CHANGELOG не содержит секции для этой версии.
        body = (
            f'Релиз mwTTT {version}.\n\n'
            'Подробные изменения см. в CHANGELOG.md.'
        )

    # Пишем в файл, указанный вторым аргументом (или stdout).
    if len(sys.argv) >= 3:
        with open(sys.argv[2], 'w', encoding='utf-8') as fh:
            fh.write(body)
    else:
        print(body)

    return 0


if __name__ == '__main__':
    sys.exit(main())
