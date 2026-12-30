import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:switchboard/web.dart';

void main() {
  testWidgets("BugVault is in the menu, and with the requests", (tester) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final report = FlutterError.onError;
    FlutterError.onError = (e) {
      if (!"${e.exception}".contains("overflowed")) report?.call(e);
    };
    await tester.pumpWidget(const SwitchboardWeb());
    for (final page in ["/features", "/faq"]) {
      tester.state<NavigatorState>(find.byType(Navigator)).pushNamed(page);
      for (int i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.text("Report Bugs & Request Features"), findsOneWidget);
      expect(find.text("Open BugVault"), findsOneWidget);
    }
    FlutterError.onError = report;
  });

  const pages = ["/", "/features", "/faq", "/about", "/support"];
  for (final page in pages) {
    // A phone, and a small window on a computer.
    for (final size in const [Size(390, 700), Size(1100, 500)]) {
      testWidgets("the policies are in sight: $page, $size", (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        // Without its fonts, a test has much wider letters, which don't fit.
        final report = FlutterError.onError;
        FlutterError.onError = (e) {
          if (!"${e.exception}".contains("overflowed")) report?.call(e);
        };
        await tester.pumpWidget(const SwitchboardWeb());
        if (page != "/") {
          tester.state<NavigatorState>(find.byType(Navigator)).pushNamed(page);
        }
        for (int i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        FlutterError.onError = report;
        for (final title in ["Privacy Policy", "Terms of Service"]) {
          // One is always there, and one at the end of the page.
          expect(find.text(title), findsNWidgets(2));
          expect(find.text(title).hitTestable(), findsOneWidget);
        }
      });
    }
  }
}
