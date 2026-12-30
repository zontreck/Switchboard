import 'package:flutter_test/flutter_test.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/background.dart';
import 'package:switchboard/pages/editAlter.dart';
import 'package:switchboard/pages/shared_system.dart';
import 'package:switchboard/dart/friends.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/background.dart';
import 'package:switchboardd/network.dart';

import 'support.dart';

String id(int n) => "00000000-0000-4000-8000-${"$n".padLeft(12, "0")}";

void main() {
  final red = Background.color(0x661122);
  const sky = Background.image("sky", dim: 30);
  late FakeServer server;
  var refuse = "";

  /// What /shared answers with.
  late Map<String, dynamic> shared;

  setUp(() {
    refuse = "";
    shared = {
      "id": id(2),
      "name": "gil",
      "fields": [],
      "alters": [
        for (final (n, background) in [(11, red), (12, null)])
          {
            "id": id(n),
            "user": id(2),
            "name": "Alter $n",
            "avatar_url": "",
            "banner_url": "",
            "background": background?.toJson(),
            "fields": [],
          },
      ],
    };
    SharedPreferences.setMockInitialValues({});
    Atlantis.A = Atlantis(
      dio: FakeServer(
        (_) => (200, {"access_token": "a", "refresh_token": "r"}),
      ).dio,
      store: MemoryStore("r"),
    );
    final system = FakeServer.system();
    server = FakeServer((c) {
      if (c.uri.path == "/shared") {
        return (200, {"success": true, "reason": "", "data": shared});
      }
      if (c.uri.path == "/background") {
        return (200, {"success": refuse.isEmpty, "reason": refuse});
      }
      return system.answer(c);
    });
    NetworkInterface.dio = server.dio;
    NetworkCaches.registry.clear();
    MemoryState.A.currentUser.ID = UUID.parse(id(1));
  });
  tearDown(() {
    MemoryState.A
      ..background.value = null
      ..glassTheme = false;
  });

  /// Like the app: its theme follows the background.
  Future<void> open(WidgetTester tester, Widget page) async {
    tester.view
      ..physicalSize = const Size(400, 1800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ValueListenableBuilder(
        valueListenable: MemoryState.A.background,
        builder: (_, _, _) => MaterialApp(
          theme: getApplicationTheme(),
          localizationsDelegates: widgetPackages,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => page),
                ),
                child: const Text("Go"),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text("Go"));
    await tester.pumpAndSettle();
  }

  /// What is seen behind the page, as the last one covers the others.
  Background? behind(WidgetTester tester, Finder page) => tester
      .widgetList<BackgroundView>(
        find.descendant(of: page, matching: find.byType(BackgroundView)),
      )
      .firstOrNull
      ?.background;
  Background? app(WidgetTester tester) => tester
      .widgetList<BackgroundView>(
        find.descendant(
          of: find.byType(AppBackdrop),
          matching: find.byType(BackgroundView),
        ),
      )
      .firstOrNull
      ?.background;

  test("only what is right can be read", () {
    for (final b in [
      red,
      sky,
      const Background.gradient([1, 2, 3], shape: GradientShape.sweep, dim: 5),
      red.withDim(50),
      sky.withImage("https://example.com/a.gif"),
    ]) {
      expect(Background.read(b.toJson()), b);
    }
    expect(Background.read(null), isNull);
    // From a newer version of the app.
    expect(Background.read({"type": "video"}), isNull);
    expect(red.toJson()["colors"], ["#661122"]);
  });

  test("images go by the account that they are from", () {
    expect(
      Images.behind(id(2), sky)!.image,
      "$CDN_URL/files/images/${id(2)}/sky",
    );
    expect(Images.behind(id(2), red), red);
    expect(Images.behind(id(2), null), isNull);
  });

  for (final glass in [false, true]) {
    group(glass ? "with liquid glass" : "without glass", () {
      setUp(() => MemoryState.A.glassTheme = glass);

      testWidgets("the app shows the one of the account", (tester) async {
        await open(tester, const SimplePage(title: "Page", children: []));
        expect(app(tester), glass ? usualBackground : isNull);
        MemoryState.A.background.value = red;
        await tester.pumpAndSettle();
        expect(app(tester), red);
        expect(
          Theme.of(tester.element(find.text("Page"))).scaffoldBackgroundColor,
          Colors.transparent,
        );
        MemoryState.A.background.value = null;
        await tester.pumpAndSettle();
        expect(app(tester), glass ? usualBackground : isNull);
      });

      testWidgets("every kind can be drawn", (tester) async {
        for (final shape in GradientShape.values) {
          for (final n in [2, 3, 6]) {
            for (final angle in [0, 45, 90, 200]) {
              await tester.pumpWidget(
                MaterialApp(
                  home: BackgroundView(
                    Background.gradient(
                      List.generate(n, (i) => i * 0x202020),
                      shape: shape,
                      angle: angle,
                      dim: 20,
                    ),
                  ),
                ),
              );
              expect(tester.takeException(), isNull);
            }
          }
        }
      });
    });
  }

  testWidgets("one for the app is chosen and saved", (tester) async {
    await open(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => chooseAppBackground(context),
          child: const Text("Choose"),
        ),
      ),
    );
    await tester.tap(find.text("Choose"));
    await tester.pumpAndSettle();
    final page = find.byType(BackgroundPage);
    expect(behind(tester, page), usualBackground);

    await tester.tap(find.text("Image or GIF"));
    await tester.pumpAndSettle();
    // Nothing was picked yet.
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );

    await tester.tap(find.text("Gradient"));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text("Trans"),
      find.byWidgetPredicate(
        (w) => w is ListView && w.scrollDirection == Axis.horizontal,
      ),
      const Offset(-100, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text("Trans"));
    await tester.pumpAndSettle();
    expect(find.text("Text is hard to read on this"), findsNothing);
    await tester.ensureVisible(find.text("From the middle"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("From the middle"));
    await tester.ensureVisible(find.byTooltip("Remove").first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip("Remove").first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(Slider).last);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Slider).last, const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(find.text("Text is hard to read on this"), findsOneWidget);
    const chosen = Background.gradient(
      [0xF5A9B8, 0xFFFFFF, 0xF5A9B8, 0x5BCEFA],
      shape: GradientShape.radial,
      angle: 180,
    );
    expect(behind(tester, page), chosen);

    // Leaving asks first.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();

    refuse = "E0A00";
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    expect(page, findsOneWidget);
    expect(MemoryState.A.background.value, isNull);
    refuse = "";
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(MemoryState.A.background.value, chosen);
    final sent = server.calls.lastWhere((c) => c.uri.path == "/background");
    expect(sent.method, "PUT");
    expect(
      Background.read((sent.body["background"] as Background).toJson()),
      chosen,
    );
    expect(app(tester), chosen);
  });

  testWidgets("an alter gets one in the editor", (tester) async {
    final alter = (await tester.runAsync(
      () => NetworkInterface.requestAltersList(null),
    ))!.alters.first;
    await open(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              settings: RouteSettings(
                arguments: EditAlterArguments(instance: alter),
              ),
              builder: (_) => EditAlterPage(),
            ),
          ),
          child: const Text("Edit"),
        ),
      ),
    );
    await tester.tap(find.text("Edit"));
    await tester.pumpAndSettle();
    expect(find.text("The one of the app"), findsOneWidget);
    await tester.tap(find.text("Background"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Color"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Use it"));
    await tester.pumpAndSettle();
    expect(find.text("A color"), findsOneWidget);
    final chosen = behind(tester, find.byType(EditAlterPage))!;
    expect(chosen.type, BackgroundType.color);
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    final sent = server.calls.lastWhere((c) => c.method == "PATCH");
    expect("${sent.body}", contains("${chosen.toJson()}"));
  });

  testWidgets("friends see those that are shown to them", (tester) async {
    final page = find.byType(SharedSystemPage);
    MemoryState.A.background.value = red.withDim(10);
    shared["background"] = sky.withImage("https://example.com/a.gif").toJson();
    await open(
      tester,
      SharedSystemPage(
        person: Person(id: id(2), name: "gil"),
      ),
    );
    expect(behind(tester, page)!.image, "https://example.com/a.gif");
    await tester.tap(find.text("View alters"));
    await tester.pumpAndSettle();
    // Each alter their own, or else the one of the account.
    for (final (name, type) in [
      ("Alter 11", BackgroundType.color),
      ("Alter 12", BackgroundType.image),
    ]) {
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(behind(tester, find.byType(SimplePage).last)!.type, type);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    tester.takeException();
  });

  testWidgets("a preview doesn't show what is hidden", (tester) async {
    MemoryState.A.background.value = red;
    await open(
      tester,
      SharedSystemPage(
        person: Person(id: id(1), name: "me"),
        groups: const [],
      ),
    );
    expect(behind(tester, find.byType(SharedSystemPage)), usualBackground);
  });

  testWidgets("signing out forgets it", (tester) async {
    MemoryState.A.background.value = red;
    await tester.pumpWidget(const MaterialApp());
    await tester.runAsync(leaveAccount);
    expect(MemoryState.A.background.value, isNull);
  });
}
