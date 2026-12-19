/// Запуск установки APK на Android из приложения.
///
/// Обновление на Android не может быть тихим: Android требует, чтобы
/// пользователь явно разрешил установку из конкретного источника
/// («Неизвестные приложения») и подтвердил установку в системном
/// диалоге. Поэтому сценарий такой:
///
/// 1. скачиваем APK (см. apk_downloader.dart);
/// 2. просим Android открыть файл через системный установщик пакетов —
///    если разрешение не выдано, откроется экран с его запросом;
/// 3. показываем инструкцию, что делать на этом экране.
///
/// Открывает файл нативный код Activity через FileProvider (в CI он
/// генерируется в MainActivity.kt) с ACTION_VIEW и MIME-типом APK. Через
/// MethodChannel, а не через android_intent_plus: тот требует
/// Android Gradle Plugin >= 8.13, а шаблон Flutter ставит более старый —
/// лишняя зависимость ломала бы сборку.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'logger.dart';

/// Канал между Dart и Activity.
const MethodChannel kInstallerChannel = MethodChannel('mwttt/installer');

/// MIME-тип APK — его ждёт системный установщик пакетов.
const String kApkMimeType = 'application/vnd.android.package-archive';

/// Имя файла скачанного APK.
const String kApkFileName = 'mwttt-update.apk';

/// Результат попытки открыть файл установщиком.
class InstallResult {
  const InstallResult({required this.ok, this.message});

  /// Файл передан системному установщику.
  final bool ok;

  /// Что объяснить пользователю (отказ системы, нет файла, ошибка).
  final String? message;
}

/// Функция-хук для тестов: реальный вызов MethodChannel подменяется.
typedef ApkOpenHandler = Future<InstallResult> Function(String path);

/// Открыть APK системным установщиком пакетов.
///
/// Проверки файла выполняются ЗДЕСЬ, а не в платформенной части: они не
/// зависят от платформы и должны выполняться в том числе когда
/// передан [handler] (тесты). Никогда не бросает исключений: отсутствие
/// нативной реализации или отказ системы — обычная ситуация.
Future<InstallResult> installApk(
  String path, {
  ApkOpenHandler? handler,
}) async {
  // Файл проверяем до вызова обработчика: отдавать системе
  // несуществующий или пустой APK бессмысленно.
  final file = File(path);
  if (!file.existsSync()) {
    AppLog.warn('установка APK: файл не найден — $path');
    return const InstallResult(ok: false, message: 'скачанный файл не найден');
  }

  final length = file.lengthSync();
  if (length == 0) {
    AppLog.warn('установка APK: файл пустой — $path');
    return const InstallResult(
      ok: false,
      message: 'скачанный файл пустой — скачайте APK заново',
    );
  }

  final run = handler ?? _openViaChannel;
  try {
    return await run(path);
  } catch (error, stack) {
    AppLog.error('установка APK упала', error, stack);
    return InstallResult(ok: false, message: 'не удалось открыть установщик: $error');
  }
}

/// Передать файл нативному коду Activity через MethodChannel.
Future<InstallResult> _openViaChannel(String path) async {
  final length = File(path).lengthSync();
  AppLog.stage('установка APK: $path ($length байт)');

  try {
    final result = await kInstallerChannel.invokeMethod<bool>(
      'installApk',
      <String, dynamic>{'path': path, 'mimeType': kApkMimeType},
    );
    if (result == true) {
      AppLog.stage('установка APK: файл передан системному установщику');
      return const InstallResult(ok: true);
    }
    AppLog.warn('установка APK: Activity отказало открыть файл');
    return const InstallResult(
      ok: false,
      message: 'система не открыла файл установщиком',
    );
  } on MissingPluginException catch (error) {
    // Платформа без реализации (десктоп, тесты) — не ошибка пользователя.
    AppLog.warn('установка APK недоступна на этой платформе: $error');
    return const InstallResult(
      ok: false,
      message: 'установка доступна только на Android',
    );
  } on PlatformException catch (error) {
    AppLog.error('установка APK: ошибка платформы', error);
    return InstallResult(
      ok: false,
      message: 'система отклонила установку: ${error.message ?? error.code}',
    );
  }
}

/// Можно ли запускать установку на текущей платформе.
bool get installSupported => !kIsWeb && Platform.isAndroid;

/// Можно ли применить автообновление на текущей платформе.
///
/// Десктоп обновляется помощником (см. desktop_updater.dart), Android —
/// системным установщиком пакетов. Временный каталог нужен обеим веткам.
bool get desktopUpdateSupported =>
    !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

/// Каталог, в котором хранится скачанный файл обновления.
///
/// Платформы различаются принципиально:
///
/// - **Android** — каталог кэша приложения (getCacheDir): он доступен
///   приложению и покрывается FileProvider, который отдаёт файл системному
///   установщику. `Directory.systemTemp` на Android НЕ подходит — он ведёт
///   в /data/local/tmp, который FileProvider не отдаёт. Путь запрашивается
///   у нативного кода через MethodChannel.
/// - **Windows / Linux / macOS** — каталог загрузок пользователя
///   (`getDownloadsDirectory`) либо, если его нет, временный каталог
///   приложения. Здесь нет ни FileProvider, ни системного установщика: файл
///   просто кладётся на диск и открывается проводником. Раньше эта ветка
///   возвращала null (проверка `installSupported` отсёквала десктоп), и
///   кнопка «Скачать» на десктопе писала «не удалось определить папку».
///
/// [desktopDirectory] — хук для тестов: подменяет вызов path_provider.
/// В проде не передаётся.
Future<String?> apkCacheDirectory({
  Future<String?> Function()? desktopDirectory,
}) async {
  // Android идёт нативным каналом: там FileProvider требует именно cacheDir.
  if (!kIsWeb && Platform.isAndroid) {
    try {
      final path = await kInstallerChannel.invokeMethod<String>('cacheDir');
      if (path == null || path.isEmpty) {
        AppLog.warn('apk: нативный код не вернул каталог кэша');
        return null;
      }
      return path;
    } on MissingPluginException catch (error) {
      AppLog.warn('apk: каталог кэша недоступен ($error)');
      return null;
    } on PlatformException catch (error) {
      AppLog.warn('apk: ошибка каталога кэша (${error.code})');
      return null;
    }
  }

  // Десктоп: каталог загрузок, иначе временный каталог приложения.
  try {
    final directory = desktopDirectory ?? _desktopDownloadDirectory;
    final path = await directory();
    if (path != null && path.isNotEmpty) {
      AppLog.stage('apk: каталог для файла — $path');
      return path;
    }
    AppLog.warn('apk: path_provider не вернул каталог');
    return null;
  } catch (error) {
    AppLog.error('apk: не удалось определить каталог для файла', error);
    return null;
  }
}

/// Каталог загрузок пользователя через path_provider, с откатом на временный.
Future<String?> _desktopDownloadDirectory() async {
  final downloads = await getDownloadsDirectory();
  if (downloads != null) return downloads.path;
  final temp = await getTemporaryDirectory();
  return temp.path;
}

/// Путь файла скачанного APK в каталоге кэша приложения.
String apkDownloadPath(String directory, [String fileName = kApkFileName]) {
  final separator = Platform.pathSeparator;
  return '$directory$separator$fileName';
}
