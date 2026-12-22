import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:mwttt/updater.dart';

void main() {
  test('403 gives reason', () async {
    final c = GithubUpdateChecker(client: MockClient((r) async => http.Response('{}', 403)));
    expect(await c.check(), isNull);
    expect(c.lastError, contains('403'));
  });
}
