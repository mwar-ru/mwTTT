import 'dart:io' show File, SocketException;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:mwttt/updater.dart';

const String _releaseListJson =
    '[{"tag_name":"v0.7.12","html_url":"https://github.com/mwar-ru/mwTTT/releases/tag/v0.7.12","assets":[]}]';

void main() {
  test('kAppVersion совпадает с pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(r'^version:\s*(\S+)', multiLine: true).firstMatch(pubspec);
    expect(match, isNotNull, reason: 'строка version не найдена в pubspec.yaml');
    final pubspecVersion = match!.group(1)!.split('+').first;
    expect(kAppVersion, pubspecVersion);
  });

  test('403 gives reason', () async {
    var calls = 0;
    final c = GithubUpdateChecker(
      client: MockClient((r) async {
        calls++;
        return http.Response('{}', 403);
      }),
      retryDelay: Duration.zero,
    );
    expect(await c.check(), isNull);
    expect(c.lastError, contains('403'));
    // HTTP-коды не лечатся повторным запросом: retry только при сетевых
    // ошибках, иначе проверка удваивает расход лимита API.
    expect(calls, 2); // /releases + /latest
  });

  test('DNS ошибка на первом запросе — повтор даёт релиз', () async {
    var calls = 0;
    final c = GithubUpdateChecker(
      client: MockClient((r) async {
        calls++;
        if (calls == 1) {
          throw SocketException('no address associated with hostname');
        }
        return http.Response(_releaseListJson, 200);
      }),
      retryDelay: Duration.zero,
    );
    final info = await c.check();
    expect(info?.tagName, 'v0.7.12');
    expect(c.lastError, isNull);
  });

  test('постоянная DNS ошибка — нейтральная причина, не технический текст', () async {
    final c = GithubUpdateChecker(
      client: MockClient((r) async {
        throw SocketException('no address associated with hostname');
      }),
      retryDelay: Duration.zero,
    );
    expect(await c.check(), isNull);
    expect(c.lastError, 'нет сети (DNS недоступен)');
  });
}
