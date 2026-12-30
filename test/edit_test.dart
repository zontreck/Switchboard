import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/friends.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/color_list.dart';
import 'package:switchboard/pages/editAlter.dart';
import 'package:switchboard/pages/mainPage.dart';
import 'package:switchboard/pages/organize.dart';
import 'package:switchboard/pages/profile.dart';
import 'package:switchboard/pages/settings_categories/editFields.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/payloads.dart';

import 'support.dart';

/// As [FakeServer.system], but it remembers changes to alters and fields.
FakeServer remembering() {
  final js =
      json.decode(File("test/fixtures/system.json").readAsStringSync())
          as Map<String, dynamic>;
  final fields = js["/fields"]["data"] as List;
  fields.add({
    "id": "11111111-1111-4111-8111-000000000001",
    "name": "Role",
    "type": 0,
    "order": 3,
  });
  final alters = js["/alters"]["data"]["alters"] as List;
  Map<String, dynamic> group(String id, String kind, String name, Map all) => {
    "id": id,
    "kind": kind,
    "name": name,
    "all": {...all},
    "alters": <String, dynamic>{},
  };
  final access = [
    group("g1", "friends", "Friends", {"visible": true, "name": true}),
    group("g2", "everyone", "Everyone", {}),
    group("g3", "custom", "Close", {"name": false}),
  ];
  js["/groups"] = {...js["/fields"] as Map, "path": "/groups", "data": access};
  return FakeServer((c) {
    var path = c.uri.path;
    if (path == "/fronting") path = "$path?${c.uri.query}";
    if (c.method == "GET" && js[path] != null) return (200, js[path]);
    Object? data;
    final [_, kind, ...rest] = path.split("/");
    if (kind == "groups") {
      final group = access.firstWhere((g) => g["id"] == rest.first);
      final sent = json.decode(json.encode(c.body))["alters"] as Map;
      for (final MapEntry(key: id, value: rules) in sent.entries) {
        final own = (group["alters"] as Map)[id] ??= <String, dynamic>{};
        (rules as Map).forEach(
          (k, v) => v == null ? own.remove(k) : own[k] = v,
        );
      }
      data = group;
    }
    final list = kind == "alter" ? alters : fields;
    if (kind == "alter" || kind == "field") {
      final id = rest.first;
      final body = c.body is Map ? json.decode(json.encode(c.body)) : null;
      if (c.method == "DELETE") {
        list.removeWhere((e) => e["id"] == id);
      } else if (kind == "field") {
        final made = id == "new";
        data = {
          ...body,
          "id": made ? "11111111-1111-4111-8111-000000000002" : id,
        };
        made
            ? list.add(data)
            : list[list.indexWhere((e) => e["id"] == id)] = data;
      } else {
        final sent = body["alter"] ?? body;
        final i = list.indexWhere((e) => e["id"] == id);
        data = list[i] = {...list[i] as Map, ...sent as Map};
      }
    }
    return (
      200,
      {
        "success": true,
        "path": path,
        "type": c.method,
        "id": "11111111-1111-4111-8111-111111111111",
        "reason": "",
        "data": ?data,
      },
    );
  });
}

void main() {
  late FakeServer server;

  tearDown(() => MemoryState.A.reset());

  Future<void> open(WidgetTester tester, Size size, Widget page) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    MemoryState.A.disableGlowAnimations = true;
    Atlantis.A = Atlantis(
      dio: FakeServer(
        (_) => (200, {"access_token": "a", "refresh_token": "r"}),
      ).dio,
      store: MemoryStore("r"),
    );
    server = remembering();
    NetworkInterface.dio = server.dio;
    NetworkCaches.invalidate();
    await tester.pumpWidget(
      MaterialApp(
        theme: getApplicationTheme(),
        localizationsDelegates: widgetPackages,
        home: page,
        routes: {"/editAlter": (_) => const EditAlterPage()},
      ),
    );
    await tester.pumpAndSettle();
  }

  const phone = Size(390, 1600), desktop = Size(1440, 900);

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Iterable<Call> changes() => server.calls.where((c) => c.method != "GET");

  group("permission groups", () {
    Finder tag(String name) => find.widgetWithText(InputChip, name);

    /// What was sent for each group.
    Map<String, dynamic> sent() => {
      for (final c in changes())
        if (c.uri.path.startsWith("/groups/"))
          c.uri.path.substring(8):
              (json.decode(json.encode(c.body))["alters"] as Map).values.single,
    };

    Future<void> edit(WidgetTester tester) async {
      await open(tester, phone, const AccountPage());
      await tap(tester, find.text("Atlas"));
      await tap(tester, find.byTooltip("Edit"));
    }

    testWidgets("can be left and joined, once it is saved", (tester) async {
      await edit(tester);
      expect(tag("Friends"), findsOneWidget);
      expect(tag("Close"), findsNothing);
      await tap(
        tester,
        find.descendant(of: tag("Friends"), matching: find.byTooltip("Remove")),
      );
      expect(find.text("Nobody else can see this alter."), findsOneWidget);
      await tap(tester, find.byTooltip("Add permission groups"));
      await tap(tester, find.widgetWithText(CheckboxListTile, "Close"));
      await tap(tester, find.widgetWithText(CheckboxListTile, "Everyone"));
      await tap(tester, find.text("Done"));
      expect(tag("Close"), findsOneWidget);
      expect(changes(), isEmpty);

      await tap(tester, find.text("Save"));
      expect(sent(), {
        "g1": {"visible": false},
        "g2": {"visible": true, "name": true, "avatar": true},
        // The name is refused for all in this one.
        "g3": {"visible": true, "avatar": true},
      });
    });

    testWidgets("stay as they are if only something else changes", (
      tester,
    ) async {
      await edit(tester);
      await tester.enterText(find.widgetWithText(TextField, "Name"), "Atlas 2");
      await tester.pumpAndSettle();
      await tap(tester, find.text("Save"));
      expect(changes(), isNotEmpty);
      expect(sent(), isEmpty);
    });

    testWidgets("ask before a change is lost", (tester) async {
      await edit(tester);
      await tap(
        tester,
        find.descendant(of: tag("Friends"), matching: find.byTooltip("Remove")),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text("Leave without saving?"), findsOneWidget);
      await tap(tester, find.text("Leave"));
      expect(find.byType(EditAlterPage), findsNothing);
      expect(changes(), isEmpty);
    });

    test("leaving one takes back what it allowed, not what it refused", () {
      const group = AccessGroup(
        id: "g",
        name: "Close",
        alters: {
          "a": {"visible": true, "name": true, "front": false},
        },
      );
      expect(group.shows("a"), isTrue);
      expect(group.shows("b"), isFalse);
      expect(group.putting("a", false), {"visible": null, "name": null});
    });

    test("coming back brings back what was set for them", () {
      const group = AccessGroup(
        id: "g",
        name: "Friends",
        all: {"visible": true, "name": true},
        alters: {
          "a": {"visible": false, "name": false},
        },
      );
      expect(group.shows("a"), isFalse);
      expect(group.putting("a", true), {"visible": null});
    });
  });

  group("folders", () {
    testWidgets("are below everything else in a profile", (tester) async {
      await open(tester, phone, const AccountPage());
      await tap(tester, find.text("Atlas"));
      Finder within(Finder f) =>
          find.descendant(of: find.byType(AlterProfile), matching: f);
      final chips = tester.getTopLeft(within(find.byType(Chip)).first).dy;
      for (final text in within(find.byType(Text)).evaluate()) {
        final box = text.renderObject! as RenderBox;
        final inChip = text.findAncestorWidgetOfExactType<Chip>() != null;
        if (!inChip) {
          expect(box.localToGlobal(Offset.zero).dy, lessThan(chips));
        }
      }
    });

    Finder row(String name) => find
        .ancestor(of: find.text(name), matching: find.byType(MergeSemantics))
        .first;
    bool ticked(WidgetTester tester, String name) => tester
        .widget<Checkbox>(
          find.descendant(of: row(name), matching: find.byType(Checkbox)),
        )
        .value!;

    testWidgets("are a tree to tick", (tester) async {
      await open(tester, phone, const AccountPage());
      await tap(tester, find.text("Atlas"));
      await tap(tester, find.byTooltip("Edit"));
      expect(find.byType(Checkbox), findsNothing);
      await tap(tester, find.text("Folders"));
      expect(find.byType(Checkbox), findsNWidgets(5));
      double x(String name) => tester.getTopLeft(find.text(name)).dx;
      expect(x("Greenhouse"), greaterThan(x("Garden house")));
      expect(x("Night shift"), x("Garden house"));
      expect(ticked(tester, "Garden house"), isTrue);
      expect(ticked(tester, "little"), isFalse);

      await tap(tester, find.text("little"));
      await tap(
        tester,
        find.descendant(
          of: row("Garden house"),
          matching: find.byType(Checkbox),
        ),
      );
      expect(ticked(tester, "little"), isTrue);
      // The arrow only collapses, and says what is ticked in there.
      await tap(tester, find.text("Greenhouse"));
      await tap(tester, find.byTooltip("Collapse Garden house"));
      expect(find.text("Greenhouse"), findsNothing);
      expect(find.text("1 ticked inside"), findsOneWidget);
      expect(ticked(tester, "Garden house"), isFalse);
      await tap(tester, find.byTooltip("Expand Garden house"));
      expect(ticked(tester, "Greenhouse"), isTrue);
      await tap(tester, find.text("Greenhouse"));
      // Still so after looking elsewhere.
      await tap(tester, find.text("Bio"));
      await tap(tester, find.text("Folders").last);
      expect(ticked(tester, "Garden house"), isFalse);
      await tap(tester, find.text("Save"));
      final paths = [for (final c in changes()) "${c.method} ${c.uri.path}"];
      expect(paths, contains(contains("0d991444-2aea-45b7-bfdc-774f443a1add")));
      expect(paths.where((p) => p.startsWith("PUT /folder/")), hasLength(1));
    });

    for (final glass in [false, true]) {
      testWidgets("stay readable, and can be searched, glass: $glass", (
        tester,
      ) async {
        MemoryState.A.glassTheme = glass;
        addTearDown(() => MemoryState.A.glassTheme = false);
        tester.view
          ..physicalSize = const Size(320, 500)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final chosen = <String>{};
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CustomScrollView(
                slivers: [
                  FolderChecks(
                    organization: Organization(
                      folders: [
                        for (var i = 0; i < 12; i++)
                          AlterGroup(
                            kind: GroupKind.folder,
                            id: "$i",
                            name: "Folder $i with quite a long name to read",
                            parent: i == 0 ? null : "${i - 1}",
                          ),
                      ],
                    ),
                    chosen: chosen,
                    collapsed: {},
                    onChanged: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        expect(tester.takeException(), null);
        double y(String name) =>
            tester.getTopLeft(find.textContaining("$name with")).dy;
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
        await tester.pumpAndSettle();
        // The first ones stay at the top, one after the other.
        expect(y("Folder 0"), inInclusiveRange(0, 30));
        expect(y("Folder 1"), greaterThan(y("Folder 0")));
        expect(y("Folder 3"), greaterThan(y("Folder 1")));
        expect(y("Folder 11"), greaterThan(y("Folder 3")));
        expect(
          tester.getSize(find.textContaining("Folder 11 with")).width,
          greaterThan(120),
        );
        expect(tester.takeException(), null);
        // Collapsing one that stays at the top keeps it in sight.
        await tester.tap(find.byTooltip(RegExp("Collapse Folder 1 ")));
        await tester.pumpAndSettle();
        expect(y("Folder 1"), inInclusiveRange(0, 450));
        expect(find.textContaining("Folder 2 with"), findsNothing);
        await tester.tap(find.byTooltip(RegExp("Expand Folder 1 ")));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 2000));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), "nothing like it");
        await tester.pump();
        expect(find.text("Nothing matches that."), findsOneWidget);
        await tester.enterText(find.byType(TextField), "11");
        await tester.pump();
        await tester.tap(find.byType(Checkbox));
        expect(chosen, {"11"});
      });
    }
  });

  testWidgets("editing has the fields of everybody, and one's own, apart", (
    tester,
  ) async {
    await open(tester, phone, const AccountPage());
    await tap(tester, find.text("Atlas"));
    await tap(tester, find.byTooltip("Edit"));
    Finder field(String name) => find.byWidgetPredicate(
      (w) => w is AlterFieldData && w.field.fieldName == name,
    );
    expect(field("Description"), findsOneWidget);
    expect(field("Role"), findsNothing);
    await tap(tester, find.text("Custom fields"));
    expect(field("Description"), findsNothing);
    expect(field("Role"), findsOneWidget);
    await tester.enterText(find.byType(TextField), "gardener");
    await tester.pump();
    await tap(tester, find.text("Bio"));
    await tap(tester, find.text("Custom fields"));
    expect(find.text("gardener"), findsOneWidget);
    await tap(tester, find.text("Save"));
    expect(
      utf8.decode(base64.decode(changes().first.body["alter"]["fields"])),
      contains("gardener"),
    );
  });

  group("saving an alter shows them", () {
    Future<void> rename(WidgetTester tester, String to) async {
      await tester.enterText(find.widgetWithText(TextField, "Name"), to);
      await tester.pump();
      await tap(tester, find.text("Save"));
    }

    void shows(String name) {
      expect(find.byType(EditAlterPage), findsNothing);
      expect(
        find.descendant(
          of: find.byType(AlterProfile),
          matching: find.text(name),
        ),
        findsOneWidget,
      );
    }

    testWidgets("from their profile", (tester) async {
      await open(tester, phone, const AccountPage());
      await tap(tester, find.text("Echo"));
      await tap(tester, find.byTooltip("Edit"));
      await rename(tester, "Echo the second");
      shows("Echo the second");
      // One step back is the list.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(AlterProfile), findsNothing);
      expect(find.text("Echo the second"), findsOneWidget);
    });

    testWidgets("from the list", (tester) async {
      await open(tester, phone, const AccountPage());
      await tester.longPress(find.text("Echo"));
      await tester.pumpAndSettle();
      await tap(tester, find.text("Edit"));
      await rename(tester, "Echo the second");
      shows("Echo the second");
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(AlterProfile), findsNothing);
      expect(find.byType(AccountPage), findsOneWidget);
    });

    testWidgets("next to the grid on a computer", (tester) async {
      await open(tester, desktop, const AccountPage());
      await tester.longPress(find.text("Echo"));
      await tester.pumpAndSettle();
      await tap(tester, find.text("Edit"));
      await rename(tester, "Echo the second");
      shows("Echo the second");
      expect(find.byType(GridView), findsOneWidget);
    });

    testWidgets("but not after deleting them", (tester) async {
      await open(tester, phone, const AccountPage());
      await tap(tester, find.text("Echo"));
      await tap(tester, find.byTooltip("Edit"));
      await tap(tester, find.text("Delete"));
      await tap(tester, find.widgetWithText(FilledButton, "Delete"));
      expect(find.byType(EditAlterPage), findsNothing);
      expect(find.byType(AlterProfile), findsNothing);
      expect(find.text("Echo"), findsNothing);
      expect(find.text("Juniper"), findsOneWidget);
    });
  });

  group("fields", () {
    testWidgets("can be added with their type", (tester) async {
      await open(tester, phone, const EditFieldsPage());
      expect(find.text("Color · Built in"), findsOneWidget);
      await tap(tester, find.text("New field"));
      await tap(tester, find.text("Add"));
      expect(find.text("A field needs a name."), findsOneWidget);
      await tester.enterText(find.byType(TextField), " Birthday ");
      await tap(tester, find.text("Date"));
      await tap(tester, find.text("Add"));
      final made = changes().single;
      expect(made.uri.path, "/field/new");
      expect(
        [made.body["name"], made.body["type"], made.body["order"]],
        ["Birthday", 3, 4],
      );
      expect(find.byType(EditFieldPage), findsNothing);
      expect(find.text("Birthday"), findsOneWidget);
    });

    testWidgets("are saved in the order they are dragged to", (tester) async {
      await open(tester, phone, const EditFieldsPage());
      final handles = find.byIcon(Icons.drag_handle);
      final from = tester.getCenter(handles.at(3));
      final to = tester.getCenter(handles.first);
      final finger = await tester.startGesture(from);
      for (var i = 1; i <= 10; i++) {
        await finger.moveTo(
          Offset.lerp(from, to - const Offset(0, 20), i / 10)!,
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await finger.up();
      await tester.pumpAndSettle();
      // Saving draws nothing, so settling doesn't wait for it.
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        [for (final c in changes()) (c.body["name"], c.body["order"])],
        [("Role", 0), ("Description", 1), ("Color", 2), ("Pronouns", 3)],
      );
    });

    testWidgets("ask before a type that loses what is there", (tester) async {
      await open(tester, phone, const EditFieldsPage());
      await tap(tester, find.text("Role"));
      await tap(tester, find.text("Long text"));
      expect(find.text("What is filled in now won't fit"), findsNothing);
      await tap(tester, find.text("Number"));
      expect(find.text("What is filled in now won't fit"), findsOneWidget);
      await tap(tester, find.text("Save"));
      await tap(tester, find.text("Cancel"));
      expect(changes(), isEmpty);
      await tap(tester, find.text("Save"));
      await tap(tester, find.text("Change"));
      expect(changes().single.body["type"], 4);
      expect(find.byType(EditFieldPage), findsNothing);
    });

    testWidgets("can be a list of colors", (tester) async {
      await open(tester, phone, const EditFieldsPage());
      await tap(tester, find.text("New field"));
      await tester.enterText(find.byType(TextField), "Flag");
      await tap(tester, find.text("List of colors"));
      await tap(tester, find.text("Add"));
      expect(changes().single.body["type"], 6);
      expect(find.text("List of colors"), findsOneWidget);
    });

    testWidgets("can be deleted, unless they are built in", (tester) async {
      await open(tester, phone, const EditFieldsPage());
      await tap(tester, find.text("Pronouns"));
      expect(find.text("Built in"), findsOneWidget);
      expect(find.text("Delete"), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, find.text("Role"));
      await tap(tester, find.text("Delete"));
      await tap(tester, find.widgetWithText(FilledButton, "Delete"));
      expect(changes().single.method, "DELETE");
      expect(find.text("Role"), findsNothing);
    });

    testWidgets("ask before losing changes", (tester) async {
      await open(tester, phone, const EditFieldsPage());
      await tap(tester, find.text("Role"));
      await tester.enterText(find.byType(TextField), "Job");
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, find.text("Leave"));
      expect(find.byType(EditFieldPage), findsNothing);
      expect(changes(), isEmpty);
    });
  });

  testWidgets("long text wraps, but stays one line", (tester) async {
    final text = TextEditingController(text: "Al");
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WrappingField(
            controller: text,
            decoration: const InputDecoration(labelText: "Name"),
            onChanged: (_) {},
          ),
        ),
      ),
    );
    final box = find.byType(TextField);
    final before = tester.getSize(box).height;
    await tester.enterText(box, "a long name\nthat goes on " * 12);
    await tester.pump();
    expect(tester.getSize(box).height, greaterThan(before * 1.5));
    expect(text.text, isNot(contains("\n")));
    expect(text.text, startsWith("a long name that goes on"));
  });

  group("a list of colors", () {
    const red = [255, 255, 0, 0], green = [255, 0, 255, 0];
    const blue = [255, 0, 0, 255], black = [255, 0, 0, 0];
    ColorList of(dynamic data) => ColorList.read({"type": 5, "data": data});

    test("is read, also from what was there before", () {
      final both = [
        [
          red,
          [...green, "Moss"],
        ],
        [blue],
      ];
      expect(of(both).toJson(), {"data": both});
      final named = {"data": both, "names": true};
      expect(ColorList.read(named).toJson(), named);
      // One color, and a list from before there were rows.
      expect(of(red).toJson()["data"], [
        [red],
      ]);
      expect(of([red, blue]).toJson()["data"], [
        [red, blue],
      ]);
      expect(
        of([
          [],
          [
            red,
            "x",
            [1, 2],
          ],
          7,
        ]).toJson()["data"],
        [
          [red],
        ],
      );
      for (final nothing in [
        null,
        "text",
        [],
        [[]],
        [0, 0, 0, 0],
      ]) {
        expect(of(nothing).rows, isEmpty);
      }
    });

    test("can be split and joined", () {
      final list = of([red, green, blue]);
      final [r, g, b] = list.rows.single;
      List<List<ListedColor>> rows() => list.rows;
      list.setStart(g, true);
      expect(rows(), [
        [r],
        [g, b],
      ]);
      list.setStart(g, true);
      expect(rows(), hasLength(2));
      list.move(r, list.rows[1]);
      expect(rows(), [
        [g, b, r],
      ]);
      list.move(b, null);
      expect(rows(), [
        [g, r],
        [b],
      ]);
      list.setStart(b, false);
      list.setStart(g, false);
      expect(rows(), [
        [g, r, b],
      ]);
      list.move(g, list.rows[0], 2);
      expect(rows(), [
        [r, b, g],
      ]);
    });

    test("has names and codes", () {
      expect(colorCode(const Color(0xFFFF0000)), "#FF0000");
      expect(colorCode(const Color(0x800000FF)), "#0000FF80");
      for (final (color, name) in [
        (0xFFFF00FF, "pink"),
        (0xFFFFFFFF, "white"),
        (0xFF000000, "black"),
        (0xFFE40000, "red"),
        (0xFF440088, "purple"),
        (0xFF24408E, "blue"),
        (0xFF732982, "purple"),
        (0xFF800080, "purple"),
        (0xFF5BCEFA, "light blue"),
        (0xFFF5A9B8, "pink"),
        (0xFF613915, "brown"),
        (0xFFFF8C00, "orange"),
        (0xFFFFED00, "yellow"),
        (0xFF008026, "green"),
        (0xFF808080, "gray"),
        (0xFF000050, "dark blue"),
      ]) {
        expect(usualName(Color(color)), name);
      }
    });

    testWidgets("looks as chosen, and goes on below if it is long", (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(210, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(() => MemoryState.A.roundedBorder = true);
      final colors = ColorList.read({
        "data": [
          [red, green, blue, black, red, green, blue],
          [
            [...black, "Night"],
            red,
          ],
        ],
        "names": true,
      });
      for (final style in ColorListStyle.values) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: ColorRows(colors, style: style)),
          ),
        );
        final boxes = [
          for (final e in find.byType(Tooltip).evaluate())
            tester.getRect(find.byWidget(e.widget)),
        ];
        expect(boxes, hasLength(9));
        final gap = style == ColorListStyle.joined ? 0 : 8;
        expect(boxes[1].left - boxes[0].right, gap);
        expect({for (final b in boxes) b.top}, hasLength(3));
        expect(boxes.map((b) => b.right).every((r) => r <= 210), isTrue);
        // The second row starts below, even if there is room.
        expect((boxes[7].left, boxes[7].top > boxes[6].top), (0, true));
        expect(
          find.text("red, green, blue, black, red, green, blue"),
          findsOneWidget,
        );
        expect(find.text("Night, red"), findsOneWidget);
        expect(tester.takeException(), null);
      }
      expect(ColorListStyle.system.radius, greaterThan(0));
      MemoryState.A.roundedBorder = false;
      expect(ColorListStyle.system.radius, 0);
    });

    testWidgets("has its look in the settings", (tester) async {
      SharedPreferences.setMockInitialValues({});
      addTearDown(() => MemoryState.A.colorListStyle = "joined");
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: ColorListSettings()),
          ),
        ),
      );
      expect(ColorListStyle.chosen, ColorListStyle.joined);
      await tap(tester, find.text("Circles"));
      expect(ColorListStyle.chosen, ColorListStyle.circles);
      final saved = MemoryState.A.toJson();
      MemoryState.A.fromJson({}, theme: true);
      expect(ColorListStyle.chosen, ColorListStyle.joined);
      MemoryState.A.fromJson(saved, theme: true);
      expect(ColorListStyle.chosen, ColorListStyle.circles);
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
      testWidgets("can be filled and arranged, ${platform.name}", (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        tester.view
          ..physicalSize = phone
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final field = ServerField(
          fieldID: UUID.v4(),
          fieldName: "Flag",
          fieldType: ServerFieldType.ColorList,
          sortOrder: 0,
        );
        final alter = Alter.decode(
          (json.decode(File("test/fixtures/system.json").readAsStringSync())
                  as Map)["/alters"]["data"]["alters"][0]
              as Map<String, dynamic>,
        );
        Map saved() => alter.getDataByFieldID(field.fieldID).data;
        alter.addOrUpdateField(
          ServerFieldData(id: field.fieldID, data: {"type": 1, "data": red}),
        );
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: widgetPackages,
            home: Scaffold(
              body: SingleChildScrollView(
                child: AlterFieldData(
                  field: field,
                  alter: alter,
                  onChanged: () {},
                ),
              ),
            ),
          ),
        );
        Finder swatch(String code) => find.byWidgetPredicate(
          (w) =>
              w is Semantics && (w.properties.label ?? "").endsWith("#$code"),
        );
        Future<void> pick(String hex, {bool split = false}) async {
          await tester.enterText(find.byType(EditableText).last, hex);
          await tester.pump();
          if (split) await tap(tester, find.text("Start a new row here"));
          await tap(tester, find.text("Choose"));
        }

        Future<void> drag(Finder what, Finder to) async {
          final from = tester.getCenter(what);
          final end = tester.getCenter(to);
          final finger = await tester.startGesture(from);
          await tester.pump(const Duration(seconds: 1));
          for (var i = 1; i <= 10; i++) {
            await finger.moveTo(Offset.lerp(from, end, i / 10)!);
            await tester.pump(const Duration(milliseconds: 20));
          }
          await finger.up();
          await tester.pumpAndSettle();
        }

        // What was there is kept, and gets others next to it.
        await tap(tester, find.byTooltip("Add a color to this row"));
        await pick("FF00FF00");
        await tap(tester, find.text("New row"));
        expect(find.text("Start a new row here"), findsNothing);
        await pick("FF0000FF");
        expect(saved(), {
          "type": 5,
          "data": [
            [red, green],
            [blue],
          ],
        });

        await drag(swatch("0000FF"), swatch("FF0000"));
        expect(saved()["data"], [
          [blue, red, green],
        ]);
        await drag(swatch("0000FF"), swatch("00FF00"));
        expect(saved()["data"], [
          [red, green, blue],
        ]);
        await drag(swatch("FF0000"), find.text("New row"));
        expect(saved()["data"], [
          [green, blue],
          [red],
        ]);
        await drag(
          swatch("00FF00"),
          find.byTooltip("Add a color to this row").last,
        );
        expect(saved()["data"], [
          [blue],
          [red, green],
        ]);

        await tap(tester, swatch("00FF00"));
        await tester.enterText(find.byType(TextField).first, " Moss ");
        await tap(tester, find.text("Start a new row here"));
        await tap(tester, find.text("Choose"));
        await tap(tester, find.text("List the names too"));
        expect(saved(), {
          "type": 5,
          "data": [
            [blue],
            [red],
            [
              [...green, "Moss"],
            ],
          ],
          "names": true,
        });
        await tap(tester, swatch("FF0000"));
        await tap(tester, find.text("Remove"));
        await tap(tester, swatch("0000FF"));
        await tap(tester, find.text("Cancel"));
        expect(saved()["data"], [
          [blue],
          [
            [...green, "Moss"],
          ],
        ]);
        expect(tester.takeException(), null);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  });
}
