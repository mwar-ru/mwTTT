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

import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException, HttpException;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart' as ul;

import 'apk_downloader.dart' show isSafeDownloadUrl, kRepoOwner, kRepoName;
import 'logger.dart' show AppLog;

/// Константы репозитория объявлены в lib/apk_downloader.dart (их используют
/// обе проверки ссылок — на страницу релиза и на файл артефакта) и
/// реэкспортируются отсюда, чтобы прежние импорты
/// `package:mwttt/updater.dart` продолжали работать.
///
/// Внутреннему коду этого файла export видимости не даёт — поэтому имена
/// перечислены и в import выше.
export 'apk_downloader.dart' show kRepoOwner, kRepoName;

/// Версия приложения, с которой сравниваются релизы.
///
/// Flutter не отдаёт версию из pubspec в рантайме, поэтому она дублируется
/// здесь; тест сверяет её с pubspec.yaml и падает при расхождении.
const String kAppVersion = '0.7.20';


/// API-адрес последнего релиза репозитория.
///
/// Используется только как запасной вариант: [kReleasesListUri] надёжнее,
/// потому что GitHub помечает `latest=true` одному релизу и это не всегда
/// самый новый тег (см. [pickNewestReleaseIndex]).
final Uri kLatestReleaseUri = Uri.parse(
  'https://api.github.com/repos/$kRepoOwner/$kRepoName/releases/latest',
);

/// API-адрес списка релизов репозитория (без привязки к флагу latest).
///
/// Этот endpoint отдаёт все не draft/pre-release релизы, поэтому по нему мы
/// выбираем действительно самый свежий тег по версии, а не полагаемся на флаг
/// `latest`, который GitHub выставляет одному релизу и не переключает при
/// добавлении более нового тега незадолго до этого.
final Uri kReleasesListUri = Uri.parse(
  'https://api.github.com/repos/$kRepoOwner/$kRepoName/releases',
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
    this.assetUrl,
    this.assetSize,
  });

  /// Тег релиза, например 'v0.5.0'.
  final String tagName;

  /// Страница релиза в браузере.
  final String url;

  /// Версия без префикса 'v'.
  final String? version;

  /// Прямая ссылка на артефакт для текущей платформы (null, если не найден).
  final String? assetUrl;

  /// Размер артефакта в байтах (null, если неизвестен).
  final int? assetSize;
}

/// Ссылка на артефакт релиза по имени файла.
///
/// GitHub отдаёт в ответе API массив assets, у каждого есть
/// browser_download_url — именно он ведёт на файл. Ищем по имени, а не
/// берём первый попавшийся: порядок массива по спецификации не гарантирован.
String? assetUrlByName(List<dynamic>? assets, String name) {
  if (assets == null) return null;
  for (final asset in assets) {
    if (asset is! Map) continue;
    if (asset['name'] != name) continue;
    final url = asset['browser_download_url'];
    if (url is String && url.isNotEmpty) return url;
  }
  return null;
}

/// Размер артефакта релиза по имени файла (байты) или null.
int? assetSizeByName(List<dynamic>? assets, String name) {
  if (assets == null) return null;
  for (final asset in assets) {
    if (asset is! Map) continue;
    if (asset['name'] != name) continue;
    final size = asset['size'];
    return size is int ? size : null;
  }
  return null;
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

/// Индекс самого свежего релиза в ответе GitHub `/releases` или null.
///
/// Почему не `/releases/latest`: GitHub помечает `latest=true` ровно одному
/// релизу и НЕ переключает этот флаг на более новый тег, если два релиза
/// созданы близко по времени (лог 0.7.4: API отдаёт v0.7.4, хотя v0.7.5 уже
/// существует). Поэтому берём весь список и выбираем максимум по semver сами.
///
/// Пропускаются draft- и prerelease-релизы, а также теги, не похожие на
/// версию ([versionFromTag] вернул null). Элементы, не являющиеся Map,
/// игнорируются. Чистая функция — принимает уже декодированный JSON.
int? pickNewestReleaseIndex(List<dynamic>? releases) {
  if (releases == null) return null;
  int? bestIndex;
  String? bestVersion;
  for (var i = 0; i < releases.length; i++) {
    final release = releases[i];
    if (release is! Map) continue;
    // Черновик или пре-релиз — не предлагаем как обновление.
    if (release['draft'] == true) continue;
    if (release['prerelease'] == true) continue;
    final version = versionFromTag(release['tag_name'] as String?);
    if (version == null) continue;
    if (bestVersion == null || compareVersions(version, bestVersion) > 0) {
      bestVersion = version;
      bestIndex = i;
    }
  }
  return bestIndex;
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
  GithubUpdateChecker({
    http.Client? client,
    this.platform,
    this.retryDelay = const Duration(seconds: 2),
  }) : _client = client ?? http.Client();

  final http.Client _client;

  /// Платформа для выбора артефакта; по умолчанию — текущая.
  final TargetPlatform? platform;

  /// Задержка перед повторной попыткой при сетевой ошибке (DNS на Android
  /// при старте ещё может не быть готов). В тестах — Duration.zero.
  final Duration retryDelay;

  /// Причина последней неудачи [check] (403 rate-limit, сеть, не-JSON).
  /// Пустая — ошибки не было. Нужна для диагностики «GitHub недоступен».
  String? lastError;

  @override
  Future<ReleaseInfo?> check() async {
    // Тянем /releases (весь список), а не /releases/latest: GitHub помечает
    // latest=true одному релизу и не переключает флаг на более новый тег,
    // если теги созданы близко по времени (лог 0.7.4: отдаёт v0.7.4 вместо
    // v0.7.5). Из списка сами выбираем максимум по semver через
    // [pickNewestReleaseIndex]. Если /releases недоступен — падаем на /latest.
    // Сбрасываем причину от прошлого вызова: иначе устаревшее «403» покажется
    // даже после успешного запроса.
    lastError = null;
    final release = await _fetchNewest();
    if (release != null) {
      lastError = null;
      return release;
    }
    final fallback = await _fetchLatestFallback();
    if (fallback != null) {
      lastError = null;
      return fallback;
    }
    // Оба пути не отдали релиз: пишем причину в лог и оставляем её для UI.
    // lastError обязан быть заполнен: если данные валидны, но релиз не
    // разобран (пустой список / нет tag_name), в _fetchNewest/_fetchLatestFallback
    // уже записана причина; запасной вариант — здесь.
    if (lastError == null) lastError = 'неизвестная ошибка';
    AppLog.warn('проверка обновлений: GitHub не ответил ($lastError)');
    return null;
  }

  /// Самый свежий релиз из `/releases` или null.
  ///
  /// Если запрос прошёл, но релиз не разобран (пустой список, нет тега,
  /// небезопасный URL) — причина записывается в [lastError], чтобы UI показал
  /// конкретную ошибку, а не общее «GitHub недоступен».
  Future<ReleaseInfo?> _fetchNewest() async {
    final body = await _getJsonBody(kReleasesListUri);
    if (body == null) return null;
    final index = pickNewestReleaseIndex(body);
    if (index == null) {
      lastError = 'в ответе API нет подходящего релиза (пустой список или без тега)';
      return null;
    }
    final info = _releaseInfoFrom(body[index]);
    if (info == null) {
      lastError = 'релиз не разобран: нет tag_name или небезопасная ссылка';
    }
    return info;
  }

  /// Запасной путь через `/releases/latest`, если `/releases` не отдал ответ.
  Future<ReleaseInfo?> _fetchLatestFallback() async {
    final decoded = await _getJsonBody(kLatestReleaseUri);
    if (decoded is! Map) {
      // Ответ был, но не объект — фиксируем причину (не «неизвестно»).
      if (lastError == null) lastError = '/latest не вернул объект релиза';
      return null;
    }
    final info = _releaseInfoFrom(decoded);
    if (info == null) {
      lastError = 'релиз /latest не разобран: нет tag_name или небезопасная ссылка';
    }
    return info;
  }

  /// GET с JSON-заголовками; тело как List или Map либо null при любой ошибке.
  ///
  /// Причину неудачи (403 rate-limit, сеть, не-JSON) записывает в [lastError],
  /// чтобы [check] мог показать пользователю, что именно не так.
  Future<dynamic> _getJsonBody(Uri uri, {bool retried = false}) async {
    http.Response? response;
    try {
      response = await _client.get(
        uri,
        headers: const <String, String>{
          'Accept': 'application/vnd.github+json',
          // GitHub требует User-Agent и без него отдаёт 403.
          'User-Agent': 'mwTTT-app',
        },
      ).whenComplete(() {});
    } catch (error) {
      // Сети может не быть вовсе или соединение оборвалось. На Android при
      // старте DNS ещё может не быть готов («no address associated with
      // hostname») — повторяем один раз через retryDelay: если сеть
      // поднимется, проверка даст «актуальна», а не пугающую ошибку на
      // актуальной версии. Повтор только при сетевых ошибках, не при
      // 403/404/5xx и не-JSON (они не лечатся повторным запросом).
      if (!retried && _isRetryableNetworkError(error)) {
        await Future<void>.delayed(retryDelay);
        return _getJsonBody(uri, retried: true);
      }
      // Запоминаем конкретную причину (тип исключения + человекочитаемый
      // текст), чтобы UI показал пользователю, что именно не так,
      // а не просто «недоступен».
      lastError = _describeNetworkError(error);
      return null;
    }
    if (response.statusCode == 403) {
      // 403 GitHub отдаёт при превышении лимита API (60 запросов/час без
      // токена) — самая частая причина «GitHub недоступен» на Android.
      lastError = 'лимит API GitHub (403, подожди или поставь токен)';
      return null;
    }
    if (response.statusCode == 404) {
      lastError = 'релиз не найден (404)';
      return null;
    }
    if (response.statusCode >= 500) {
      lastError = 'сервер GitHub недоступен (${response.statusCode})';
      return null;
    }
    if (response.statusCode != 200) {
      lastError = 'HTTP ${response.statusCode}';
      return null;
    }
    try {
      return jsonDecode(response.body);
    } catch (_) {
      // Ответ не JSON (прокси, страница ошибки, HTML вместо API).
      lastError = 'ответ не JSON (прокси или страница ошибки)';
      return null;
    }
  }

  /// Повторять ли запрос при такой сетевой ошибке: DNS/сокет/таймаут/TLS
  /// на старте Android часто проходят со второй попытки.
  bool _isRetryableNetworkError(Object error) =>
      error is SocketException ||
      error is TimeoutException ||
      error is HttpException;

  /// Человекочитаемое описание сетевой ошибки по её типу.
  ///
  ///dart:io бросает [SocketException] (нет сети/DNS), [TimeoutException]
  /// (таймаут), [HttpException] (соединение/TLS). Показываем пользователю
  /// понятную причину вместо голого runtimeType.
  String _describeNetworkError(Object error) {
    if (error is SocketException) {
      final message = error.osError?.message ?? error.message;
      // DNS на Android при старте часто не готов: «no address associated
      // with hostname». Пишем нейтрально, без технического английского.
      if (message.contains('no address') || message.contains('hostname')) {
        return 'нет сети (DNS недоступен)';
      }
      return 'нет сети ($message)';
    }
    if (error is TimeoutException) {
      return 'таймаут соединения с GitHub';
    }
    if (error is HttpException) {
      return 'ошибка сети (${error.message})';
    }
    return 'ошибка сети (${error.runtimeType})';
  }

  /// [ReleaseInfo] из одного элемента ответа API или null, если он не годится.
  ReleaseInfo? _releaseInfoFrom(dynamic release) {
    if (release is! Map) return null;
    final tag = release['tag_name'];
    if (tag is! String) return null;

    final htmlUrl = release['html_url'];
    final url = htmlUrl is String ? htmlUrl : releasePageUrl;
    // Ссылку из ответа API всё равно проверяем перед показом.
    if (!isSafeReleaseUrl(url)) return null;

    // Прямая ссылка на артефакт для текущей платформы: без неё «Скачать»
    // открывало браузер, а не само приложение.
    final assets = release['assets'] as List<dynamic>?;
    final assetName = updateAssetForPlatform(platform ?? defaultTargetPlatform);
    var assetUrl = assetName == null ? null : assetUrlByName(assets, assetName);
    // Ссылка на файл уходит в HTTP-запрос: чужой https не принимаем.
    if (assetUrl != null && !isSafeDownloadUrl(assetUrl)) {
      assetUrl = null;
    }

    return ReleaseInfo(
      tagName: tag,
      url: url,
      version: versionFromTag(tag),
      assetUrl: assetUrl,
      assetSize: assetName == null ? null : assetSizeByName(assets, assetName),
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
