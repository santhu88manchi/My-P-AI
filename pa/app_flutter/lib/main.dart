import 'package:flutter/widgets.dart';

import 'app.dart';
import 'profiles/profile_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await PaProfileController.instance.initialize();
  runApp(const PaApp());
}
