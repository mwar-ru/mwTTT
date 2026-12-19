import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mwttt/bundle_check.dart';

/// Проверка бандла рядом с EXE.
///
/// Кейс: новый бандл распаковывали в папку со старой версией, файлы не
/// перезаписывались и окно оставалось пустым без единой подсказки.
void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('mwttt-bundle');
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  /// Создать структуру Flutter-бандла:
  /// data/app.so + data/icudtl.dat + data/flutter_assets/.
  void makeBundle({
    String name = 'bundle',
    bool withIcu = true,
    bool withAssets = true,
    bool withApp = true,
    int assetBytes = 8192,
    int icuBytes = 128,
    int appBytes = 4096,
  }) {
    final root = Directory('${temp.path}${Platform.pathSeparator}$name');
    final data = Directory(
      '${root.path}${Platform.pathSeparator}$kBundleDataDirName',
    );
    data.createSync(recursive: true);
    File(root.path + Platform.pathSeparator + 'mwttt.exe').writeAsStringSync('MZ');

    if (withApp) {
      File(
        '${data.path}${Platform.pathSeparator}$kBundleAppFileName',
      ).writeAsStringSync('a' * appBytes);
    }
    if (withIcu) {
      File(
        '${data.path}${Platform.pathSeparator}$kBundleIcuFileName',
      ).writeAsStringSync('x' * icuBytes);
    }
    if (withAssets) {
      final assets = Directory(
        '${data.path}${Platform.pathSeparator}$kBundleAssetsDirName',
      )..createSync();
      File(
        '${assets.path}${Platform.pathSeparator}AssetManifest.bin',
      ).writeAsStringSync('y' * assetBytes);
    }
  }

  test('полный бандл проходит проверку', () {
    makeBundle();
    final result = checkBundle('${temp.path}${Platform.pathSeparator}bundle');

    expect(result.fatal, isFalse);
    expect(result.problems, isEmpty);
    expect(result.report, isNotEmpty);
  });

  test('отсутствует каталог data — бандл неполный', () {
    final root = Directory('${temp.path}${Platform.pathSeparator}empty');
    root.createSync(recursive: true);
    File(root.path + Platform.pathSeparator + 'mwttt.exe').writeAsStringSync('MZ');

    final result = checkBundle(root.path);

    expect(result.fatal, isTrue);
    expect(result.describe(), contains(kBundleDataDirName));
  });

  test('отсутствуют ассеты — интерфейс был бы пустым', () {
    makeBundle(name: 'no-assets', withAssets: false);
    final result =
        checkBundle('${temp.path}${Platform.pathSeparator}no-assets');

    expect(result.fatal, isTrue);
    expect(result.describe(), contains(kBundleAssetsDirName));
  });

  test('пустой каталог ассетов — тоже фатально', () {
    makeBundle(name: 'zero', assetBytes: 0, icuBytes: 0);
    final result = checkBundle('${temp.path}${Platform.pathSeparator}zero');

    expect(result.fatal, isTrue);
    // Нулевые файлы — типичный след распаковки поверх работающей копии.
    expect(result.problems.join('\n'), contains('0 байт'));
  });

  test('нет icudtl.dat — расхождение зафиксировано', () {
    makeBundle(name: 'no-icu', withIcu: false);
    final result = checkBundle('${temp.path}${Platform.pathSeparator}no-icu');

    expect(result.fatal, isFalse, reason: 'без ICU бандл всё же стартует');
    expect(result.describe(), contains(kBundleIcuFileName));
  });

  test('нет app.so — Dart-код не распаковался', () {
    // Именно этот файл чаще всего не дописывается при распаковке поверх
    // работающей копии: EXE стартует и рисует окно, но интерфейс пуст.
    makeBundle(name: 'no-app', withApp: false);
    final result = checkBundle('${temp.path}${Platform.pathSeparator}no-app');

    expect(result.fatal, isFalse, reason: 'бандл формально стартует');
    expect(result.describe(), contains(kBundleAppFileName));
  });

  test('app.so нулевого размера — файл не дописался', () {
    makeBundle(name: 'zero-app', appBytes: 0);
    final result = checkBundle('${temp.path}${Platform.pathSeparator}zero-app');

    expect(result.problems.join('\n'), contains('$kBundleAppFileName пустой'));
  });

  test('ассеты подозрительно малы — часть файлов не записалась', () {
    makeBundle(name: 'tiny-assets', assetBytes: 512);
    final result =
        checkBundle('${temp.path}${Platform.pathSeparator}tiny-assets');

    expect(result.fatal, isFalse);
    expect(result.describe(), contains('подозрительно мал'));
  });

  test('несуществующий и null каталог не роняют проверку', () {
    expect(checkBundle(null).fatal, isFalse);
    expect(checkBundle('${temp.path}${Platform.pathSeparator}gone').fatal, false);
    expect(checkBundle('').report, isNotEmpty);
  });

  test('в отчёте перечислены файлы рядом с EXE', () {
    makeBundle(name: 'listing');
    final result =
        checkBundle('${temp.path}${Platform.pathSeparator}listing');

    expect(result.report.join('\n'), contains('mwttt.exe'));
  });
}
