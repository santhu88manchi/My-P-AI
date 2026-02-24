import 'package:flutter/widgets.dart';

import 'app.dart';
import 'core/offline/offline_mode.dart';
import 'profiles/profile_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PaOfflineHttpOverrides.enable();
  await PaProfileController.instance.initialize();
  runApp(const PaApp());
}
