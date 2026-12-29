import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/editAlter.dart';
import 'package:switchboard/pages/mainPage.dart';
import 'package:switchboard/pages/profile.dart';
import 'package:switchboard/pages/settings_categories/editFields.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/network.dart';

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
  return FakeServer((c) {
    var path = c.uri.path;
    if (path == "/fronting") path = "$path?${c.uri.query}";
    if (c.method == "GET" && js[path] != null) return (200, js[path]);
    Object? data;
    final [_, kind, ...rest] = path.split("/");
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

  group("folders and tags", () {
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

    testWidgets("are found with a search, and added", (tester) async {
      await open(tester, phone, const AccountPage());
      await tap(tester, find.text("Atlas"));
      await tap(tester, find.byTooltip("Edit"));
      final before = tester.widgetList(find.byType(InputChip)).length;
      expect(find.widgetWithText(InputChip, "little"), findsNothing);

      await tap(tester, find.byTooltip("Add folders and tags"));
      expect(find.byType(CheckboxListTile), findsNWidgets(5));
      final search = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      // A folder is also found by the one that it is in.
      await tester.enterText(search, "garden");
      await tester.pump();
      expect(find.byType(CheckboxListTile), findsNWidgets(2));
      await tester.enterText(search, "nothing like it");
      await tester.pump();
      expect(find.text("Nothing matches that."), findsOneWidget);
      await tester.enterText(search, "#LITT");
      await tester.pump();
      await tap(tester, find.byType(CheckboxListTile));
      await tap(tester, find.text("Done"));

      expect(find.widgetWithText(InputChip, "little"), findsOneWidget);
      expect(find.byType(InputChip), findsNWidgets(before + 1));
      await tap(tester, find.text("Save"));
      expect(
        changes().map((c) => "${c.method} ${c.uri.path}"),
        contains(contains("0d991444-2aea-45b7-bfdc-774f443a1add")),
      );
    });

    testWidgets("can be taken off", (tester) async {
      await open(tester, phone, const AccountPage());
      await tap(tester, find.text("Atlas"));
      await tap(tester, find.byTooltip("Edit"));
      final before = tester.widgetList(find.byType(InputChip)).length;
      expect(before, greaterThan(0));
      await tap(tester, find.byTooltip("Remove").first);
      expect(find.byType(InputChip), findsNWidgets(before - 1));
    });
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
}
