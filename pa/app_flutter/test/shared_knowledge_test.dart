import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pa_app_flutter/knowledge/shared_knowledge_ingestion_service.dart';
import 'package:pa_app_flutter/knowledge/shared_knowledge_store.dart';

void main() {
  test('parses explicit shared URL prompt', () {
    final request = SharedKnowledgeIngestionService.parseRequest(
      'share https://example.com/docs?id=7',
    );
    expect(request, isNotNull);
    expect(request!.kind, SharedInputKind.websiteUrl);
    expect(request.uri?.host, 'example.com');
  });

  test('parses inline shared text prompt', () {
    final request = SharedKnowledgeIngestionService.parseRequest(
      'share text: This is important local info',
    );
    expect(request, isNotNull);
    expect(request!.kind, SharedInputKind.inlineText);
    expect(request.payload, contains('important local info'));
  });

  test('parses local file path prompt', () async {
    final tempDir = await Directory.systemTemp.createTemp('pa_shared_test_');
    try {
      final file = File('${tempDir.path}/note.txt');
      await file.writeAsString('hello');

      final request = SharedKnowledgeIngestionService.parseRequest(
        'share ${file.path}',
      );
      expect(request, isNotNull);
      expect(request!.kind, SharedInputKind.localFilePath);
      expect(request.file?.path, file.path);
    } finally {
      await tempDir.delete(recursive: true);
    }
  });

  test('matches query against shared knowledge entries', () {
    const entry = SharedKnowledgeEntry(
      id: '1',
      sourceType: SharedKnowledgeSourceType.text,
      sourceRef: 'inline-text',
      title: 'Battery Maintenance Notes',
      language: 'en',
      summary: 'Keep the battery between twenty and eighty percent.',
      content: 'Battery best practice is charging between 20% and 80%.',
      keywords: <String>['battery', 'charging', 'maintenance'],
      createdAtMs: 1,
    );

    final match = SharedKnowledgeMatcher.matchQuery(
      'How should I do battery maintenance?',
      const <SharedKnowledgeEntry>[entry],
    );
    expect(match, isNotNull);
    expect(match!.entry.title, 'Battery Maintenance Notes');
  });
}
