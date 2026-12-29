import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/codecs/any_format.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/settings_categories/progressDisplayPage.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/network.dart';

import 'support.dart';

/// Imports from other apps, from the file to what the server is asked to do.
void main() {
  /// As pictures in a ZIP file become.
  final picture =
      "data:application/octet-stream;base64,"
      "${base64.encode(ascii.encode("GIF89a..."))}";
  const me = "d2162cd8-d5c0-47e2-acc6-e87be6781e91";
  late FakeServer server;
  late List<Call> uploads;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MemoryState.A.currentUser.ID = UUID.parse(me);
    uploads = [];
    Atlantis.A = Atlantis(
      dio: FakeServer((c) {
        if (!c.uri.path.contains("/files/")) {
          return (200, {"access_token": "a", "refresh_token": "r"});
        }
        if (c.method == "PUT") uploads.add(c);
        return (200, {"files": []});
      }).dio,
      store: MemoryStore("r"),
    );

    // Keeps the alters it is sent, as the real one does.
    final alters = <String, Object?>{};
    final fields = FakeServer.system();
    var made = 0;
    String newID() => "00000000-0000-4000-8000-${"${++made}".padLeft(12, "0")}";
    server = FakeServer((c) {
      (int, Object) ok(Object? data) => (
        200,
        {
          "success": true,
          "path": c.uri.path,
          "type": c.method,
          "id": newID(),
          "reason": "",
          "data": data,
        },
      );
      final body = c.body is String ? json.decode(c.body) : c.body;
      switch ((c.method, c.uri.path.split("/").skip(1).toList())) {
        case ("PUT", ["alter", "new"]):
          final id = newID();
          return ok(
            alters[id] = {
              ...body["alter"] as Map,
              "id": id,
              "user": me,
              "avatar": "",
              "banner": "",
              "flags": 0,
              "fields": [],
              "proxy_name": "",
              "proxies": [],
            },
          );
        case ("GET", ["alter", final id]):
          return ok(alters[id]);
        case ("PATCH", ["alter", final id]):
          alters[id] = json.decode(json.encode(body["alter"]));
          return ok(null);
        case ("POST", ["field", "new"]):
          return ok({...body as Map, "id": newID()});
        case ("POST", ["field", _]):
          return ok(body);
        case ("POST", ["folder", "new"]):
          return ok({"id": newID()});
        default:
          return fields.answer(c);
      }
    });
    NetworkInterface.dio = server.dio;
    NetworkCaches.invalidate();
  });

  Future<void> import(WidgetTester tester, Map<String, dynamic> file) async {
    final data = await tester.runAsync(
      () async =>
          (await ImportFile.decode(utf8.encode(json.encode(file)))
                  as OtherImport)
              .data,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: getApplicationTheme(),
        localizationsDelegates: widgetPackages,
        onGenerateRoute: (_) => MaterialPageRoute(
          settings: RouteSettings(
            arguments: OctoconMigrationArguments(data: data!),
          ),
          builder: (_) => const ThirdPartyMigrationProgress(),
        ),
      ),
    );
    for (
      var i = 0;
      i < 1000 && find.byType(MigrateCompleteView).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(MigrateCompleteView), findsOneWidget);
    // It goes back by itself after a while.
    await tester.pump(const Duration(seconds: 6));
    expect(tester.takeException(), isNull);
  }

  Iterable<Call> sent(String method, String path) =>
      server.calls.where((c) => c.method == method && c.uri.path == path);

  testWidgets("only alters", (tester) async {
    await import(tester, {
      "format": "ourcana",
      "members": [
        {"id": "a", "name": "Ann", "avatarUrl": picture},
      ],
    });
    expect(sent("PUT", "/alter/new"), hasLength(1));
    expect(sent("PUT", "/fronting"), isEmpty);
    expect(sent("POST", "/field/new"), isEmpty);
    expect(sent("POST", "/folder/new"), isEmpty);
    expect(uploads, hasLength(1));
  });

  testWidgets("everything", (tester) async {
    await import(tester, {
      "format": "ourcana",
      "members": [
        {
          "id": "a",
          "name": "Ann",
          "avatarUrl": picture,
          "tagIds": ["t"],
          "customFields": {"n": 7, "b": false, "t": "hi"},
        },
        {"id": "b", "name": "Bo", "avatarUrl": picture},
      ],
      "customFields": [
        {"id": "n", "label": "Age", "type": "number"},
        {"id": "b", "label": "Cat", "type": "boolean"},
        {"id": "t", "label": "Text", "type": "text"},
      ],
      "frontHistory": [
        {
          "memberIds": ["a", "b"],
          "startTime": 1777593600000,
          "endTime": 1777593700000,
        },
      ],
      "tags": [
        {"id": "t", "label": "In", "parentId": "p"},
        {"id": "p", "label": "Out"},
      ],
    });
    expect(sent("PUT", "/alter/new"), hasLength(2));
    expect(sent("PUT", "/fronting"), hasLength(2));
    expect(sent("POST", "/field/new"), hasLength(3));
    // The outer one has to be there first.
    expect(
      [for (final c in sent("POST", "/folder/new")) c.body["name"]],
      ["Out", "In"],
    );
    expect(uploads, hasLength(2));
  });
}
