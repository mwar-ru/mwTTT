# mwTTT

Минималистичные **крестики-нолики** на Flutter. Режим **hot-seat**: два игрока
ходят по очереди на одном устройстве. Без ИИ-соперника, без сохранений, без сети —
только поле 3×3, счётчик ходов и подсветка выигрышной линии.

## Платформы

| Платформа | Сборка |
|---|---|
| Windows | `flutter build windows --release` |
| Linux | `flutter build linux --release` |
| Android | `flutter build apk` |

## Структура

```
lib/game.dart    — чистая логика игры (без зависимостей от Flutter)
lib/main.dart    — UI: поле, статус, кнопка «Новая игра»
test/            — юнит-тесты логики
```

`lib/game.dart` намеренно ничего не знает про Flutter — вся логика
(ходы, победа, ничья, запрет хода в занятую клетку) покрыта тестами и
проверяется в CI.

## Платформенные каталоги

Каталоги `android/`, `linux/`, `windows/` **не хранятся в репозитории** (в них лежит
бинарный `gradle-wrapper.jar`). Они генерируются на месте:

- в CI — автоматически, шагом *Generate … platform folder* (`flutter create` во
  временную папку + копирование только нужного каталога);
- локально — одной командой:

```bash
flutter create --project-name mwttt --platforms=android,linux,windows .
```

## Локальный запуск

```bash
flutter pub get
flutter run -d <device>
```

Тесты и линтер:

```bash
flutter analyze
flutter test
```

## CI

`.github/workflows/build.yml` при каждом push в `main`:

1. **Analyze & Test** — `flutter analyze` + `flutter test`;
2. параллельно, если тесты зелёные: сборка **APK**, **Linux-бандла** и **Windows-EXE**.

Артефакты лежат на странице запуска (Actions → выбранный run → **Artifacts**).

Версия Flutter фиксируется в `env.FLUTTER_VERSION` workflow.

## Лицензия

Учебный/тестовый проект.
