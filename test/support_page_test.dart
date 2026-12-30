import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/pages/supportUs.dart';
import 'package:switchboard/support.dart';
import 'package:switchboard/theme.dart';

import 'support.dart';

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

/// Signs somebody in.
Future<void> signIn({required bool employee}) async {
  final server = FakeServer((c) {
    if (c.uri.path == "/auth/me") {
      return (
        200,
        {
          "account": {"employee": employee},
        },
      );
    }
    final exp = DateTime.now().add(const Duration(hours: 1));
    final claims = base64Url.encode(
      utf8.encode(json.encode({"exp": exp.millisecondsSinceEpoch ~/ 1000})),
    );
    return (200, {"access_token": "x.$claims.x", "refresh_token": "r"});
  });
  Atlantis.A = Atlantis(dio: server.dio, store: MemoryStore());
  await Atlantis.A.signIn("river", "secret");
}

void main() {
  Future<void> show(
    WidgetTester tester,
    Support? support, {
    bool employee = false,
  }) async {
    await tester.runAsync(() => signIn(employee: employee));
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: SupportUsPage(support: support)));
    await tester.runAsync(Atlantis.A.checkAccount);
    await tester.pumpAndSettle();
    expect(
      find.text("You already have unlimited images"),
      employee ? findsOneWidget : findsNothing,
    );
    if (employee) return;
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

  testWidgets("employees are told that it gives them nothing", (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final support = FakeSupport();
    await show(tester, support, employee: true);
    expect(find.textContaining("no extra benefit"), findsOneWidget);
    // Nothing about limits that they don't have.
    expect(find.textContaining("000 avatars"), findsNothing);
    // They still can.
    await tester.tap(find.text("Subscribe").first);
    await tester.pumpAndSettle();
    expect(support.chosen, hasLength(1));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("employees have a seal next to their name", (tester) async {
    MemoryState.A.currentUser.Name = "river";
    for (final employee in [true, false]) {
      await tester.runAsync(() => signIn(employee: employee));
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: const Material(child: AccountName()),
        ),
      );
      expect(find.byTooltip("Astara employee"), findsNothing);
      // It appears as soon as that is known.
      await tester.runAsync(Atlantis.A.checkAccount);
      await tester.pump();
      expect(find.textContaining("river"), findsOneWidget);
      expect(
        find.byTooltip("Astara employee"),
        employee ? findsOneWidget : findsNothing,
      );
    }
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
