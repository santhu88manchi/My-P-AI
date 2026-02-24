import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Future<List<File>> _listDartFiles(String rootPath) async {
  final root = Directory(rootPath);
  if (!await root.exists()) {
    return <File>[];
  }

  final files = <File>[];
  await for (final entity in root.list(recursive: true, followLinks: false)) {
    if (entity is File && entity.path.endsWith('.dart')) {
      files.add(entity);
    }
  }
  return files;
}

void main() {
  test('release Android manifest allows internet for explicit shared URLs',
      () async {
    final manifest = File('android/app/src/main/AndroidManifest.xml');
    expect(await manifest.exists(), isTrue);
    final content = await manifest.readAsString();

    expect(
      content.contains('android.permission.INTERNET'),
      isTrue,
      reason:
          'App needs internet permission only for explicit user-shared URL ingestion.',
    );
  });

  test('main app enables guarded offline overrides', () async {
    final mainFile = File('lib/main.dart');
    expect(await mainFile.exists(), isTrue);
    final content = await mainFile.readAsString();
    expect(
      content.contains('PaOfflineHttpOverrides.enable();'),
      isTrue,
      reason: 'Global network guard must be enabled at app startup.',
    );
  });

  test('no HTTP client dependency is declared', () async {
    final pubspec = File('pubspec.yaml');
    expect(await pubspec.exists(), isTrue);
    final content = await pubspec.readAsString();

    expect(
      RegExp(r'^\s*http\s*:', multiLine: true).hasMatch(content),
      isFalse,
      reason: 'Offline app should not depend on package:http.',
    );
    expect(
      RegExp(r'^\s*dio\s*:', multiLine: true).hasMatch(content),
      isFalse,
      reason: 'Offline app should not depend on dio.',
    );
  });

  test('app source contains no hardcoded remote URLs', () async {
    final dartFiles = await _listDartFiles('lib');
    final remoteUrlPattern = RegExp(
      r'https?://(?:[a-z0-9-]+\.)+[a-z]{2,}',
      caseSensitive: false,
    );

    for (final file in dartFiles) {
      final content = await file.readAsString();
      expect(
        remoteUrlPattern.hasMatch(content),
        isFalse,
        reason: 'Remote URL found in ${file.path}',
      );
    }
  });
}
