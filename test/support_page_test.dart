import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:switchboard/pages/supportUs.dart';
import 'package:switchboard/support.dart';

class FakeSupport extends Support {
  List<SupportOffer> tiers = [
    for (final (i, id) in supportTiers.keys.indexed)
      SupportOffer(id, "\$${5 << i}.00"),
  ];
  final chosen = <String>[];

  @override
  Future<void> start() async {}
  @override
  Future<void> refresh() async {}
  @override
  Future<List<SupportOffer>> offers() async => tiers;
  @override
  Future<void> choose(SupportOffer offer) async {
    chosen.add(offer.id);
    active = offer.id;
    notifyListeners();
  }
}

void main() {
  Future<void> show(WidgetTester tester, Support? support) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: SupportUsPage(support: support)));
    await tester.pumpAndSettle();
    // Said before anything can be bought, or given elsewhere.
    expect(
      find.textContaining(
        support == null
            ? "no features or functionality"
            : "7,000 avatars and 7,000 other images",
      ),
      findsOneWidget,
    );
  }

  testWidgets("four tiers, to subscribe to and change", (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final support = FakeSupport();
    await show(tester, support);
    for (final price in ["5", "10", "20", "40"]) {
      expect(find.textContaining("\$$price.00 per month"), findsOneWidget);
    }
    for (final most in [
      "Up to 15,000 avatars and 15,000 other images",
      "Up to 30,000 avatars and 30,000 other images",
      "Up to 60,000 avatars and 60,000 other images",
      "As many avatars and other images as you like",
    ]) {
      expect(find.textContaining(most), findsOneWidget);
    }
    // Named as in the stores, smallest first.
    expect(supportTiers.values, ["Friend", "Star", "Supporter", "Amazing"]);
    expect(find.text("Patreon"), findsNothing);
    await tester.tap(find.text("Subscribe").first);
    await tester.pumpAndSettle();
    expect(support.chosen, ["com.zontreck.switchboard.support"]);
    expect(find.text("Yours now"), findsOneWidget);
    expect(find.text("Change"), findsNWidgets(3));
    expect(find.text("Thank you for your support!"), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("a store that can't be asked", (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final support = FakeSupport();
    final tiers = support.tiers;
    support.tiers = [];
    await show(tester, support);
    expect(find.textContaining("can't be loaded"), findsOneWidget);
    support.tiers = tiers;
    await tester.tap(find.text("Try again"));
    await tester.pumpAndSettle();
    expect(find.text("Subscribe"), findsNWidgets(4));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("elsewhere it leads to Patreon and Ko-fi", (tester) async {
    await show(tester, null);
    expect(find.text("Patreon"), findsOneWidget);
    expect(find.text("Ko-fi"), findsOneWidget);
    expect(find.text("Subscribe"), findsNothing);
  });

  test("which copies are from a store", () {
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      expect(
        isStoreEdition,
        platform == TargetPlatform.iOS || platform == TargetPlatform.android,
      );
    }
    debugDefaultTargetPlatformOverride = null;
  });
}
