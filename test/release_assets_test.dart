import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mwttt/apk_downloader.dart';
import 'package:mwttt/updater.dart';

/// Выбор артефакта и его прямой ссылки в ответе GitHub API.
///
/// Структура ответа проверена по реальному API-ответу релиза: массив
/// assets, у каждого name и browser_download_url.
void main() {
  /// Как GitHub отдаёт артефакты в ответе releases/latest.
  List<dynamic> assets({String tag = 'v0.6.5'}) => <dynamic>[
        <String, dynamic>{
          'name': 'mwttt-android.apk',
          'size': 49257738,
          'browser_download_url':
              'https://github.com/mwar-ru/mwTTT/releases/download/$tag/'
              'mwttt-android.apk',
        },
        <String, dynamic>{
          'name': 'mwttt-linux.tar.gz',
          'size': 9727377,
          'browser_download_url':
              'https://github.com/mwar-ru/mwTTT/releases/download/$tag/'
              'mwttt-linux.tar.gz',
        },
        <String, dynamic>{
          'name': 'mwttt-windows.zip',
          'size': 12056032,
          'browser_download_url':
              'https://github.com/mwar-ru/mwTTT/releases/download/$tag/'
              'mwttt-windows.zip',
        },
      ];

  test('ссылка находится по имени артефакта', () {
    expect(
      assetUrlByName(assets(), 'mwttt-android.apk'),
      'https://github.com/mwar-ru/mwTTT/releases/download/v0.6.5/'
      'mwttt-android.apk',
    );
    expect(
      assetUrlByName(assets(), 'mwttt-windows.zip'),
      contains('mwttt-windows.zip'),
    );
  });

  test('поиск не зависит от порядка массива', () {
    // Спецификация GitHub порядок не гарантирует: артефакт может
    // прийти первым, последним или вовсе отсутствовать.
    final reversed = assets().reversed.toList();
    expect(assetUrlByName(reversed, 'mwttt-android.apk'), isNotNull);
    expect(assetUrlByName(reversed, 'mwttt-linux.tar.gz'), isNotNull);
  });

  test('отсутствующий артефакт даёт null', () {
    expect(assetUrlByName(assets(), 'mwttt-macos.dmg'), isNull);
    expect(assetUrlByName(null, 'mwttt-android.apk'), isNull);
    expect(assetUrlByName(<dynamic>['мусор', 42], 'mwttt-android.apk'), isNull);
  });

  test('артефакт без ссылки считается ненайденным', () {
    expect(
      assetUrlByName(<dynamic>[
        <String, dynamic>{'name': 'mwttt-android.apk'},
      ], 'mwttt-android.apk'),
      isNull,
    );
  });

  test('размер артефакта берётся из API', () {
    expect(assetSizeByName(assets(), 'mwttt-android.apk'), 49257738);
    expect(assetSizeByName(assets(), 'нет-такого'), isNull);
    expect(assetSizeByName(null, 'mwttt-android.apk'), isNull);
  });

  test('ссылка артефакта проходит проверку безопасности', () {
    final url = assetUrlByName(assets(), 'mwttt-android.apk')!;
    expect(isSafeDownloadUrl(url), isTrue);
  });

  test('ReleaseInfo хранит артефакт', () {
    const release = ReleaseInfo(
      tagName: 'v0.6.5',
      url: 'https://github.com/mwar-ru/mwTTT/releases/tag/v0.6.5',
      version: '0.6.5',
      assetUrl: 'https://github.com/x/y/releases/download/v0.6.5/a.apk',
      assetSize: 10,
    );

    expect(release.assetUrl, contains('a.apk'));
    expect(release.assetSize, 10);
    // Поля по-прежнему необязательны: старый код не ломается.
    const old = ReleaseInfo(tagName: 'v1', url: 'https://github.com/x/y');
    expect(old.assetUrl, isNull);
    expect(old.assetSize, isNull);
  });

  test('выбор артефакта зависит от платформы', () {
    final previous = debugDefaultTargetPlatformOverride;
    try {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(
        updateAssetForPlatform(defaultTargetPlatform),
        'mwttt-android.apk',
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(
        updateAssetForPlatform(defaultTargetPlatform),
        'mwttt-windows.zip',
      );
    } finally {
      debugDefaultTargetPlatformOverride = previous;
    }
  });
}
