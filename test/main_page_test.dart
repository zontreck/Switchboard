import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/pages/elements.dart';
import 'package:switchboard/pages/mainPage.dart';
import 'package:switchboard/pages/organize.dart';
import 'package:switchboard/pages/settings_categories/alterList.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/network.dart';

import 'support.dart';

void main() {
  late FakeServer server;

  tearDown(() => MemoryState.A.reset());

  Future<void> open(
    WidgetTester tester,
    Size size, {
    bool glass = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    MemoryState.A
      ..glassTheme = glass
      ..alterSort = "custom"
      ..disableGlowAnimations = true;
    addTearDown(() => MemoryState.A.glassTheme = false);
    Atlantis.A = Atlantis(
      dio: FakeServer(
        (_) => (200, {"access_token": "a", "refresh_token": "r"}),
      ).dio,
      store: MemoryStore("r"),
    );
    server = FakeServer.system();
    NetworkInterface.dio = server.dio;
    NetworkCaches.invalidate();
    await tester.pumpWidget(
      MaterialApp(
        theme: getApplicationTheme(),
        localizationsDelegates: widgetPackages,
        home: const AccountPage(),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> drag(WidgetTester tester, Finder from, Finder to) async {
    final end = tester.getCenter(to);
    final start = tester.getCenter(from);
    final mouse = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 1; i <= 10; i++) {
      await mouse.moveTo(Offset.lerp(start, end, i / 10)!);
      await tester.pump(const Duration(milliseconds: 20));
    }
    await mouse.up();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Iterable<Call> changes() => server.calls.where((c) => c.method != "GET");

  const desktop = Size(1440, 900), phone = Size(390, 844);
  final onDesktop = TargetPlatformVariant.only(TargetPlatform.macOS);

  testWidgets("a phone has tabs, and a computer a sidebar", (tester) async {
    await open(tester, phone);
    expect(find.text("Juniper"), findsOneWidget);
    expect(find.text("FOLDERS"), findsNothing);
    expect(find.byType(GridView), findsNothing);
    await open(tester, desktop);
    expect(find.text("FOLDERS"), findsOneWidget);
    expect(find.byType(GridView), findsOneWidget);
  });

  for (final size in [phone, desktop, const Size(320, 568)]) {
    for (final glass in [false, true]) {
      testWidgets("fits ${size.width.round()} wide, glass: $glass", (
        tester,
      ) async {
        await open(tester, size, glass: glass);
        expect(tester.takeException(), null);
      });
    }
  }

  testWidgets("dragging a card changes the order", (tester) async {
    await open(tester, desktop);
    await drag(tester, find.text("Sable"), find.text("Atlas"));
    final change = changes().single;
    expect((change.method, change.uri.path), ("PUT", "/alters/order"));
    final alters =
        (json.decode(
              File("test/fixtures/system.json").readAsStringSync(),
            )["/alters"]["data"]["alters"]
            as List);
    final names = [
      for (final id in change.body["ids"])
        "${alters.firstWhere((a) => a["id"] == id)["name"]}".split(" ").first,
    ];
    expect(names, [
      "Juniper", "Wren", "Sable", "Atlas", //
      "Pip", "Marigold", "Echo", "Lark",
    ]);
  }, variant: onDesktop);

  testWidgets("dropping a card on a tag puts it there", (tester) async {
    await open(tester, desktop);
    // In the sidebar, and in the list.
    for (final place in [find.byType(ListTile), find.byType(GroupTile)]) {
      server.calls.clear();
      await drag(
        tester,
        find.text("Echo"),
        find.descendant(of: place, matching: find.text("little")),
      );
      final change = changes().single;
      expect(change.method, "PUT");
      expect(change.uri.path, startsWith("/tag/"));
      expect(change.body["alters"], hasLength(1));
    }
  }, variant: onDesktop);

  testWidgets("folders open, and the path and back button leave them", (
    tester,
  ) async {
    await open(tester, phone);
    final path = find.bySemanticsLabel("Where you are");
    Finder step(String text) =>
        find.descendant(of: path, matching: find.text(text));
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    expect(step("Everyone"), findsOneWidget);
    await tap(find.text("Garden house"));
    await tap(find.text("Greenhouse"));
    expect(find.text("Pip"), findsOneWidget);
    expect(find.text("Juniper"), findsNothing);
    expect(step("Garden house"), findsOneWidget);
    expect(step("Greenhouse"), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(step("Greenhouse"), findsNothing);
    expect(find.text("Juniper"), findsOneWidget);
    await tap(step("Everyone"));
    expect(find.byType(GroupTile), findsWidgets);
    expect(step("Garden house"), findsNothing);
  });

  testWidgets("the first in the list goes up a level, and the list slides", (
    tester,
  ) async {
    await open(tester, phone);
    final up = find.byType(UpTile);
    double x(String text) => tester.getCenter(find.text(text)).dx;
    expect(up, findsNothing);
    final still = x("Wren");
    await tester.tap(find.text("Garden house"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    // The next one comes from the right, while the old one leaves.
    final wren = find.text("Wren");
    expect(wren, findsNWidgets(2));
    expect(tester.getCenter(wren.first).dx, lessThan(still));
    expect(tester.getCenter(wren.last).dx, greaterThan(still));
    await tester.pumpAndSettle();
    expect(x("Wren"), still);
    // Above everything, also whoever fronts.
    expect(
      tester.getRect(up).bottom,
      lessThan(tester.getRect(find.byType(GroupTile).first).top),
    );

    await tester.tap(find.text("Greenhouse"));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: up, matching: find.text("To Garden house")),
      findsOneWidget,
    );
    await tester.tap(up);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(x("Juniper"), lessThan(still));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: up, matching: find.text("To Everyone")),
      findsOneWidget,
    );
    await tester.tap(up);
    await tester.pumpAndSettle();
    expect(up, findsNothing);

    // Also out of an empty one.
    await tester.tap(find.text("little"));
    await tester.pumpAndSettle();
    expect(find.text("Nobody is in here."), findsOneWidget);
    await tester.tap(up);
    await tester.pumpAndSettle();
    expect(find.text("Garden house"), findsOneWidget);
  });

  testWidgets("folders and tags can be buttons as before", (tester) async {
    await open(tester, phone);
    expect(find.byType(ChoiceChip), findsNothing);
    MemoryState.A.groupsAsButtons = true;
    await tester.pumpWidget(const SizedBox());
    await open(tester, phone);
    expect(find.byType(GroupTile), findsNothing);
    expect(find.bySemanticsLabel("Where you are"), findsNothing);
    expect(find.byType(ChoiceChip), findsWidgets);
  });

  testWidgets("dragging sorts everyone, also if some are hidden", (
    tester,
  ) async {
    MemoryState.A.hideGrouped = true;
    await open(tester, desktop);
    expect(find.text("Juniper"), findsNothing);
    // Everyone: Juniper, Wren, Atlas, Pip, Marigold, Echo, Sable, Lark
    await drag(tester, find.text("Echo"), find.text("Marigold"));
    final ids = changes().single.body["ids"] as List;
    expect(ids, hasLength(8));
    expect([ids[4], ids[5]].map((id) => "$id".substring(0, 8)), [
      "64800d4b", "56031702", //
    ]);
  }, variant: onDesktop);

  testWidgets("nothing is below the camera of a closed iPhone Duo", (
    tester,
  ) async {
    tester.view.padding = const FakeViewPadding(right: 84, bottom: 34);
    await open(tester, const Size(466, 678));
    for (final card in tester.widgetList(find.byType(AlterWidget))) {
      expect(
        tester.getRect(find.byWidget(card)).right,
        lessThanOrEqualTo(466 - 84),
      );
    }
    expect(find.byType(AlterWidget), findsWidgets);
  });

  testWidgets("a profile fits beside the list on an open iPhone Duo", (
    tester,
  ) async {
    tester.view.padding = const FakeViewPadding(right: 84, bottom: 34);
    await open(tester, const Size(951, 669));
    await tester.tap(find.text("Juniper"));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), null);
    expect(find.byTooltip("New alter"), findsOneWidget);
  });

  testWidgets("bullets in a description can be seen", (tester) async {
    await open(tester, const Size(390, 844));
    await tester.tap(find.text("Juniper"));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final bullets = [
      for (final box in tester.widgetList<Container>(
        find.descendant(
          of: find.byType(MarkdownBlock),
          matching: find.byType(Container),
        ),
      ))
        if (box.decoration case BoxDecoration(
          shape: BoxShape.circle,
          :final color?,
        ))
          color,
    ];
    expect(bullets, hasLength(2));
    expect(
      bullets.map((c) => c.computeLuminance()),
      everyElement(greaterThan(.6)),
    );
  });

  testWidgets("the settings are kept", (tester) async {
    tester.view.physicalSize = phone * 2;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MaterialApp(
        theme: getApplicationTheme(),
        home: const AlterListSettings(),
      ),
    );
    Future<void> tap(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    // Does nothing until they are at the top at all.
    await tap("Also above the folders");
    expect(MemoryState.A.frontingAboveFolders, false);
    await tap("Whoever is fronting at the top");
    await tap("Also above the folders");
    await tap("Only show alters in their folders");
    await tap("Sort folders by name");
    MemoryState.A.reset();
    expect(ListOptions.chosen().frontingFirst, false);
    await getAppSettings();
    final o = ListOptions.chosen();
    expect([
      o.folders,
      o.hideGrouped,
      o.foldersFirst,
      o.foldersByName,
    ], everyElement(true));
    expect([o.frontingFirst, o.frontingAboveFolders], [true, true]);
  });
}
