/// Скачивание APK из GitHub Releases с прогрессом.
///
/// До этой версии «Скачать» открывало страницу релиза в браузере: файл
/// искал пользователь. Здесь скачивание делает само приложение — кнопка
/// с прогрессом и процентом, после чего файл можно отдать системному
/// установщику (см. apk_installer.dart).
///
/// Безопасность: URL артефакта приходит из ответа GitHub API, поэтому
/// проходит проверку [isSafeDownloadUrl] (https + домен GitHub или его
/// CDN + путь проекта) и не уходит в загрузку без проверки.
library;

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'logger.dart';

/// Репозиторий проекта: из него берутся релизы и артефакты.
///
/// Константы объявлены здесь, а не в updater.dart: их используют обе
/// проверки ссылок (страница релиза и файл артефакта), а взаимный импорт
/// двух модулей ради двух строк — лишняя связность.
const String kRepoOwner = 'mwar-ru';
const String kRepoName = 'mwTTT';

/// Хосты, у которых разрешено брать файлы артефактов.
///
/// GitHub отдаёт ассеты релизов либо с github.com, либо с objects.githubusercontent.com
/// (после редиректа на CDN). Оба домена считаются доверенными.
const Set<String> kAllowedDownloadHosts = <String>{
  'github.com',
  'www.github.com',
  'objects.githubusercontent.com',
  'raw.githubusercontent.com',
};

/// Проверка ссылки на артефакт перед скачиванием.
///
/// Строка приходит из сети и по ней идёт HTTP-запрос с записью файла на
/// диск, поэтому принимаются только https на доменах GitHub И путь,
/// ведущий к релизам именно этого проекта: чужой файл на том же github.com
/// скачивать нельзя (домен сам по себе не гарантия — путь обязан
/// содержать /mwar-ru/mwTTT/).
bool isSafeDownloadUrl(String url) {
  Uri? uri;
  try {
    uri = Uri.parse(url);
  } catch (_) {
    return false;
  }
  if (uri.scheme != 'https') return false;
  if (!kAllowedDownloadHosts.contains(uri.host.toLowerCase())) return false;

  final path = uri.path;
  final isReleasePath = path.contains('/releases/download/') ||
      path.contains('/releases/expanded_assets/');
  if (!isReleasePath) return false;

  // Путь обязан вести к релизам проекта: github.com/other/repo/... —
  // чужой репозиторий, его файлы не качаем.
  return path.contains('/$kRepoOwner/$kRepoName/');
}

/// Состояние скачивания для интерфейса.
class DownloadProgress {
  const DownloadProgress({
    this.received = 0,
    this.total,
    this.running = false,
    this.error,
    this.path,
  });

  /// Сколько байт получено.
  final int received;

  /// Общий размер (null, если сервер не прислал Content-Length).
  final int? total;

  /// Идёт ли скачивание сейчас.
  final bool running;

  /// Причина неудачи.
  final String? error;

  /// Путь скачанного файла (заполняется после успеха).
  final String? path;

  /// Доля 0.0..1.0 или null, если размер неизвестен.
  double? get fraction {
    final t = total;
    if (t == null || t <= 0) return null;
    final value = received / t;
    return value.clamp(0.0, 1.0);
  }

  /// Целый процент (0..100) или null.
  int? get percent {
    final value = fraction;
    return value == null ? null : (value * 100).round();
  }

  /// Строка для интерфейса.
  String describe() {
    if (error != null) return 'Ошибка: $error';
    final receivedMb = (received / (1024 * 1024)).toStringAsFixed(1);
    final totalMb = total == null
        ? ''
        : ' из ${(total! / (1024 * 1024)).toStringAsFixed(1)} МБ';
    final percent = this.percent;
    final suffix = percent == null ? '' : ' ($percent%)';
    return 'Скачано $receivedMb$totalMb$suffix';
  }
}

/// Скачивание файла по ссылке.
class ApkDownloader {
  ApkDownloader({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Запрошена ли отмена скачивания.
  bool _cancelled = false;

  /// Колбэк прогресса текущего скачивания: нужен cancel(), чтобы
  /// сообщить результат без ожидания следующего чанка.
  void Function(DownloadProgress progress)? _onProgress;

  /// Отменить текущее скачивание.
  ///
  /// Флаг сам по себе ничего не останавливает: цикл `await for` проверяет его
  /// только на следующем чанке. Поэтому здесь же закрывается HTTP-клиент —
  /// его close() обрывает активный стрим, и `await for` выходит с ошибкой.
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    AppLog.stage('скачивание APK: отменено пользователем');
    try {
      _client.close();
    } catch (_) {
      // Клиент мог быть уже закрыт — отмена не должна падать.
    }
    final notify = _onProgress;
    if (notify != null) {
      notify(const DownloadProgress(error: 'скачивание отменено'));
    }
  }

  /// Скачать [url] в файл [destination] с колбэком прогресса.
  ///
  /// Возвращает путь к файлу или null при неудаче. Исключений не бросает.
  Future<String?> download({
    required String url,
    required String destination,
    required void Function(DownloadProgress progress) onProgress,
  }) async {
    if (!isSafeDownloadUrl(url)) {
      AppLog.warn('скачивание APK: ссылка отклонена проверкой');
      onProgress(DownloadProgress(error: 'ссылка на файл не принята'));
      return null;
    }

    _cancelled = false;
    _onProgress = onProgress;
    onProgress(const DownloadProgress(running: true));
    AppLog.stage('скачивание APK: $url -> $destination');

    // Стриминг через send(), а не get(): у Response нет stream, а файл
    // нужно писать по частям — держать весь APK в памяти нельзя.
    final request = http.Request('GET', Uri.parse(url))
      ..headers.addAll(const <String, String>{
        // GitHub требует User-Agent и без него отдаёт 403.
        'User-Agent': 'mwTTT-app',
        'Accept': 'application/octet-stream',
      });

    http.StreamedResponse? response;
    try {
      response = await _client.send(request);

      if (response.statusCode != 200) {
        AppLog.error('скачивание APK: код ${response.statusCode}');
        onProgress(
          DownloadProgress(error: 'сервер ответил ${response.statusCode}'),
        );
        return null;
      }

      final total = int.tryParse(response.headers['content-length'] ?? '');
      final file = File(destination);
      // Родительских каталогов может не быть (чистый профиль, удалённый
      // кэш) — openWrite() бросил бы FileSystemException, а сообщение
      // «не удалось определить папку» не объяснило бы причину.
      await file.parent.create(recursive: true);
      final sink = file.openWrite();
      var received = 0;

      try {
        await for (final chunk in response.stream) {
          if (_cancelled) {
            AppLog.stage('скачивание APK: прервано на $received байт');
            // Обрезанный файл удаляем здесь же: до catch дело не доходит,
            // return изнутри try/finally исполняет только finally.
            _deleteQuietly(destination);
            onProgress(DownloadProgress(error: 'скачивание отменено'));
            return null;
          }
          sink.add(chunk);
          received += chunk.length;
          onProgress(
            DownloadProgress(received: received, total: total, running: true),
          );
        }
      } finally {
        // Клиент и файловый дескриптор закрываются обязательно: часть
        // ответа уже не читается, а держим её открытой — теряем дескриптор.
        await sink.flush();
        await sink.close();
      }

      if (received == 0) {
        AppLog.error('скачивание APK: получен пустой файл');
        onProgress(DownloadProgress(error: 'получен пустой файл'));
        return null;
      }

      AppLog.stage('скачивание APK: готово, $received байт');
      onProgress(DownloadProgress(received: received, total: total, path: destination));
      return destination;
    } catch (error, stack) {
      AppLog.error('скачивание APK упало', error, stack);
      // Недокачанный файл удаляем: отдать установщику обрезанный APK —
      // это гарантированный отказ установки.
      _deleteQuietly(destination);
      onProgress(
        DownloadProgress(error: _cancelled ? 'скачивание отменено' : '$error'),
      );
      return null;
    } finally {
      _onProgress = null;
    }
  }

  void _deleteQuietly(String path) {
    try {
      final file = File(path);
      if (file.existsSync()) file.deleteSync();
    } catch (_) {
      // Не удалось удалить — не повод ронять обработку ошибки.
    }
  }

  /// Закрыть клиент и сбросить состояние отмены.
  ///
  /// close() обрывает активный стрим — поэтому метод пригоден и для
  /// принудительной остановки из dispose() виджета.
  void dispose() {
    _cancelled = true;
    _onProgress = null;
    try {
      _client.close();
    } catch (_) {
      // Повторный close уже не нужен.
    }
  }
}
