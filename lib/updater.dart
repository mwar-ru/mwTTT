/// Проверка обновлений через GitHub Releases.
///
/// Логика сравнения версий вынесена в чистые функции ([versionFromTag],
/// [compareVersions], [isUpdateAvailable]), поэтому она покрыта юнит-тестами
/// и не требует сети. Сетевая часть ([GithubUpdateChecker]) отдаёт null при
/// любой ошибке: офлайн или лимит API не должен мешать игре.
///
/// Проверка работает на всех платформах с релизами (Windows, Linux, Android):
/// на каждой из них обновление приходит только с GitHub — ни Play Store, ни
/// дистрибутивных репозиториев у проекта нет.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart' as ul;

/// Репозиторий проекта: из него берутся релизы.
const String kRepoOwner = 'mwar-ru';
const String kRepoName = 'mwTTT';

/// Версия приложения, с которой сравниваются релизы.
///
/// Flutter не отдаёт версию из pubspec в рантайме, поэтому она дублируется
/// здесь; тест сверяет её с pubspec.yaml и падает при расхождении.
const String kAppVersion = '0.6.0';

/// API-адрес последнего релиза репозитория.
final Uri kLatestReleaseUri = Uri.parse(
  'https://api.github.com/repos/$kRepoOwner/$kRepoName/releases/latest',
);

/// Проверять обновления на всех платформах, кроме веба.
///
/// Раньше проверка была только на Windows — на Android и Linux обновление
/// тоже есть, просто скачивается вручную со страницы релиза.
bool get kSupportsUpdateCheck => !kIsWeb;

/// Имя артефакта релиза для текущей платформы (null — неизвестная).
///
/// Нужен только чтобы подсказать пользователю, какой файл качать.
String? updateAssetForPlatform(TargetPlatform platform) {
  switch (platform) {
    case TargetPlatform.windows:
      return 'mwttt-windows.zip';
    case TargetPlatform.android:
      return 'mwttt-android.apk';
    case TargetPlatform.linux:
      return 'mwttt-linux.tar.gz';
    default:
      return null;
  }
}

/// Информация о релизе с GitHub.
class ReleaseInfo {
  const ReleaseInfo({
    required this.tagName,
    required this.url,
    this.version,
  });

  /// Тег релиза, например 'v0.5.0'.
  final String tagName;

  /// Страница релиза в браузере.
  final String url;

  /// Версия без префикса 'v'.
  final String? version;
}

/// Версия из тега релиза: 'v0.5.0' -> '0.5.0'.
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
  // Buildsuffix '+10' в сравнении не участвует.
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

/// Разрешённые хосты ссылок на релизы.
const Set<String> kAllowedReleaseHosts = <String>{
  'github.com',
  'www.github.com',
};

/// Проверка ссылки перед её передачей в системный лаунчер.
///
/// Обязательна: строка из API уходит в запуск внешнего процесса, поэтому
/// принимаются только https-ссылки на домены GitHub.
bool isSafeReleaseUrl(String url) {
  Uri? uri;
  try {
    uri = Uri.parse(url);
  } catch (_) {
    return false;
  }
  if (uri.scheme != 'https') return false;
  final host = uri.host.toLowerCase();
  if (!kAllowedReleaseHosts.contains(host)) return false;
  // Путь обязан вести к релизам проекта — чужой https не открываем.
  return uri.path.startsWith('/$kRepoOwner/$kRepoName');
}

/// Функция открытия ссылки: по умолчанию — url_launcher.
typedef ReleaseUrlLauncher = Future<bool> Function(Uri uri);

Future<bool> _defaultLauncher(Uri uri) async {
  try {
    return await ul.launchUrl(
      uri,
      mode: ul.LaunchMode.externalApplication,
    );
  } catch (_) {
    return false;
  }
}

/// Открыть страницу релиза в браузере по умолчанию.
///
/// Ссылка проходит [isSafeReleaseUrl]; при отказе лаунчера (нет браузера,
/// платформа без реализации) возвращается false — игра не падает.
Future<bool> openReleaseUrl(
  String url, {
  ReleaseUrlLauncher? launcher,
}) async {
  if (!isSafeReleaseUrl(url)) return false;
  final uri = Uri.parse(url);
  try {
    return await (launcher ?? _defaultLauncher)(uri);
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
    http.Response? response;
    try {
      response = await _client.get(
        kLatestReleaseUri,
        headers: const <String, String>{
          'Accept': 'application/vnd.github+json',
          // GitHub требует User-Agent и без него отдаёт 403.
          'User-Agent': 'mwTTT-app',
        },
      ).whenComplete(() {});
    } catch (_) {
      // Сети может не быть вовсе — молча возвращаемся к игре.
      return null;
    }

    if (response.statusCode != 200) return null;

    final decoded = jsonDecode(response.body);
    if (decoded is! Map) return null;

    final tag = decoded['tag_name'];
    if (tag is! String) return null;

    final htmlUrl = decoded['html_url'];
    final url = htmlUrl is String ? htmlUrl : releasePageUrl;
    // Ссылку из ответа API всё равно проверяем перед показом.
    if (!isSafeReleaseUrl(url)) return null;

    return ReleaseInfo(
      tagName: tag,
      url: url,
      version: versionFromTag(tag),
    );
  }
}

/// Страница всех релизов проекта — запасной вариант, если в ответе API
/// не оказалось html_url.
final String releasePageUrl =
    'https://github.com/$kRepoOwner/$kRepoName/releases';

/// [UpdateChecker] для тестов: всегда отдаёт заготовленный релиз.
class FakeUpdateChecker implements UpdateChecker {
  FakeUpdateChecker([this.release]);

  ReleaseInfo? release;

  @override
  Future<ReleaseInfo?> check() async => release;
}
