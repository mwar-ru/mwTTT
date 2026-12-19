/// Проверка целостности распакованного бандла на десктопе.
///
/// Кейс из практики: новый бандл распаковывали в папку, где уже лежала
/// прошлая версия. Часть файлов не перезаписалась (их держал запущенный
/// процесс или синхронизация OneDrive), из-за чего EXE стартовал, а окно
/// оставалось пустым — без падения и без единой подсказки. Переименование
/// папки помогало, потому что распаковка шла в чистый каталог.
///
/// Эта проверка ничего не «чинит»: она сравнивает, что реально лежит рядом
/// с EXE, с ожидаемой структурой Flutter-бандла, пишет расхождения в лог и
/// при отсутствии ассетов показывает экран вместо пустого окна.
library;

import 'dart:io';

/// Имя каталога с файлами Flutter внутри каталога с EXE.
const String kBundleDataDirName = 'data';

/// Имя каталога ассетов внутри data.
const String kBundleAssetsDirName = 'flutter_assets';

/// Файл данных ICU: есть в каждом бандле Flutter.
const String kBundleIcuFileName = 'icudtl.dat';

/// Скомпилированный Dart-код приложения (Flutter Windows/Linux).
///
/// Без него EXE стартует, окно рисуется, но UI пуст: движок не может
/// загрузить приложение. Именно этот файл чаще всего не дописывается
/// при распаковке поверх работающей копии бандла.
const String kBundleAppFileName = 'app.so';

/// Минимальный разумный размер каталога ассетов в байтах.
///
/// Реальный бандл содержит NOTICES.Z и манифесты — суммарно десятки
/// килобайт. Значение ниже означает, что часть файлов не записалась.
const int kBundleMinAssetsBytes = 4096;

/// Сколько файлов перечислять в отчёте лога.
const int kBundleReportLimit = 30;

/// Результат проверки бандла.
class BundleCheck {
  const BundleCheck({
    required this.fatal,
    required this.problems,
    required this.report,
  });

  /// Ассетов нет вовсе — интерфейс всё равно будет пустым.
  final bool fatal;

  /// Найденные расхождения с ожидаемой структурой.
  final List<String> problems;

  /// Строки для лога: что реально лежит в каталоге.
  final List<String> report;

  /// Короткая строка для экрана ошибки.
  String describe() => problems.isEmpty ? '' : problems.join('\n');
}

/// Проверить бандл в каталоге [directory] (обычно рядом с EXE).
///
/// Никогда не бросает исключений: недоступный каталог — это просто
/// расхождение в отчёте, а не падение запуска.
BundleCheck checkBundle(String? directory) {
  final problems = <String>[];
  final report = <String>[];

  if (directory == null || directory.isEmpty) {
    report.add('bundle: каталог приложения не определён');
    return BundleCheck(fatal: false, problems: problems, report: report);
  }

  report.add('bundle: каталог $directory');

  final Directory dir;
  try {
    dir = Directory(directory);
  } catch (error) {
    problems.add('каталог недоступен: $error');
    return BundleCheck(fatal: false, problems: problems, report: report);
  }

  if (!dir.existsSync()) {
    problems.add('каталог приложения не найден');
    return BundleCheck(fatal: false, problems: problems, report: report);
  }

  // Что лежит прямо рядом с EXE — по этим именам видно распаковку поверх
  // старой версии: файлы прошлой сборки остаются, новые не перезаписываются.
  final adjacent = <String>[];
  try {
    for (final entity in dir.listSync()) {
      final name = entity.path.split(Platform.pathSeparator).last;
      adjacent.add(name);
      if (adjacent.length >= kBundleReportLimit) break;
    }
  } catch (error) {
    problems.add('не удалось прочитать каталог: $error');
  }
  adjacent.sort();
  report.add('bundle: у EXE: ${adjacent.join(', ')}');

  final dataDir = Directory(
    '${dir.path}${Platform.pathSeparator}$kBundleDataDirName',
  );
  if (!dataDir.existsSync()) {
    problems.add(
      'нет каталога $kBundleDataDirName рядом с EXE — '
      'бандл распакован не полностью',
    );
    return BundleCheck(fatal: true, problems: problems, report: report);
  }

  final icu = File(
    '${dataDir.path}${Platform.pathSeparator}$kBundleIcuFileName',
  );
  if (!icu.existsSync()) {
    problems.add('нет $kBundleIcuFileName в $kBundleDataDirName');
  } else {
    report.add('bundle: $kBundleIcuFileName = ${_sizeOrError(icu)} байт');
    if (_sizeOf(icu) == 0) {
      problems.add('$kBundleIcuFileName пустой (0 байт) — файл не дописался');
    }
  }

  // app.so — скомпилированный Dart-код. Его отсутствие или нулевой размер
  // даёт ровно тот симптом, который ловили месяцами: EXE работает, окно
  // рисуется, но интерфейс пуст — движку нечего выполнять.
  final appFile = File(
    '${dataDir.path}${Platform.pathSeparator}$kBundleAppFileName',
  );
  if (!appFile.existsSync()) {
    problems.add(
      'нет $kBundleAppFileName в $kBundleDataDirName — '
      ' Dart-код приложения не распаковался',
    );
  } else {
    report.add('bundle: $kBundleAppFileName = ${_sizeOrError(appFile)} байт');
    if (_sizeOf(appFile) == 0) {
      problems.add('$kBundleAppFileName пустой (0 байт) — файл не дописался');
    }
  }

  final assetsDir = Directory(
    '${dataDir.path}${Platform.pathSeparator}$kBundleAssetsDirName',
  );
  if (!assetsDir.existsSync()) {
    problems.add(
      'нет каталога $kBundleAssetsDirName — ассеты не распаковались',
    );
    return BundleCheck(fatal: true, problems: problems, report: report);
  }

  int count = 0;
  int bytes = 0;
  try {
    for (final entity in assetsDir.listSync(recursive: true)) {
      if (entity is! File) continue;
      count++;
      bytes += _sizeOf(entity);
    }
  } catch (error) {
    problems.add('каталог ассетов не читается: $error');
  }

  report.add('bundle: $kBundleAssetsDirName — файлов: $count, всего: $bytes байт');

  // Нулевой ассет-каталог или нулевые файлы — типичный след распаковки
  // поверх работающей/синхронизируемой копии бандла.
  if (count == 0) {
    problems.add('каталог $kBundleAssetsDirName пуст');
    return BundleCheck(fatal: true, problems: problems, report: report);
  }
  if (bytes == 0) {
    problems.add('все файлы ассетов нулевого размера');
    return BundleCheck(fatal: true, problems: problems, report: report);
  }
  if (bytes < kBundleMinAssetsBytes) {
    problems.add(
      'каталог $kBundleAssetsDirName подозрительно мал: $bytes байт '
      '(меньше $kBundleMinAssetsBytes) — часть файлов не записалась',
    );
  }

  return BundleCheck(fatal: false, problems: problems, report: report);
}

int _sizeOf(File file) {
  try {
    return file.lengthSync();
  } catch (_) {
    return 0;
  }
}

String _sizeOrError(File file) {
  try {
    return file.lengthSync().toString();
  } catch (_) {
    return '?';
  }
}
