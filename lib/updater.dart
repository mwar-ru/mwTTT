/// Проверка обновлений через GitHub Releases.
///
/// Логика сравнения версий вынесена в чистые функции ([versionFromTag],
/// [compareVersions], [isUpdateAvailable]), поэтому она покрыта юнит-тестами
/// и не требует сети. Сетевая часть ([GithubUpdateChecker]) отдаёт null при
/// любой ошибке: офлайн или лимит API не должен мешать игре.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Репозиторий проекта: из него берутся релизы.
const String kRepoOwner = 'mwar-ru';
const String kRepoName = 'mwTTT';

/// Версия приложения, с которой сравниваются релизы.
///
/// Flutter не отдаёт версию из pubspec в рантайме, поэтому она дублируется
/// здесь; тест сверяет её с pubspec.yaml и падает при расхождении.
const String kAppVersion = '0.4.0';

/// API-адрес последнего релиза репозитория.
final Uri kLatestReleaseUri = Uri.parse(
  'https://api.github.com/repos/$kRepoOwner/$kRepoName/releases/latest',
);

/// Проверять обновления только на Windows: там нет ни Play Store, ни
/// дистрибутивных репозиториев, поэтому обновление единственно через релиз.
bool get kSupportsUpdateCheck =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

/// Информация о релизе с GitHub.
class ReleaseInfo {
  const ReleaseInfo({
    required this.tagName,
    required this.url,
    this.version,
  });

  /// Тег релиза, например 'v0.4.0'.
  final String tagName;

  /// Страница релиза в браузере.
  final String url;

  /// Версия без префикса 'v'.
  final String? version;
}

/// Версия из тега релиза: 'v0.4.0' -> '0.4.0'.
///
/// Возвращает null, если тег не похож на версию.
String? versionFromTag(String? tag) {
  if (tag == null) return null;
  final trimmed = tag.trim();
  if (trimmed.isEmpty) return null;

  final stripped =
      trimmed.startsWith('v') || trimmed.startsWith('V')
          ? trimmed.substring(1)
          : trimmed;
  if (stripped.isEmpty) return null;

  // Тег вида 'release-2' версией не считается.
  if (!RegExp(r'^\d').hasMatch(stripped)) return null;
  return stripped;
}

/// Числовые части MAJOR.MINOR.PATCH; отсутствующие считаются нулём.
List<int> _versionParts(String version) {
  final cleaned = versionFromTag(version) ?? version;
  // Buildsuffix '+9' в сравнении не участвует.
  final core = cleaned.split('+').first;
  final numbers = core
      .split('.')
      .map((part) => int.tryParse(part.trim()) ?? 0)
      .toList();

  int at(int index) => index < numbers.length ? numbers[index] : 0;
  return <int>[at(0), at(1), at(2)];
}

/// Сравнение версий: отрицательное, если [a] старее [b].
int compareVersions(String a, String b) {
  final left = _versionParts(a);
  final right = _versionParts(b);
  for (var i = 0; i < left.length; i++) {
    final cmp = left[i].compareTo(right[i]);
    if (cmp != 0) return cmp;
  }
  return 0;
}

/// Есть ли в релизе версия новее текущей.
bool isUpdateAvailable({
  required String? latestTag,
  required String currentVersion,
}) {
  final latest = versionFromTag(latestTag);
  if (latest == null) return false;
  return compareVersions(latest, currentVersion) > 0;
}

/// Аргументы cmd для открытия ссылки в браузере по умолчанию.
///
/// Отдельно от вызова Process, чтобы формат командной строки проверялся
/// тестом без реального запуска.
List<String> openUrlArguments(String url) => <String>['/c', 'start', '', url];

/// Открыть страницу релиза в браузере (только Windows).
Future<bool> openReleaseUrl(String url) async {
  if (!Platform.isWindows) return false;
  try {
    final process = await Process.start('cmd', openUrlArguments(url));
    // Без вычитки потоков процесс может зависнуть на полном буфере.
    await process.stdout.drain<void>();
    await process.stderr.drain<void>();
    return (await process.exitCode) == 0;
  } catch (_) {
    return false;
  }
}

/// Абстракция проверки обновлений: в тестах подставляется заглушка.
abstract class UpdateChecker {
  /// Последний релиз или null, если проверить не удалось.
  Future<ReleaseInfo?> check();
}

/// [UpdateChecker] поверх GitHub Releases API.
class GithubUpdateChecker implements UpdateChecker {
  GithubUpdateChecker({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  @override
  Future<ReleaseInfo?> check() async {
    try {
      final response = await _client.get(
        kLatestReleaseUri,
        headers: const <String, String>{'Accept': 'application/vnd.github+json'},
      );
      if (response.statusCode != 200) return null;

      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return null;

      final tag = decoded['tag_name'];
      if (tag is! String) return null;

      final htmlUrl = decoded['html_url'];
      return ReleaseInfo(
        tagName: tag,
        url: htmlUrl is String
            ? htmlUrl
            : 'https://github.com/$kRepoOwner/$kRepoName/releases',
        version: versionFromTag(tag),
      );
    } catch (_) {
      // Сети может не быть вовсе — молча возвращаемся к игре.
      return null;
    }
  }
}

/// [UpdateChecker] для тестов: всегда отдаёт заготовленный релиз.
class FakeUpdateChecker implements UpdateChecker {
  FakeUpdateChecker([this.release]);

  ReleaseInfo? release;

  @override
  Future<ReleaseInfo?> check() async => release;
}
