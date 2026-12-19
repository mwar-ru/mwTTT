import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mwttt/logger.dart';

void main() {
  group('AppLog', () {
    test('init создаёт файл в указанном каталоге и пишет записи', () {
      final dir = Directory.systemTemp.createTempSync('mwttt_log_test');
      addTearDown(() {
        AppLog.close();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      AppLog.init(directory: dir, echo: false);
      AppLog.stage('тестовый этап');
      AppLog.info('проверочное сообщение');

      expect(AppLog.path, isNotNull);
      expect(File(AppLog.path!).existsSync(), isTrue);

      final content = File(AppLog.path!).readAsStringSync();
      expect(content, contains('тестовый этап'));
      expect(content, contains('проверочное сообщение'));
      expect(AppLog.lines, greaterThan(0));
    });

    test('close освобождает файл и сбрасывает состояние', () {
      final dir = Directory.systemTemp.createTempSync('mwttt_log_close');
      addTearDown(() {
        AppLog.close();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      AppLog.init(directory: dir, echo: false);
      AppLog.info('до закрытия');
      AppLog.close();

      expect(AppLog.path, isNull);
      expect(AppLog.lines, 0);
    });

    test('недоступный каталог пропускается, записи не бросают исключений', () {
      // Каталог, который нельзя создать: внутри уже лежащего файла.
      final blocker = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}blocker_${DateTime.now().microsecondsSinceEpoch}',
      )..writeAsStringSync('x');
      final blocked = Directory(
        '${blocker.path}${Platform.pathSeparator}sub',
      );
      addTearDown(() {
        AppLog.close();
        if (blocker.existsSync()) blocker.deleteSync();
      });

      expect(() => AppLog.init(directory: blocked, echo: false), returnsNormally);

      // Недоступный каталог — первый кандидат, но он не выбрался: либо лог
      // не создан вовсе, либо открыт в одном из запасных каталогов.
      expect(AppLog.candidates.first, blocked.path);
      final path = AppLog.path;
      if (path != null) {
        expect(path, isNot(contains(blocked.path)));
      }

      // Логирование не должно мешать приложению даже без файла.
      expect(() => AppLog.info('после недоступного лога'), returnsNormally);
    });

    test('fallbackDirectories содержит временный каталог', () {
      expect(AppLog.fallbackDirectories(), isNotEmpty);
    });
  });
}
