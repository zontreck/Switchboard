import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/pages/settings_categories/fontPage.dart';
import 'package:switchboard/theme.dart';

void main() {
  final font = File(
    "${Platform.environment["FLUTTER_ROOT"]}"
    "/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf",
  ).readAsBytesSync();

  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() async {
    await clearApplicationFont();
    MemoryState.A.reset();
  });

  Future<void> choose(WidgetTester tester, Uint8List? file) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    MemoryState.A.disableGlowAnimations = true;
    await tester.pumpWidget(
      MaterialApp(
        theme: getApplicationTheme(),
        localizationsDelegates: widgetPackages,
        home: FontPage(choose: () async => file),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text("Select Font"));
      // Loading a font isn't done by the test's clock.
      if (file != null && isFont(file)) {
        while (!MemoryState.A.useCustomFont) {
          await Future<void>.delayed(Duration.zero);
        }
      }
    });
    await tester.pumpAndSettle();
  }

  testWidgets("a chosen font is used, and can be saved", (tester) async {
    await choose(tester, font);
    expect(MemoryState.A.useCustomFont, isTrue);
    expect(customFontNotifier.value, isNotEmpty);
    expect(await getApplicationFont(), font);

    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      "Mine",
    );
    await tester.runAsync(() async {
      await tester.tap(find.text("Save"));
      while ((await getFontsJson()).isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
    });
    await tester.pumpAndSettle();
    expect((await getFontsJson()).keys, ["Mine"]);
  });

  testWidgets("a file that isn't a font changes nothing", (tester) async {
    await choose(tester, Uint8List.fromList(List.filled(100, 65)));
    expect(find.text("That isn't a TTF or OTF font."), findsOneWidget);
    expect(MemoryState.A.useCustomFont, isFalse);
    expect(await getApplicationFont(), isEmpty);
  });

  testWidgets("cancelling changes nothing", (tester) async {
    await choose(tester, null);
    expect(MemoryState.A.useCustomFont, isFalse);
    expect(find.byType(SnackBar), findsNothing);
  });

  test("no storage permission is asked for", () {
    final manifest = File(
      "android/app/src/main/AndroidManifest.xml",
    ).readAsStringSync();
    expect(manifest, isNot(contains("STORAGE")));
  });
}
