#!/usr/bin/env python3
"""Тесты для tools/release_body.py.

Проверяют извлечение секции версии из CHANGELOG.md — этот текст идёт
в описание GitHub Release вместо автогенерации по заголовкам PR.

Запуск: python3 test/release_body_test.py
"""
import os
import sys
import tempfile

# Добавляем tools/ в путь, чтобы импортировать скрипт.
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'tools'))

from release_body import extract_version_section


def test_extracts_simple_section():
    """Обычная секция извлекается целиком, без заголовка версии."""
    changelog = '''# Changelog

## [0.7.2] - 2026-12-19

### Fixed

- Скрыты подсказки на Android.

### Changed

- Версия 0.7.2+28.

## [0.7.1] - 2026-12-19

### Fixed

- Старое изменение.
'''
    body = extract_version_section(changelog, '0.7.2')
    assert 'Скрыты подсказки на Android' in body, body
    assert 'Версия 0.7.2+28' in body, body
    # Не должно попадать содержимое следующей секции.
    assert 'Старое изменение' not in body, body
    # Заголовок версии не включается в тело.
    assert '## [0.7.2]' not in body, body
    print('test_extracts_simple_section: OK')


def test_v_prefix_in_changelog():
    """Заголовок с префиксом v (## [v0.7.2]) тоже находится."""
    changelog = '''## [v0.7.2] - 2026-12-19

- Изменение с префиксом v.
'''
    body = extract_version_section(changelog, '0.7.2')
    assert 'Изменение с префиксом v' in body, body
    print('test_v_prefix_in_changelog: OK')


def test_v_prefix_in_query():
    """Запрос с префиксом v (0.7.2 или v0.7.2) находит секцию без префикса."""
    changelog = '''## [0.7.2] - 2026-12-19

- Изменение.
'''
    body = extract_version_section(changelog, 'v0.7.2')
    assert 'Изменение' in body, body
    print('test_v_prefix_in_query: OK')


def test_missing_version_returns_empty():
    """Отсутствующая версия возвращает пустую строку (заглушку ставит main)."""
    changelog = '''## [0.7.1] - 2026-12-19

- Старое.
'''
    body = extract_version_section(changelog, '9.9.9')
    assert body == '', repr(body)
    print('test_missing_version_returns_empty: OK')


def test_last_section_without_trailing():
    """Последняя секция без следующей извлекается до конца файла."""
    changelog = '''## [0.7.2] - 2026-12-19

### Fixed

- Единственное изменение в конце файла.
'''
    body = extract_version_section(changelog, '0.7.2')
    assert 'Единственное изменение в конце файла' in body, body
    print('test_last_section_without_trailing: OK')


def test_tag_suffix_stripped():
    """Версия с тег-суффиксом (0.7.2-1) находит секцию ## [0.7.2].

    Это кейс, когда основной тег занят и релиз делается по тегу v0.7.2-1,
    но в CHANGELOG секция называется ## [0.7.2].
    """
    changelog = '''## [0.7.2] - 2026-12-19

### Fixed

- Скрыты подсказки на мобильных.
'''
    body = extract_version_section(changelog, '0.7.2-1')
    assert 'Скрыты подсказки на мобильных' in body, body
    print('test_tag_suffix_stripped: OK')


def test_hotfix_suffix_stripped():
    """Версия с текстовым суффиксом (0.7.2-hotfix) тоже матчится."""
    changelog = '''## [0.7.2] - 2026-12-19

- Изменение.
'''
    body = extract_version_section(changelog, '0.7.2-hotfix')
    assert 'Изменение' in body, body
    print('test_hotfix_suffix_stripped: OK')


def test_real_changelog():
    """Проверка на реальном CHANGELOG.md проекта, если он доступен."""
    changelog_path = os.path.join(
        os.path.dirname(__file__), '..', 'CHANGELOG.md'
    )
    if not os.path.exists(changelog_path):
        print('test_real_changelog: CHANGELOG.md не найден, пропуск')
        return
    with open(changelog_path, encoding='utf-8') as fh:
        changelog = fh.read()
    # 0.7.2 — версия этого релиза; она обязана быть в CHANGELOG.
    body = extract_version_section(changelog, '0.7.2')
    assert body != '', 'секция 0.7.2 должна быть в CHANGELOG.md'
    assert 'Android' in body or 'iOS' in body, body
    print('test_real_changelog: OK')


if __name__ == '__main__':
    test_extracts_simple_section()
    test_v_prefix_in_changelog()
    test_v_prefix_in_query()
    test_missing_version_returns_empty()
    test_last_section_without_trailing()
    test_tag_suffix_stripped()
    test_hotfix_suffix_stripped()
    test_real_changelog()
    print('\nВсе тесты release_body.py пройдены.')
