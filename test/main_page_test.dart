import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/mainPage.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/network.dart';

import 'support.dart';

void main() {
  late FakeServer server;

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
      MaterialApp(theme: getApplicationTheme(), home: const AccountPage()),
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
    await drag(tester, find.text("Echo"), find.text("little"));
    final change = changes().single;
    expect(change.method, "PUT");
    expect(change.uri.path, startsWith("/tag/"));
    expect(change.body["alters"], hasLength(1));
  }, variant: onDesktop);
}
