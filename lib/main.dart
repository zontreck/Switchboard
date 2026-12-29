import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_phoenix/flutter_phoenix.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/sbproj.dart';
import 'package:switchboard/sb.dart';
import 'package:switchboard/support.dart';

Future<void> main() async {
  MemoryState ms = MemoryState();
  WidgetsFlutterBinding.ensureInitialized();
  await LiquidGlassWidgets.initialize();

  ms.applicationVersion = SBProject.PUBSPEC_VERSION;

  unawaited(Support.A?.start());

  runApp(
    Phoenix(
      child: LiquidGlassWidgets.wrap(
        // The package's own default follows iOS 27, which looks different.
        theme: const GlassThemeData.classic(),
        brightnessResolver: Theme.maybeBrightnessOf,
        child: Switchboard(),
      ),
    ),
  );
}
