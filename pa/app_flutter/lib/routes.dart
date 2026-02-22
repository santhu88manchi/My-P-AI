import 'package:flutter/material.dart';

import 'chat/chat_page.dart';
import 'onboarding/onboarding_page.dart';
import 'settings/settings_page.dart';

class PaRoutes {
  static const onboarding = '/onboarding';
  static const chat = '/chat';
  static const settings = '/settings';
}

Map<String, WidgetBuilder> buildRoutes() {
  return {
    PaRoutes.onboarding: (_) => const OnboardingPage(),
    PaRoutes.chat: (_) => const ChatPage(),
    PaRoutes.settings: (_) => const SettingsPage(),
  };
}
