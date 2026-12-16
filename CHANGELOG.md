# Changelog

Все значимые изменения проекта документируются в этом файле.
Формат основан на [Keep a Changelog](https://keepachangelog.com/ru/1.1.0/),
проект придерживается [семантического версионирования](https://semver.org/lang/ru/).

## [0.1.3] - 2026-12-16

### Added
- CI: GitHub Release по тегам `v*` — job `release` скачивает артефакты всех
  платформ (Windows EXE, Linux-бандл, Android APK) и создаёт релиз с assets.
- APK теперь собирается в `--release` (был `--debug`), артефакт `mwttt-android`.

## [0.1.2] - 2026-12-16

Первая зелёная CI-сборка: analyze + тесты, APK (Android), Linux-бандл и
Windows-EXE собраны в одном прогоне (run 49858113979).

## [0.1.1] - 2026-12-16

### Fixed
- Тест диагонали `2-4-6`: исправлена последовательность ходов (диагональ выигрывала
  за X вместо O из-за чётности хода).
- CI Windows: каркас `windows/` генерируется через `flutter create --template=app`
  во временную папку с копированием, как для Linux и Android. Убраны рекурсивная
  замена генератора CMake и передача `-G "Visual Studio 17 2022"`.
- CI Windows (главная причина падения): Flutter 3.24.5 выбирает CMake-генератор
  по мажорной версии VS и для любой версии, кроме 17, возвращает
  `Visual Studio 16 2019`, которой на свежих runner-images уже нет. Обновлён
  `FLUTTER_VERSION` на актуальный stable 3.50.3, где добавлен кей
  `18 => 'Visual Studio 18 2026'`.

### Changed
- Минимальный Dart SDK поднят до `>=3.9.0` (соответствует Flutter 3.50.x).
- CI: `flutter analyze --no-fatal-infos` — info-подсказки (deprecated
  `package:flutter/material.dart` после v3.47) больше не роняют сборку.
- CI Windows: упаковка артефакта ищет каталог с готовым `.exe` автоматически —
  в Flutter 3.50 путь вывода изменился и `build/windows/x64/release/bundle`
  больше не существует.


## [0.1.0] - 2026-12-15

### Added
- Логика крестиков-ноликов (`lib/game.dart`): ходы, победа по строкам/столбцам/диагоналям,
  ничья, запрет хода в занятую клетку и после конца партии.
- UI в режиме hot-seat (`lib/main.dart`): поле 3×3, статус хода, подсветка выигрышной
  линии, кнопка «Новая игра».
- Юнит-тесты логики (`test/game_test.dart`).
- CI на GitHub Actions: `flutter analyze` + `flutter test`, затем параллельная сборка
  APK (Android), Linux-бандла и Windows-EXE с выкладкой артефактов.
- Поддержка трёх целевых платформ: Windows, Linux, Android.
