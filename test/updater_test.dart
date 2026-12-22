import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mwttt/updater.dart';

void main() {
  group('разбор тега релиза', () {
    test('префикс v отбрасывается', () {
      expect(versionFromTag('v0.4.0'), '0.4.0');
      expect(versionFromTag('V1.2.3'), '1.2.3');
    });

    test('тег без префикса остаётся версией', () {
      expect(versionFromTag('0.4.0'), '0.4.0');
    });

    test('buildsuffix +9 не мешает', () {
      expect(versionFromTag('v0.4.0+9'), '0.4.0+9');
    });

    test('пустое и не-версионное значение — null', () {
      expect(versionFromTag(null), isNull);
      expect(versionFromTag(''), isNull);
      expect(versionFromTag('   '), isNull);
      expect(versionFromTag('v'), isNull);
      // Тег не по шаблону версии версией не считается.
      expect(versionFromTag('release-2'), isNull);
      expect(versionFromTag('beta'), isNull);
    });
  });

  group('сравнение версий', () {
    test('старшая версия больше младшей', () {
      expect(compareVersions('0.4.0', '0.3.1'), greaterThan(0));
      expect(compareVersions('1.0.0', '0.9.9'), greaterThan(0));
      expect(compareVersions('0.3.1', '0.4.0'), lessThan(0));
    });

    test('отсутствие частей приравнивается к нулю', () {
      expect(compareVersions('1.0', '1.0.0'), 0);
      expect(compareVersions('1', '1.0.0'), 0);
      expect(compareVersions('v1.2', '1.2.0'), 0);
    });

    test('сравнение учитывает каждую позицию', () {
      expect(compareVersions('0.4.1', '0.4.0'), greaterThan(0));
      expect(compareVersions('0.4.0', '0.4.0'), 0);
    });
  });

  group('наличие обновления', () {
    test('релиз новее текущей версии — обновление есть', () {
      expect(
        isUpdateAvailable(latestTag: 'v0.5.0', currentVersion: '0.4.0'),
        isTrue,
      );
    });

    test('текущая или более старая версия — обновления нет', () {
      expect(
        isUpdateAvailable(latestTag: 'v0.4.0', currentVersion: '0.4.0'),
        isFalse,
      );
      expect(
        isUpdateAvailable(latestTag: 'v0.3.0', currentVersion: '0.4.0'),
        isFalse,
      );
    });

    test('нераспознанный тег не считается обновлением', () {
      expect(
        isUpdateAvailable(latestTag: null, currentVersion: '0.4.0'),
        isFalse,
      );
      expect(
        isUpdateAvailable(latestTag: 'beta', currentVersion: '0.4.0'),
        isFalse,
      );
    });
  });

  group('проверка ссылки перед запуском', () {
    test('https-ссылка на релизы проекта разрешена', () {
      expect(
        isSafeReleaseUrl('https://github.com/mwar-ru/mwTTT/releases/tag/v0.5.0'),
        isTrue,
      );
    });

    test('чужой домен, http и мусорные строки запрещены', () {
      // Ссылка уходит в системный лаунчер, поэтому чужие адреса отсекаются.
      expect(isSafeReleaseUrl('https://evil.example.com/r'), isFalse);
      expect(isSafeReleaseUrl('http://github.com/mwar-ru/mwTTT/releases'), isFalse);
      expect(isSafeReleaseUrl('https://github.com/other/repo/releases'), isFalse);
      expect(isSafeReleaseUrl('cmd /c del /q'), isFalse);
      expect(isSafeReleaseUrl('file:///C:/Windows'), isFalse);
      expect(isSafeReleaseUrl(''), isFalse);
    });

    test('openReleaseUrl не зовёт лаунчер для непроверенной ссылки', () async {
      var called = false;
      final ok = await openReleaseUrl(
        'https://evil.example.com/r',
        launcher: (_) async {
          called = true;
          return true;
        },
      );

      expect(ok, isFalse);
      expect(called, isFalse, reason: 'непроверенная ссылка не должна открываться');
    });

    test('openReleaseUrl отдаёт результат лаунчера', () async {
      final ok = await openReleaseUrl(
        'https://github.com/mwar-ru/mwTTT/releases',
        launcher: (_) async => true,
      );
      expect(ok, isTrue);
    });

    test('падение лаунчера не пробрасывается наружу', () async {
      final ok = await openReleaseUrl(
        'https://github.com/mwar-ru/mwTTT/releases',
        launcher: (_) => throw const FormatException('нет браузера'),
      );
      expect(ok, isFalse);
    });
  });

  group('конфигурация', () {
    test('kAppVersion совпадает с pubspec.yaml', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final match = RegExp(
        r'^version:\s*(\d+\.\d+\.\d+)\+',
        multiLine: true,
      ).firstMatch(pubspec);

      expect(match, isNotNull, reason: 'в pubspec.yaml нет версии вида 0.0.0+N');
      expect(
        match!.group(1),
        kAppVersion,
        reason: 'kAppVersion в lib/updater.dart расходится с pubspec.yaml',
      );
    });
    test('проверка обновлений включена на всех платформах', () {
      // Обновление есть на каждой платформе с релизами — гейт по платформе
      // больше не нужен, кроме веба.
      for (final platform in TargetPlatform.values) {
        final previous = debugDefaultTargetPlatformOverride;
        try {
          debugDefaultTargetPlatformOverride = platform;
          expect(kSupportsUpdateCheck, isTrue, reason: '$platform');
        } finally {
          debugDefaultTargetPlatformOverride = previous;
        }
      }
    });

    test('артефакт релиза соответствует платформе', () {
      expect(
        updateAssetForPlatform(TargetPlatform.windows),
        'mwttt-windows.zip',
      );
      expect(updateAssetForPlatform(TargetPlatform.android), 'mwttt-android.apk');
      expect(updateAssetForPlatform(TargetPlatform.linux), 'mwttt-linux.tar.gz');
      expect(updateAssetForPlatform(TargetPlatform.fuchsia), isNull);
    });

    test('API-адрес указывает на релизы проекта', () {
      expect(
        kLatestReleaseUri.toString(),
        'https://api.github.com/repos/mwar-ru/mwTTT/releases/latest',
      );
    });

    test('список релизов доступен для выбора самого свежего', () {
      // Лог 0.7.4: /releases/latest отдаёт v0.7.4, хотя v0.7.5 существует —
      // флаг latest=true не переключается на незадолго созданный тег.
      // Поэтому выбор идёт по /releases со списком всех тегов.
      expect(
        kReleasesListUri.toString(),
        'https://api.github.com/repos/mwar-ru/mwTTT/releases',
      );
    });
  });

  group('выбор самого свежего релиза из списка', () {
    /// Упрощённое представление ответа GitHub: нужен только tag_name и
    /// флаги draft/prerelease.
    Map<String, dynamic> release(
      String tag, {
      bool draft = false,
      bool prerelease = false,
    }) {
      return <String, dynamic>{
        'tag_name': tag,
        'draft': draft,
        'prerelease': prerelease,
      };
    }

    test('сценарий из лога 0.7.4: список содержит v0.7.4 и v0.7.5', () {
      // GitHub вернул v0.7.4 как latest, хотя v0.7.5 существует.
      // Выбор должен пасть на v0.7.5 как максимум по semver.
      final releases = <dynamic>[
        release('v0.7.4'),
        release('v0.7.5'),
      ];

      final index = pickNewestReleaseIndex(releases);
      expect(index, isNotNull, reason: 'v0.7.5 новее v0.7.4 и должен победить');
      expect(versionFromTag(releases[index!]['tag_name'] as String), '0.7.5');
    });

    test('порядок элементов в списке не влияет на результат', () {
      // GitHub отдаёт список в порядке создания (новые первыми),
      // но функция обязана выбирать максимум, а не первый элемент.
      final olderFirst = <dynamic>[release('v0.7.4'), release('v0.7.5')];
      final newerFirst = <dynamic>[release('v0.7.5'), release('v0.7.4')];

      expect(pickNewestReleaseIndex(olderFirst), 1);
      expect(pickNewestReleaseIndex(newerFirst), 0);
    });

    test('draft и prerelease пропускаются', () {
      final releases = <dynamic>[
        release('v0.7.5'),
        release('v0.8.0-beta', prerelease: true),
        release('v0.9.0', draft: true),
      ];

      // v0.8.0 и v0.9.0 новее, но это prerelease/draft — их берём мимо.
      expect(pickNewestReleaseIndex(releases), 0);
      expect(versionFromTag(releases[0]['tag_name'] as String), '0.7.5');
    });

    test('теги, не похожие на версию, игнорируются', () {
      final releases = <dynamic>[
        release('nightly'),
        release('release-2'),
        release('v0.7.5'),
      ];

      expect(pickNewestReleaseIndex(releases), 2);
    });

    test('null и пустой список — null', () {
      expect(pickNewestReleaseIndex(null), isNull);
      expect(pickNewestReleaseIndex(<dynamic>[]), isNull);
      expect(pickNewestReleaseIndex(<dynamic>[release('beta')]), isNull);
    });

    test('минорный разряд важнее патча', () {
      final releases = <dynamic>[release('v0.7.9'), release('v0.8.1')];
      expect(pickNewestReleaseIndex(releases), 1);
    });

    test('build-суффикс не мешает сравнению', () {
      final releases = <dynamic>[release('v0.7.5+31'), release('v0.7.4+30')];
      expect(pickNewestReleaseIndex(releases), 0);
    });
  });

  group('диагностика GithubUpdateChecker.lastError', () {
    // MockClient подменяет сеть: проверяем, что при неудаче lastError
    // заполняется конкретной причиной, а не остаётся null (тогда UI показал
    // бы общее «GitHub недоступен» вместо «лимит API»/«нет сети»).
    test('403 даёт причину про лимит API, а не null', () async {
      // 403 GitHub отдаёт при превышении лимита API без токена.
      final c = GithubUpdateChecker(
        client: MockClient((request) async {
          return http.Response('{}', 403);
        }),
      );
      final release = await c.check();
      expect(release, isNull);
      expect(c.lastError, contains('403'));
    });

    test('пустой список релизов даёт причину, а не null', () async {
      final c = GithubUpdateChecker(
        client: MockClient((request) async {
          return http.Response('[]', 200);
        }),
      );
      final release = await c.check();
      expect(release, isNull);
      expect(c.lastError, isNotNull);
      expect(c.lastError, isNot(contains('неизвестная')));
    });

    test('ошибка сети даёт причину про сеть', () async {
      final c = GithubUpdateChecker(
        client: MockClient((request) async {
          throw http.ClientException('нет сети');
        }),
      );
      final release = await c.check();
      expect(release, isNull);
      expect(c.lastError, contains('сеть'));
    });
  });
}
