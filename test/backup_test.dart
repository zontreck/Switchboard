import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/backup.dart';
import 'package:switchboard/dart/codecs/any_format.dart';
import 'package:switchboard/dart/codecs/switchboard_format.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/settings_categories/3pSettings.dart';
import 'package:switchboard/pages/settings_categories/exportPage.dart';
import 'package:switchboard/pages/settings_categories/progressDisplayPage.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/network.dart';

import 'support.dart';

final png = base64.decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==",
);
final gif = ascii.encode("GIF89a and so on");

const river = "d2162cd8-d5c0-47e2-acc6-e87be6781e91";
const other = "11111111-2222-4333-8444-555555555555";
const one = "aaaaaaaa-1111-4111-8111-000000000001";
const two = "aaaaaaaa-1111-4111-8111-000000000002";

void main() {
  /// What is on the CDN, by `collection/owner/name`.
  late Map<String, Uint8List> cdn;
  late FakeServer server;
  late Map<String, int> added;
  var refuse = "";

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    refuse = "";
    added = {"alters": 3, "fronting": 1, "fields": 0, "folders": 2, "tags": 0};
    cdn = {"avatars/$river/$one": gif, "images/$river/$two": gif};
    (int, Object) files(Call c) {
      final path = c.uri.path.split("/files/").last;
      if (c.method == "PUT") {
        cdn[path] = Uint8List.fromList(c.body as List<int>);
        return (200, {});
      }
      if (cdn[path] case final bytes?) return (200, bytes);
      if (path.split("/").length == 3) return (404, {"error": "not_found"});
      return (
        200,
        {
          "files": [
            for (final e in cdn.entries)
              if (e.key.startsWith("$path/"))
                {"name": e.key.split("/").last, "size_bytes": e.value.length},
          ],
        },
      );
    }

    Atlantis.A = Atlantis(
      dio: FakeServer(
        (c) => c.uri.path.contains("/files/")
            ? files(c)
            : (200, {"access_token": "a", "refresh_token": "r"}),
      ).dio,
      store: MemoryStore("r"),
    );
    final system = FakeServer.system();
    server = FakeServer((c) {
      if (c.uri.path.contains("/files/")) return files(c);
      if (c.uri.path == "/import") {
        return (
          200,
          {
            "success": refuse.isEmpty,
            "reason": refuse,
            "id": "",
            "data": added,
          },
        );
      }
      return system.answer(c);
    });
    NetworkInterface.dio = server.dio;
    NetworkCaches.invalidate();
    MemoryState.A.currentUser
      ..ID = UUID.parse(river)
      ..Name = "river";
  });
  tearDown(() => MemoryState.A.reset());

  void nothing(String _, [double? _]) {}
  Map<String, dynamic> sent() =>
      server.calls.lastWhere((c) => c.uri.path == "/import").body
          as Map<String, dynamic>;

  test("an export has everything, and an ID for each thing", () async {
    final images = await Backup.allImages();
    cdn.remove("images/$river/$two");
    final (file, missing) = await Backup.read(images, nothing);
    expect(missing, 1);
    expect(file.images.single.bytes, gif);
    expect(file.userName, "river");
    expect(file.count("alters"), greaterThan(2));
    expect(file.count("folders"), greaterThan(0));
    expect(file.count("fronting"), greaterThan(0));
    for (final kind in ExportKind.values) {
      final bytes = await Backup.encode(file, kind);
      final back = (await Backup.decode(bytes) as SwitchboardImport).data;
      expect(back.data, json.decode(json.encode(file.data)));
      expect(back.images.single.bytes, gif);
    }
    // Nothing that gives access to anything.
    expect(utf8.decode(file.toJson()), isNot(contains("token")));
  });

  test("into the same account, only lost images are uploaded", () async {
    final (file, _) = await Backup.read(await Backup.allImages(), nothing);
    cdn.remove("avatars/$river/$one");
    await Backup.write(file, replace: false, progress: nothing);
    expect(cdn.keys, {"images/$river/$two", "avatars/$river/$one"});
    expect(sent()["mode"], "merge");
    expect(sent()["data"], file.data);
  });

  test("into another account, everything refers to its own images", () async {
    final (file, _) = await Backup.read(await Backup.allImages(), nothing);
    final gone = Images.urlOf(ImageCollection.images, river, "gone");
    final field = file.data["fields"][0]["id"];
    file.data["alters"][0]
      ..["avatar"] = Images.urlOf(ImageCollection.avatars, river, one)
      ..["banner"] = two
      ..["fields"] = {
        field: {
          "type": 1,
          "data":
              "![](${Images.urlOf(ImageCollection.images, river, two)}) \"é\" $gone",
        },
      };
    file.data["alters"][1]
      ..["avatar"] = "gone"
      ..["banner"] = "https://elsewhere.example.com/a.png";
    MemoryState.A.currentUser.ID = UUID.parse(other);

    for (var i = 0; i < 2; i++) {
      await Backup.write(file, replace: true, progress: nothing);
      expect(cdn, hasLength(4), reason: "the second time finds the first");
    }
    String moved(String collection) => cdn.keys
        .firstWhere((k) => k.startsWith("$collection/$other/"))
        .split("/")
        .last;
    final [a, b, ...] = sent()["data"]["alters"] as List;
    final banner = moved("images");
    expect(
      a["avatar"],
      Images.urlOf(ImageCollection.avatars, other, moved("avatars")),
    );
    expect(a["banner"], banner);
    expect(
      a["fields"][field]["data"],
      "![](${Images.urlOf(ImageCollection.images, other, banner)}) \"é\" $gone",
    );
    expect(b["avatar"], gone);
    expect(b["banner"], "https://elsewhere.example.com/a.png");
    expect(sent()["mode"], "replace");
  });

  test("a broken image is left out, and the rest goes on", () async {
    final (file, _) = await Backup.read([], nothing);
    final result = await Backup.write(
      SwitchboardFormat(file.data, [
        ExportImage("images", "broken", Uint8List.fromList([1, 2, 3])),
      ]),
      replace: false,
      progress: nothing,
    );
    expect(result.badImages, 1);
    expect(result.added, added);
  });

  test("nothing is sent if an image can't be uploaded", () async {
    final (file, _) = await Backup.read(await Backup.allImages(), nothing);
    MemoryState.A.currentUser.ID = UUID.parse(other);
    Atlantis.A = Atlantis(
      dio: FakeServer(
        (c) => c.uri.path.contains("/files/")
            ? c.method == "PUT"
                  ? (500, {"error": "away"})
                  : (200, {"files": []})
            : (200, {"access_token": "a", "refresh_token": "r"}),
      ).dio,
      store: MemoryStore("r"),
    );
    await expectLater(
      Backup.write(file, replace: true, progress: nothing),
      throwsA(isA<AtlantisException>()),
    );
    expect(server.calls.where((c) => c.uri.path == "/import"), isEmpty);
  });

  group("the page", () {
    final saved = <String, Uint8List>{};
    Uint8List? chosen;

    Future<void> open(WidgetTester tester, {bool export = false}) async {
      if (export) saved.clear();
      tester.view.physicalSize = const Size(390, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: getApplicationTheme(),
          localizationsDelegates: widgetPackages,
          routes: {
            "/settings/3p/migrate": (context) {
              final file =
                  ModalRoute.of(context)!.settings.arguments
                      as OctoconMigrationArguments;
              return Text("Migrating ${file.data.alters.length}");
            },
          },
          home: export
              ? ExportPage(
                  key: UniqueKey(),
                  save: (name, bytes, _) async {
                    saved[name] = bytes;
                    return true;
                  },
                )
              : ThirdPartyImport(key: UniqueKey(), open: () async => chosen),
        ),
      );
      await tester.pumpAndSettle();
    }

    /// The work is done elsewhere, which takes real time. Waits for its end.
    Future<void> tap(WidgetTester tester, String text) async {
      await tester.tap(find.text(text));
      await tester.pump();
      for (
        var i = 0;
        i < 600 && find.byType(LinearProgressIndicator).evaluate().isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets("exports, and imports that again", (tester) async {
      await open(tester, export: true);
      expect(find.textContaining("2 images"), findsOneWidget);
      await tap(tester, "Export as JSON");
      await tap(tester, "Export for Switchboard");
      expect(saved.keys.map((n) => n.split(".").last), ["json", "nbt"]);
      expect(find.textContaining("Exported, "), findsWidgets);

      chosen = saved.values.last;
      await open(tester);
      await tap(tester, "Choose a file");
      expect(find.textContaining("river, "), findsOneWidget);
      await tap(tester, "Add what's missing");
      expect(sent()["mode"], "merge");
      expect(find.text("Add what's missing"), findsNothing);
      expect(
        find.text("Imported 3 alters, 1 front, 2 folders."),
        findsOneWidget,
      );
    });

    testWidgets("asks before it replaces", (tester) async {
      await open(tester, export: true);
      await tap(tester, "Export for Switchboard");
      chosen = saved.values.single;
      await open(tester);
      await tap(tester, "Choose a file");
      await tap(tester, "Replace everything");
      await tester.tap(find.text("Cancel"));
      await tester.pumpAndSettle();
      expect(server.calls.where((c) => c.uri.path == "/import"), isEmpty);

      await tap(tester, "Replace everything");
      refuse = "E0B00";
      await tester.tap(find.widgetWithText(FilledButton, "Replace everything"));
      await tester.pump();
      for (var i = 0; i < 50; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(sent()["mode"], "replace");
      expect(find.textContaining("nothing was imported"), findsOneWidget);
      // The file is still there to try again.
      expect(find.text("Add what's missing"), findsOneWidget);
    });

    testWidgets("says so if a file is something else", (tester) async {
      await open(tester);
      chosen = utf8.encode("{}");
      await tap(tester, "Choose a file");
      expect(find.textContaining("can't be read"), findsOneWidget);
      expect(find.text("Add what's missing"), findsNothing);
    });

    testWidgets("knows the files of other apps", (tester) async {
      final octocon = {
        "user": {
          "id": "u",
          "description": "",
          "fields": [],
          "username": "u",
          "avatar_url": "",
        },
        "alters": [
          {"id": 1, "name": "Ann"},
        ],
        "fronts": [],
        "tags": [],
      };
      chosen = utf8.encode(json.encode(octocon));
      await open(tester);
      await tap(tester, "Choose a file");
      expect(find.text("Octocon"), findsOneWidget);
      await tap(tester, "Add to my system");
      await tester.pumpAndSettle();
      expect(find.text("Migrating 1"), findsOneWidget);
      expect(server.calls.where((c) => c.method == "DELETE"), isEmpty);
    });
  });
}
