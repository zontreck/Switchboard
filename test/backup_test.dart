import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/backup.dart';
import 'package:switchboard/dart/codecs/any_format.dart';
import 'package:switchboard/dart/codecs/octocon_format.dart';
import 'package:switchboard/dart/codecs/switchboard_format.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/dart/job.dart';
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
  Map<String, dynamic>? discord;

  /// What the server says at /groups and /friends, or null for an older one.
  Object? groups, friends;

  setUp(() {
    discord = {"tag": "pack 🦊", "tag_on": false, "show_pronouns": true};
    groups = <Object>[];
    friends = <String, dynamic>{};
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
      if (c.uri.path == "/discord/settings") {
        return (
          200,
          {
            "success": discord != null,
            "reason": discord == null ? "E1A04" : "",
            "data": discord,
          },
        );
      }
      if (c.uri.path == "/groups" || c.uri.path == "/friends") {
        final data = c.uri.path == "/groups" ? groups : friends;
        if (data == null) return (400, "Invalid Request");
        return (200, {"success": true, "reason": "", "data": data});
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

  final all = {...ImageCollection.values};
  Map<String, dynamic> sent() =>
      server.calls.lastWhere((c) => c.uri.path == "/import").body
          as Map<String, dynamic>;

  test("the Discord settings are exported and sent back", () async {
    for (final settings in [
      discord,
      {"tag": "", "tag_on": true, "show_pronouns": false},
      null, // An older server, or an older file.
    ]) {
      discord = settings;
      final (file, _) = await Backup.read(Job());
      expect(file.data["discord"], settings);
      expect(file.data.containsKey("discord"), settings != null);
      for (final kind in ExportKind.values) {
        final bytes = await Backup.encode(file, kind);
        final back = (await Backup.decode(bytes) as SwitchboardImport).data;
        expect(back.data["discord"], settings);
        await Backup.write(back, Job(), replace: true);
        expect(sent()["data"]["discord"], settings);
      }
    }
  });

  test("backgrounds are exported, and their images move along", () async {
    Map<String, dynamic> image(String owner, String name) => {
      "type": "image",
      "image": "$CDN_URL/files/images/$owner/$name",
      "fit": "tile",
      "dim": 20,
    };
    const color = {
      "type": "color",
      "colors": ["#102030"],
      "dim": 0,
    };
    final system = server.answer;
    server.answer = (c) {
      final (status, body) = system(c);
      final js = body is Map ? json.decode(json.encode(body)) : body;
      if (c.uri.path == "/user") {
        js["data"]["background"] = {...image(river, two), "image": two};
        js["data"]["bio"] = "Hi ![](${image(river, two)["image"]})";
      }
      if (c.uri.path == "/alters")
        js["data"]["alters"][0]["background"] = color;
      return (status, js);
    };
    final (file, _) = await Backup.read(Job(), embed: all);
    expect(file.data["background"], image(river, two));
    expect(file.data["bio"], "Hi ![](${image(river, two)["image"]})");
    expect(file.data["alters"][0]["background"], color);
    expect(file.data["alters"][1].keys, isNot(contains("background")));
    for (final kind in ExportKind.values) {
      final bytes = await Backup.encode(file, kind);
      final back = (await Backup.decode(bytes) as SwitchboardImport).data;
      MemoryState.A.currentUser.ID = UUID.parse(river);
      await Backup.write(back, Job(), replace: true);
      // One's own go by their name.
      expect(sent()["data"]["background"]["image"], two);
      expect(sent()["data"]["alters"][0]["background"], color);
      MemoryState.A.currentUser.ID = UUID.parse(other);
      await Backup.write(back, Job(), replace: true);
      final name = sent()["data"]["background"]["image"];
      expect(cdn, contains("images/$other/$name"));
      expect(sent()["data"]["bio"], contains("/images/$other/$name"));
    }
  });

  test("groups and friends are exported and sent back", () async {
    final alter = (await NetworkInterface.requestAltersList(
      null,
    )).alters.first.id;
    Map<String, dynamic> group(Map<String, Object> rules, [Object? alters]) => {
      "id": two,
      "kind": "friends",
      "name": "Friends",
      "all": rules,
      "alters": alters,
    };
    groups = [
      // Neither the field nor the alter are there any more.
      group(
        {"visible": true, "count": false, one: true},
        {
          "$alter": {"name": false},
          one: {"visible": false},
        },
      ),
    ];
    friends = {
      "friends": [
        {
          "id": one,
          "name": "ann",
          "since": 5,
          "groups": [two],
        },
      ],
      "incoming": [
        {"id": river, "name": "x", "sent": 1},
      ],
      "imported": [
        {"id": two, "name": "bob", "groups": <String>[]},
      ],
    };
    final wanted = (
      [
        group(
          {"visible": true, "count": false},
          {
            "$alter": {"name": false},
          },
        ),
      ],
      [
        {
          "id": one,
          "name": "ann",
          "groups": [two],
        },
        {"id": two, "name": "bob", "groups": <String>[]},
      ],
    );
    final (file, _) = await Backup.read(Job());
    for (final kind in ExportKind.values) {
      final bytes = await Backup.encode(file, kind);
      final back = (await Backup.decode(bytes) as SwitchboardImport).data;
      await Backup.write(back, Job(), replace: false);
      final data = sent()["data"];
      expect(data["groups"], wanted.$1);
      expect(data["friends"], wanted.$2);
    }

    groups = friends = null;
    final (older, _) = await Backup.read(Job());
    expect(older.data.keys, isNot(contains("groups")));
    expect(older.data.keys, isNot(contains("friends")));
  });

  test("an export has everything, and links to the images", () async {
    final job = Job(Backup.readSteps({}));
    final heard = <String>{};
    job.addListener(() => heard.addAll([for (final s in job.steps) s.detail]));
    final (file, missing) = await Backup.read(job);
    expect(missing, 0);
    expect(file.userName, "river");
    expect(file.count("alters"), greaterThan(2));
    expect(file.count("folders"), greaterThan(0));
    expect(file.count("fronting"), greaterThan(0));
    expect(server.calls.where((c) => c.uri.path.contains("/files/")), isEmpty);

    // What the server has as a name only is a link too.
    final [juniper, wren, ...] = file.data["alters"] as List;
    expect(
      juniper["banner"],
      Images.urlOf(ImageCollection.images, river, "seed-banner"),
    );
    expect(
      juniper["avatar"],
      Images.urlOf(ImageCollection.images, river, "seed-av-0"),
    );
    expect(wren["banner"], "");
    final js = json.decode(utf8.decode(file.toJson()));
    expect(js["images"], [
      {
        "collection": "avatars",
        "name": one,
        "url": Images.urlOf(ImageCollection.avatars, river, one),
      },
      {
        "collection": "images",
        "name": two,
        "url": Images.urlOf(ImageCollection.images, river, two),
      },
    ]);
    for (final kind in ExportKind.values) {
      final bytes = await Backup.encode(file, kind);
      final back = (await Backup.decode(bytes) as SwitchboardImport).data;
      expect(back.data, json.decode(json.encode(file.data)));
      expect(back.images, hasLength(2));
      expect(back.embedded, isEmpty);
    }
    // Nothing that gives access to anything.
    expect(utf8.decode(file.toJson()), isNot(contains("token")));

    expect(job.steps.map((s) => s.title), Backup.readSteps({}));
    expect(job.done, 1);
    expect(job.steps.last.detail, "1 avatar, 1 image");
    final alters = file.count("alters");
    expect(heard, containsAll(["$alters of $alters", "$alters alters"]));
    expect(heard, contains(contains("bytes")), reason: "of the front history");
  });

  test(
    "avatars and images are in the file if wanted, each by itself",
    () async {
      for (final c in ImageCollection.values) {
        final job = Job();
        final (file, missing) = await Backup.read(job, embed: {c});
        expect(missing, 0);
        expect(job.steps.last.title, c.title);
        expect(job.steps.last.detail, "1 downloaded, ${gif.length} bytes");
        for (final kind in ExportKind.values) {
          final bytes = await Backup.encode(file, kind);
          final back = (await Backup.decode(bytes) as SwitchboardImport).data;
          expect(back.images, hasLength(2));
          expect(back.embedded.single.collection, c.name);
          expect(back.embedded.single.bytes, gif);
        }
      }
    },
  );

  test("ZIP files have every image, named after whose it is", () async {
    cdn.clear();
    cdn["images/$river/seed-banner"] = gif;
    cdn["images/$river/$two"] = png;
    final system = server.answer;
    server.answer = (c) {
      final reply = system(c);
      if (c.uri.path == "/alters") {
        (reply.$2 as Map)["data"]["alters"][0]["name"] = "Zoë/🦊: x";
      }
      return reply;
    };
    final files = <String, Uint8List>{};
    Future<bool> save(String name, Uint8List bytes, String type) async {
      files[name] = bytes;
      return true;
    }

    Set<String> inside() => {
      for (final bytes in files.values)
        for (final f in ZipDecoder().decodeBytes(bytes, verify: true).files)
          f.name,
    };
    const names = {"Zoë_🦊_ x (seed-banner).gif", "$two.png"};

    final result = await Backup.saveImages(
      ImageCollection.images,
      Job(),
      save: save,
    );
    expect(result, (images: 2, files: 1, missing: 0));
    expect(files.keys.single, matches(r"^switchboard-images-[-\d]+\.zip$"));
    expect(inside(), names);

    // Too much for one file, so there are two.
    files.clear();
    final job = Job(Backup.zipSteps(ImageCollection.images));
    await Backup.saveImages(ImageCollection.images, job, save: save, most: 20);
    expect(files.keys.map((n) => n.substring(n.length - 11)), [
      "-1-of-2.zip",
      "-2-of-2.zip",
    ]);
    expect(inside(), names);
    expect(job.done, 1, reason: "no step of the plan is left over");

    files.clear();
    final none = await Backup.saveImages(
      ImageCollection.avatars,
      Job(),
      save: save,
    );
    expect(none?.images, 0);
    expect(files, isEmpty);
  });

  test("early files, where a banner was only a name, still work", () async {
    final (file, _) = await Backup.read(Job());
    file.data["alters"][0]["banner"] = two;
    await Backup.write(file, Job(), replace: false);
    expect(sent()["data"]["alters"][0]["banner"], two);
    MemoryState.A.currentUser.ID = UUID.parse(other);
    await Backup.write(file, Job(), replace: false);
    expect(
      sent()["data"]["alters"][0]["banner"],
      Images.urlOf(ImageCollection.images, river, two),
    );
  });

  test("into the same account, only lost images are uploaded", () async {
    final (file, _) = await Backup.read(Job(), embed: all);
    cdn.remove("avatars/$river/$one");
    await Backup.write(file, Job(), replace: false);
    expect(cdn.keys, {"images/$river/$two", "avatars/$river/$one"});
    expect(sent()["mode"], "merge");
    // Back to names, as the server had them.
    expect(sent()["data"]["alters"][0]["banner"], "seed-banner");
    expect(sent()["data"]["fronting"], file.data["fronting"]);
  });

  test("into another account, everything refers to its own images", () async {
    final (file, _) = await Backup.read(Job(), embed: all);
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
      await Backup.write(file, Job(), replace: true);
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
    final (file, _) = await Backup.read(Job());
    final result = await Backup.write(
      SwitchboardFormat(file.data, [
        ExportImage("images", "broken", Uint8List.fromList([1, 2, 3])),
      ]),
      Job(),
      replace: false,
    );
    expect(result.badImages, 1);
    expect(result.added, added);
  });

  test("nothing is sent if an image can't be uploaded", () async {
    final (file, _) = await Backup.read(Job(), embed: all);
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
      Backup.write(file, Job(), replace: true),
      throwsA(isA<AtlantisException>()),
    );
    expect(server.calls.where((c) => c.uri.path == "/import"), isEmpty);
  });

  test("nothing is ever asked of Octocon", () async {
    const gone = "https://cdn.octocon.app/avatars/a.png";
    final file =
        await ImportFile.decode(
              utf8.encode(
                json.encode({
                  "format": "ourcana",
                  "members": [
                    {"id": "a", "name": "Ann", "avatarUrl": gone},
                    {
                      "id": "b",
                      "name": "Bo",
                      "avatarUrl": "https://x.test/octocon.png",
                    },
                  ],
                }),
              ),
            )
            as OtherImport;
    expect(file.lostAvatars, 1);
    expect(
      [for (final a in file.data.alters) a.avatarURL],
      ["", "https://x.test/octocon.png"],
    );
    expect(
      await NetworkInterface.migrateImage(ImageCollection.avatars, gone),
      isNull,
    );
    expect(server.calls, isEmpty);
    expect(Images.resolve(river, gone), isNull);
    expect(
      withoutOctoconImages('a ![me]($gone "x") ![b](https://x.test/b.png)'),
      "a me ![b](https://x.test/b.png)",
    );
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
      expect(find.text("Off: the file has links to them"), findsNWidgets(2));
      await tap(tester, "Export as JSON");
      expect(utf8.decode(saved.values.single), isNot(contains('"data":"R0lG')));
      saved.clear();
      await tester.tap(find.text("Put avatars into the file"));
      await tester.pumpAndSettle();
      await tap(tester, "Export as JSON");
      expect(utf8.decode(saved.values.single), contains('"data":"R0lG'));
      await tap(tester, "Export for Switchboard");
      expect(saved.keys.map((n) => n.split(".").last), ["json", "nbt"]);
      expect(find.textContaining("Exported, "), findsWidgets);

      chosen = saved.values.last;
      await open(tester);
      await tap(tester, "Choose a file");
      expect(find.textContaining("river, "), findsOneWidget);
      expect(
        find.textContaining("1 image, 1 link to an image"),
        findsOneWidget,
      );
      await tap(tester, "Add what's missing");
      expect(sent()["mode"], "merge");
      expect(find.text("Add what's missing"), findsNothing);
      expect(
        find.text("Imported 3 alters, 1 front, 2 folders."),
        findsOneWidget,
      );
    });

    testWidgets("saves all avatars as a ZIP file", (tester) async {
      await open(tester, export: true);
      await tap(tester, "Save all avatars as ZIP");
      expect(saved.keys.single, endsWith(".zip"));
      expect(find.text("Saved 1 avatar."), findsOneWidget);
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
          {"id": 1, "name": "Ann", "avatar_url": "https://x.test/a.png"},
        ],
        "fronts": [],
        "tags": [],
      };
      chosen = utf8.encode(json.encode(octocon));
      await open(tester);
      await tap(tester, "Choose a file");
      expect(find.text("Octocon"), findsOneWidget);
      expect(
        find.textContaining("Avatars from Octocon can't be imported"),
        findsOneWidget,
      );
      expect(find.textContaining("1 alter will have none"), findsOneWidget);
      await tap(tester, "Add to my system");
      await tester.pumpAndSettle();
      expect(find.text("Migrating 1"), findsOneWidget);
      expect(server.calls.where((c) => c.method == "DELETE"), isEmpty);
    });
  });
}
