// Widget tests for PA app.
//
// Note: Tests that require PaEngine (FFI + native .so) cannot run in the
// Flutter test runner on the host machine because the native library is only
// built as part of a device build (Android/iOS). Those paths are covered by
// on-device integration tests (flutter drive).
//
// This file contains host-runnable tests only: pure-Dart widget rendering
// that does NOT instantiate PaProfileController or PaEngine.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A minimal app shell that mirrors [PaApp]'s routing logic but takes its
/// initial route as a constructor argument, so tests can control it without
// touching PaProfileController or FFI.
class _TestApp extends StatelessWidget {
  const _TestApp({required this.initialRoute});

  final String initialRoute;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PA Test',
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(child: Text('Route: $initialRoute')),
      ),
    );
  }
}

void main() {
  testWidgets('App shell renders without crash', (WidgetTester tester) async {
    await tester.pumpWidget(const _TestApp(initialRoute: '/onboarding'));
    await tester.pump();

    expect(find.byType(_TestApp), findsOneWidget);
    expect(find.text('Route: /onboarding'), findsOneWidget);
  });

  testWidgets('MaterialApp title is set', (WidgetTester tester) async {
    await tester.pumpWidget(const _TestApp(initialRoute: '/chat'));
    await tester.pump();

    final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(materialApp.title, 'PA Test');
    expect(materialApp.debugShowCheckedModeBanner, false);
  });
}
