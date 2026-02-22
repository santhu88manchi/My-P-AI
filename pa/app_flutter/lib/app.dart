import 'package:flutter/material.dart';

import 'profiles/profile_controller.dart';
import 'routes.dart';

class PaApp extends StatelessWidget {
  const PaApp({super.key});

  @override
  Widget build(BuildContext context) {
    final hasProfile = PaProfileController.instance.hasProfile;
    return MaterialApp(
      title: 'PA',
      debugShowCheckedModeBanner: false,
      initialRoute: hasProfile ? PaRoutes.chat : PaRoutes.onboarding,
      routes: buildRoutes(),
    );
  }
}
