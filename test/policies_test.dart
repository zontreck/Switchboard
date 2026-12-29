import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/pages/policyPages.dart';
import 'package:switchboard/theme.dart';

void main() {
  testWidgets("the app shows its own policies", (tester) async {
    final (terms, privacy) = (await tester.runAsync(
      () async => (await Policies.tos(), await Policies.privacyPolicy()),
    ))!;
    for (final (page, text) in [
      (const TermsOfServicePage(), terms),
      (const PrivacyPolicyPage(), privacy),
    ]) {
      expect(text, contains("privacy@systemswitchboard.com"));
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          localizationsDelegates: widgetPackages,
          home: page,
        ),
      );
      // Reading the file takes real time.
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      await tester.pump();
      expect(
        find.textContaining("In effect since", findRichText: true),
        findsWidgets,
      );
    }
    // The Markdown looks once more at what is visible, after a while.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
