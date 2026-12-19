import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mwttt/apk_installer.dart';

/// Проверка запуска установки APK.
///
/// На Android установка не может быть тихой: системный установщик сам
/// попросит разрешение на источник. Здесь проверяется только то, что
/// файл доходит до нативного вызова, а его отсутствие или отказ
/// системы не роняют приложение.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('mwttt-apk'));
  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  group('проверка файла перед установкой', () {
    test('несуществующий файл — понятное сообщение', () async {
      final result = await installApk(
        '${temp.path}${Platform.pathSeparator}gone.apk',
        handler: (_) async => throw StateError('не должен вызываться'),
      );

      // Хук-заглушка не вызывается: файл проверен раньше.
      expect(result.ok, isFalse);
      expect(result.message, contains('не найден'));
    });

    test('пустой файл не отдаётся установщику', () async {
      final file = File(
        '${temp.path}${Platform.pathSeparator}empty.apk',
      )..writeAsStringSync('');

      var called = false;
      final result = await installApk(
        file.path,
        handler: (_) async {
          called = true;
          return const InstallResult(ok: true);
        },
      );

      expect(called, isFalse, reason: 'пустой APK не отправляем системе');
      expect(result.ok, isFalse);
      expect(result.message, contains('пустой'));
    });

    test('непустый файл доходит до обработчика', () async {
      final file = File(
        '${temp.path}${Platform.pathSeparator}app.apk',
      )..writeAsStringSync('x' * 1024);

      String? seen;
      final result = await installApk(
        file.path,
        handler: (path) async {
          seen = path;
          return const InstallResult(ok: true);
        },
      );

      expect(result.ok, isTrue);
      expect(seen, file.path);
    });

    test('исключение обработчика не пробрасывается наружу', () async {
      final file = File(
        '${temp.path}${Platform.pathSeparator}app.apk',
      )..writeAsStringSync('x' * 16);

      final result = await installApk(
        file.path,
        handler: (_) => throw PlatformException(code: 'denied'),
      );

      expect(result.ok, isFalse);
      expect(result.message, contains('установщик'));
    });
  });

  group('реальный MethodChannel', () {
    test('отказ системы превращается в сообщение', () async {
      final file = File(
        '${temp.path}${Platform.pathSeparator}app.apk',
      )..writeAsStringSync('x' * 32);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(kInstallerChannel, (call) async {
        expect(call.method, 'installApk');
        final args = call.arguments as Map<Object?, Object?>;
        expect(args['path'], file.path);
        expect(args['mimeType'], kApkMimeType);
        return false;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(kInstallerChannel, null);
      });

      final result = await installApk(file.path);

      expect(result.ok, isFalse);
      expect(result.message, contains('система'));
    });

    test('отсутствие нативной реализации — не падение', () async {
      final file = File(
        '${temp.path}${Platform.pathSeparator}app.apk',
      )..writeAsStringSync('x' * 32);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(kInstallerChannel, (call) async {
        throw MissingPluginException();
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(kInstallerChannel, null);
      });

      final result = await installApk(file.path);

      expect(result.ok, isFalse);
      expect(result.message, contains('Android'));
    });
  });

  test('MIME-тип APK соответствует системному установщику', () {
    expect(kApkMimeType, 'application/vnd.android.package-archive');
  });

  test('путь скачанного файла содержит имя и каталог', () {
    final path = apkDownloadPath('/data/user/0/mwttt/cache', 'mwttt-android.apk');
    expect(path, endsWith('mwttt-android.apk'));
    expect(path, contains('/data/user/0/mwttt/cache'));
  });

  test('имя файла по умолчанию фиксировано', () {
    expect(kApkFileName, 'mwttt-update.apk');
    expect(apkDownloadPath('/cache'), endsWith(kApkFileName));
  });

  group('каталог для файла обновления', () {
    // На десктопе путь берётся из path_provider. В unit-тестах плагин
    // не инициализирован, поэтому мокируем его нативный канал: для
    // Windows/Linux getDownloadsDirectory/getTemporaryDirectory ходят в
    // канал plugins.flutter.io/path_provider.
    test('десктоп получает непустой каталог, а не null (регресс 0.6.7)', () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      // channel 'path_provider' (MethodChannel в path_provider_android и
      // в десктоп-реализации): методы getDownloadsDirectory /
      // getTemporaryDirectory. Отдаём фиксированный путь на оба.
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => '${temp.path}${Platform.pathSeparator}dl',
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        ),
      );

      final previous = debugDefaultTargetPlatformOverride;
      try {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        final dir = await apkCacheDirectory();
        // Ключевое: не null. Раньше десктоп отсёквдался и получал null.
        expect(dir, isNotNull);
      } finally {
        debugDefaultTargetPlatformOverride = previous;
      }
    });
  });
}
