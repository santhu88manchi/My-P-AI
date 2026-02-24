import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pa_app_flutter/core/offline/offline_mode.dart';

void main() {
  tearDown(() {
    HttpOverrides.global = null;
    PaOfflineHttpOverrides.clearTemporaryHostAllowListForTest();
  });

  test('blocks outbound remote HTTP requests', () async {
    PaOfflineHttpOverrides.enable();
    final client = HttpClient();
    addTearDown(() {
      client.close(force: true);
    });

    await expectLater(
      client.getUrl(Uri.parse('https://example.com')),
      throwsA(isA<SocketException>()),
    );
  });

  test('allows temporary host only when explicitly granted', () async {
    PaOfflineHttpOverrides.enable();
    final client = HttpClient();
    addTearDown(() {
      client.close(force: true);
    });

    PaOfflineHttpOverrides.allowHostTemporarily(
      'example.com',
      lease: const Duration(seconds: 5),
    );
    expect(
      PaOfflineHttpOverrides.isHostTemporarilyAllowedForTest('example.com'),
      isTrue,
    );

    await expectLater(
      client.getUrl(Uri.parse('https://api.openai.com')),
      throwsA(isA<SocketException>()),
    );
  });

  test('temporary host access is scoped to explicit action', () async {
    PaOfflineHttpOverrides.enable();
    expect(
      PaOfflineHttpOverrides.isHostTemporarilyAllowedForTest('example.com'),
      isFalse,
    );

    await PaOfflineHttpOverrides.withTemporaryHostAccess(
      Uri.parse('https://example.com/path'),
      () async {
        expect(
          PaOfflineHttpOverrides.isHostTemporarilyAllowedForTest('example.com'),
          isTrue,
        );
      },
      lease: const Duration(seconds: 5),
    );

    expect(
      PaOfflineHttpOverrides.isHostTemporarilyAllowedForTest('example.com'),
      isFalse,
    );
  });
}
