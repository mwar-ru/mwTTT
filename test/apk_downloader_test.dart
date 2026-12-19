import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mwttt/apk_downloader.dart';

/// Проверка безопасности ссылки и прогресса скачивания.
///
/// URL артефакта приходит из ответа GitHub API, поэтому проверка доменов
/// обязательна: по ней идёт HTTP-запрос с записью файла на диск.
void main() {
  group('проверка ссылки на артефакт', () {
    test('ссылка на файл релиза принята', () {
      expect(
        isSafeDownloadUrl(
          'https://github.com/mwar-ru/mwTTT/releases/download/v0.6.5/'
          'mwttt-android.apk',
        ),
        isTrue,
      );
    });

    test('ссылка на CDN GitHub принята', () {
      expect(
        isSafeDownloadUrl(
          'https://objects.githubusercontent.com/gh/mwar-ru/mwTTT/'
          'releases/download/v0.6.5/mwttt-android.apk',
        ),
        isTrue,
      );
    });

    test('чужой домен, http и мусорные строки запрещены', () {
      expect(isSafeDownloadUrl('https://evil.example.com/x.apk'), isFalse);
      expect(
        isSafeDownloadUrl(
          'http://github.com/mwar-ru/mwTTT/releases/download/v1/a.apk',
        ),
        isFalse,
        reason: 'не https — не принимаем',
      );
      // Файл на github.com, но не релиз проекта: домен сам по себе не
      // гарантия, путь обязан вести к нашему репозиторию.
      expect(
        isSafeDownloadUrl('https://github.com/other/repo/releases/download/v1/a.apk'),
        isFalse,
      );
      expect(
        isSafeDownloadUrl('https://objects.githubusercontent.com/other/repo/'
            'releases/download/v1/a.apk'),
        isFalse,
        reason: 'CDN тоже обязан указывать на наш репозиторий',
      );
      expect(isSafeDownloadUrl('file:///C:/Windows/x.apk'), isFalse);
      expect(isSafeDownloadUrl(''), isFalse);
      expect(isSafeDownloadUrl('cmd /c del /q'), isFalse);
    });

    test('страница релиза не считается ссылкой на файл', () {
      // На страницу открываем браузер (isSafeReleaseUrl), а не качаем.
      expect(
        isSafeDownloadUrl('https://github.com/mwar-ru/mwTTT/releases'),
        isFalse,
      );
    });
  });

  group('прогресс скачивания', () {
    test('доля и процент считаются от общего размера', () {
      const progress = DownloadProgress(received: 50, total: 200);
      expect(progress.fraction, 0.25);
      expect(progress.percent, 25);
      expect(progress.describe(), contains('25%'));
    });

    test('без Content-Length процент неизвестен', () {
      const progress = DownloadProgress(received: 1024);
      expect(progress.fraction, isNull);
      expect(progress.percent, isNull);
      expect(progress.describe(), isNotEmpty);
    });

    test('доля не выходит за пределы 0..1', () {
      // сервер прислал меньше, чем заявил в Content-Length
      const progress = DownloadProgress(received: 500, total: 100);
      expect(progress.fraction, 1.0);
    });

    test('ошибка отображается в строке', () {
      const progress = DownloadProgress(error: 'сервер ответил 403');
      expect(progress.describe(), contains('403'));
    });
  });

  group('скачивание', () {
    late Directory temp;

    setUp(() => temp = Directory.systemTemp.createTempSync('mwttt-dl'));
    tearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    test('небезопасная ссылка не приводит к запросу', () async {
      var requests = 0;
      final client = _FakeClient((_) {
        requests++;
        return http.StreamedResponse(
          Stream<List<int>>.value(<int>[]),
          200,
        );
      });
      final downloader = ApkDownloader(client: client);

      final progress = <DownloadProgress>[];
      final path = await downloader.download(
        url: 'https://evil.example.com/a.apk',
        destination: '${temp.path}${Platform.pathSeparator}a.apk',
        onProgress: progress.add,
      );

      expect(path, isNull);
      expect(requests, 0, reason: 'запрос к чужому хосту не делается');
      expect(progress.last.error, isNotNull);
    });

    test('код ошибки сервера — неудача без файла', () async {
      final client = _FakeClient(
        (_) => http.StreamedResponse(
          Stream<List<int>>.value(<int>[6, 5]),
          403,
        ),
      );
      final downloader = ApkDownloader(client: client);
      final destination = '${temp.path}${Platform.pathSeparator}a.apk';

      final path = await downloader.download(
        url:
            'https://github.com/mwar-ru/mwTTT/releases/download/v1/a.apk',
        destination: destination,
        onProgress: (_) {},
      );

      expect(path, isNull);
      expect(File(destination).existsSync(), isFalse);
    });

    test('пустой ответ — неудача', () async {
      final client = _FakeClient(
        (_) => http.StreamedResponse(Stream<List<int>>.value(<int>[]), 200),
      );
      final downloader = ApkDownloader(client: client);

      final path = await downloader.download(
        url:
            'https://github.com/mwar-ru/mwTTT/releases/download/v1/a.apk',
        destination: '${temp.path}${Platform.pathSeparator}empty.apk',
        onProgress: (_) {},
      );

      expect(path, isNull);
    });
  });
}

/// Минимальный http.Client поверх готовых ответов.
class _FakeClient extends http.BaseClient {
  _FakeClient(this._handler);

  final http.StreamedResponse Function(http.BaseRequest request) _handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      _handler(request);
}
