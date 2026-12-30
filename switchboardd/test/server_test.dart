/// Needs a MariaDB with an empty database that may be overwritten:
///
///     docker run -d --rm -e MARIADB_ROOT_PASSWORD=test \
///       -e MARIADB_DATABASE=switchboard -p 127.0.0.1:33306:3306 mariadb:11.4
///     TEST_DB_PORT=33306 dart test
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/audit.dart';
import 'package:switchboardd/migrations.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/payloads.dart';
import 'package:switchboardd/server/atlantis.dart';
import 'package:switchboardd/server/context.dart';
import 'package:switchboardd/server/data.dart';
import 'package:switchboardd/server/image_migration.dart';
import 'package:switchboardd/server/maintenance.dart';
import 'package:switchboardd/server/news.dart';
import 'package:switchboardd/server/push.dart';
import 'package:switchboardd/server/router.dart';
import 'package:test/test.dart';

String uuid(int n) => "00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}";
final ann = uuid(1), bob = uuid(2), bot = uuid(3), eve = uuid(4);
final a1 = uuid(11), a2 = uuid(12), b1 = uuid(21);
final root = uuid(31), work = uuid(32), sub = uuid(33), listed = uuid(34);
String fieldOf(String user, int type) =>
    "${user.substring(0, 33)}f${-type}${user[35]}";
const cdn = "https://cdn.example.com";

class FakeStore implements ImageStore {
  final files = <String, Uint8List>{};
  bool away = false;
  @override
  Future<Map<String, String>> list(String collection, String owner) async => {
    for (final e in files.entries)
      if (e.key.startsWith("$collection/$owner/"))
        e.key.split("/")[2]: sha256.convert(e.value).toString(),
  };
  @override
  Future<String> put(
    String collection,
    String owner,
    String name,
    String type,
    Uint8List b,
  ) async {
    if (away) throw StateError("away");
    files["$collection/$owner/$name"] = b;
    return sha256.convert(b).toString();
  }

  @override
  Future<({Uint8List bytes, String type})> get(
    String collection,
    String owner,
    String name,
  ) async => (bytes: files["$collection/$owner/$name"]!, type: "image/png");
  @override
  Future<void> delete(String collection, String owner, String name) async =>
      files.remove("$collection/$owner/$name");
}

class FakePush implements PushSender {
  final sent = <PushMessage>[];
  PushResult Function(PushMessage m) answer = (_) => PushResult.sent;
  @override
  Future<PushResult> send(PushMessage m) async {
    sent.add(m);
    return answer(m);
  }

  @override
  Future<void> rest() async {}
}

void main() {
  final port = int.tryParse(Platform.environment['TEST_DB_PORT'] ?? "");
  if (port == null) {
    test("server", () {}, skip: "TEST_DB_PORT is not set");
    return;
  }

  late MySQLConnectionPool pool;
  late HttpServer server;
  late bool atlantisAway;
  Future<void> Function() beforeMove = () async {};
  final client = HttpClient();
  final who = {
    "ann": (ann, "user", null),
    "bob": (bob, "user", null),
    "reader": (ann, "user", "read"),
    "bot": (bot, "admin", "admin"),
    "eve": (eve, "user", null),
  };

  Future<void> sql(String q, [Map<String, dynamic>? p]) => pool.execute(q, p);

  Future<Map<String, dynamic>> call(
    String token,
    String method,
    String path, [
    Object? body,
  ]) async {
    final request = await client.openUrl(
      method,
      Uri.parse("http://127.0.0.1:${server.port}$path"),
    );
    if (token.isNotEmpty) {
      request.headers.set("authorization", "Bearer $token.x.y");
    }
    if (body != null) request.add(utf8.encode(json.encode(body)));
    final response = await request.close();
    final text = await utf8.decoder.bind(response).join();
    return {
      if (text.startsWith("{")) ...json.decode(text) as Map<String, dynamic>,
      "status": response.statusCode,
    };
  }

  Future<dynamic> ok(
    String token,
    String method,
    String path, [
    Object? body,
  ]) async {
    final r = await call(token, method, path, body);
    expect(r['success'], isTrue, reason: "$method $path: $r");
    return r['data'];
  }

  Future<void> refused(
    String reason,
    String token,
    String method,
    String path, [
    Object? body,
  ]) async {
    final r = await call(token, method, path, body);
    expect(r['success'], isNot(true), reason: "$method $path: $r");
    expect(r['reason'], reason, reason: "$method $path");
  }

  final png = img.encodePng(img.Image(width: 2, height: 2));
  final bmp = img.encodeBmp(img.Image(width: 2, height: 2));

  setUpAll(() async {
    pool = MySQLConnectionPool(
      host: "127.0.0.1",
      port: port,
      userName: "root",
      password: "test",
      databaseName: "switchboard",
      maxConnections: 10,
      verifyServerCertificate: false,
    );
    await sql("DROP DATABASE IF EXISTS switchboard;");
    await sql("CREATE DATABASE switchboard;");
    await pool.close();
    pool = MySQLConnectionPool(
      host: "127.0.0.1",
      port: port,
      userName: "root",
      password: "test",
      databaseName: "switchboard",
      maxConnections: 10,
      verifyServerCertificate: false,
    );

    // As it was before Atlantis.
    await Migrator.performMigrations(pool, until: "0008_Atlantis");
    for (final (id, name) in [(ann, "ann"), (bob, "bob")]) {
      await sql(
        "INSERT INTO users (ID, UserName, DisplayName) VALUES (:id, :n, :n);",
        {"id": id, "n": name},
      );
      for (final type in [-1, -2, -3]) {
        await sql(
          "INSERT INTO Fields (User, ID, FieldName, FieldType) VALUES (:u, :id, 'f', :t);",
          {"u": id, "id": fieldOf(id, type), "t": type},
        );
      }
    }
    final fields = utf8.encode(
      json.encode({
        "A": [
          {
            "id": fieldOf(ann, -1),
            "value": {
              "type": 0,
              "data":
                  "![](https://api.systemswitchboard.com/images/${uuid(41)}) é",
            },
          },
        ],
      }),
    );
    for (final (user, id, name, subid) in [
      (ann, a1, "Zed", 1),
      (ann, a2, "Amy", 0),
      (bob, b1, "Bee", 0),
    ]) {
      await sql(
        "INSERT INTO Alters (User, ID, Name, Avatar, Fields, SubID, ParentID) VALUES (:u, :id, :n, :id, :f, :s, NULL);",
        {"u": user, "id": id, "n": name, "f": fields, "s": subid},
      );
    }
    for (final (id, parent, name, color) in [
      (root, null, "root", "[0,0,0,0]"),
      (work, root, "Work", "[255,1,2,3]"),
      (sub, work, "Sub", "FF000000"),
      (listed, null, "Listed", "[0,0,0,0]"),
    ]) {
      await sql(
        "INSERT INTO Folders (ID, ParentFolder, Name, UserID, Created, Modified, Color, Description) VALUES (:id, :p, :n, :u, 1, 1, :c, '');",
        {"id": id, "p": parent, "n": name, "u": ann, "c": color},
      );
    }
    for (final (id, folder, type, target) in [
      (uuid(51), work, "sb/alter", a1),
      (uuid(52), work, "sb/alter", b1), // somebody else's
      (uuid(53), root, "sb/alter", a2),
      (uuid(54), work, "sb/folder", listed),
      (sub, work, "folder", null),
    ]) {
      await sql(
        "INSERT INTO FolderEntries (ID, FolderID, Name, EntryType, TargetID, Created, UserID) VALUES (:id, :f, :id, :t, :g, 1, :u);",
        {"id": id, "f": folder, "t": type, "g": target, "u": ann},
      );
    }
    await sql(
      "INSERT INTO Avatars (User, AlterId, ImageBinary, Timestamp) VALUES (:u, :id, :b, 1);",
      {"u": ann, "id": a1, "b": bmp},
    );
    await sql(
      "INSERT INTO Images (OwnerID, ImageID, ImageBinary, Timestamp) VALUES (:u, :id, :b, 1);",
      {"u": ann, "id": uuid(41), "b": png},
    );
    // Databases from before the history was squashed have this, and one that an
    // earlier version of 0009 gave up on has the copies already.
    await sql(
      "ALTER TABLE Folders ADD CONSTRAINT Folders_ibfk_1 FOREIGN KEY (ParentFolder) REFERENCES Folders (ID) ON DELETE CASCADE ON UPDATE CASCADE;",
    );
    for (final name in ["Folders", "FolderEntries"]) {
      await sql("CREATE TABLE ${name}Before0009 LIKE $name;");
      await sql("INSERT INTO ${name}Before0009 SELECT * FROM $name;");
    }
    await Migrator.performMigrations(pool, until: "0018_Backgrounds");
    await sql(
      "INSERT INTO PermissionGroups (ID, User, Name, Rules) VALUES (:id, :u, 'Old', :r);",
      {
        "id": uuid(61),
        "u": bob,
        "r": json.encode({
          "all": {"visible": true, "banner": true, "count": true},
          "alters": {
            b1: {"banner": false},
          },
        }),
      },
    );
    // One has the ID of a folder.
    for (final (id, name, order, counted) in [
      (uuid(62), "Tagged", 0, 0),
      (work, "Same ID", 1, null),
    ]) {
      await sql(
        "INSERT INTO Tags (ID, UserID, Name, Color, SortOrder, Counted) VALUES (:id, :u, :n, 'FF445566', :o, :c);",
        {"id": id, "u": ann, "n": name, "o": order, "c": counted},
      );
      for (final (i, alter) in [a2, a1].indexed) {
        await sql(
          "INSERT INTO AlterTags (TagID, AlterID, SortOrder) VALUES (:t, :a, :o);",
          {"t": id, "a": alter, "o": i},
        );
      }
    }
    await Migrator.performMigrations(pool);

    atlantisAway = false;
    final state = ServerState(
      pool: pool,
      cdnUrl: cdn,
      atlantis: Atlantis((token) async {
        if (atlantisAway) throw const SocketException("away");
        final w = who[token.split(".").first];
        if (w == null) return {"active": false};
        return {
          "active": true,
          "account_id": w.$1,
          "username": switch (token.split(".").first) {
            "reader" => "ann",
            "dan2" => "dan",
            "lou2" => "lou",
            "sol2" => "sol",
            final name => name,
          },
          "role": w.$2,
          "access": ?w.$3,
        };
      }, onSeen: (w) => syncAccount(pool, w, beforeMove: () => beforeMove())),
    );
    server = await HttpServer.bind("127.0.0.1", 0);
    server.listen((r) => handleRequest(r, state, Auditor(pool: pool)));
  });
  tearDownAll(() async {
    client.close(force: true);
    await server.close(force: true);
    await pool.close();
  });

  test("migrating again changes nothing", () async {
    await sql("DELETE FROM migrations WHERE migration >= '0008';");
    await Migrator.performMigrations(pool);
  });

  test("backgrounds are shown to those who saw banners", () async {
    final old = (await ok("bob", "GET", "/groups") as List).singleWhere(
      (g) => g["id"] == uuid(61),
    );
    expect(old["all"], {
      "visible": true,
      "banner": true,
      "count": true,
      "background": true,
      "app_background": true,
      // Whoever knew the number sees what is written about the system.
      "bio": true,
    });
    expect(old["alters"][b1], {"banner": false, "background": false});
    await ok("bob", "DELETE", "/groups/${uuid(61)}");
  });

  test("old folders became a tree", () async {
    final data = await ok("ann", "GET", "/organize");
    final folders = {for (final f in data['folders']) f['name']: f};
    expect(
      folders.keys,
      unorderedEquals(["Work", "Sub", "Listed", "Tagged", "Same ID"]),
    );
    // Tags are there too, with who had them.
    expect(data['tags'], isEmpty);
    expect(folders["Tagged"], {
      "id": uuid(62),
      "name": "Tagged",
      "color": "FF445566",
      "order": folders["Tagged"]['order'],
      "counted": false,
      "parent": null,
      "desc": "",
      "alters": [a2, a1],
    });
    expect(folders["Same ID"]['id'], isNot(work));
    expect(folders["Same ID"]['alters'], [a2, a1]);
    expect(folders["Work"]['parent'], isNull);
    expect(folders["Work"]['alters'], [a1]);
    expect(folders["Work"]['color'], "FF010203");
    expect(folders["Sub"]['parent'], work);
    expect(folders["Listed"]['parent'], work);
    expect(folders["Listed"]['color'], "");
  });

  test("images move to the CDN, once, and can then be deleted", () async {
    final store = FakeStore();
    Future<ImageMigrationReport> run(bool apply) => ImageMigration(
      pool: pool,
      store: store,
      cdnUrl: cdn,
      apply: apply,
      log: (_) {},
    ).run();

    expect((await run(false)).copied, 2);
    expect(store.files, isEmpty);
    expect(await deleteOldImages(pool, store, cdn), isNotEmpty);

    // An image that can't be copied changes nothing for whoever has it.
    Future<Object?> avatar(String id) async =>
        (await ok("ann", "GET", "/alter/$id"))['avatar_url'];
    final before = await avatar(a1);
    store.away = true;
    expect((await run(true)).problems, hasLength(2));
    store.away = false;
    expect(await avatar(a1), before);

    final first = await run(true);
    expect(first.problems, isEmpty);
    expect((first.copied, first.converted, first.altersChanged), (2, 1, 3));
    expect(store.files.keys, ["avatars/$ann/$a1", "images/$ann/${uuid(41)}"]);
    for (final bytes in store.files.values) {
      expect(bytes.sublist(1, 4), ascii.encode("PNG"));
    }
    final again = await run(true);
    expect((again.copied, again.alreadyThere, again.altersChanged), (0, 2, 0));

    final alter = await ok("ann", "GET", "/alter/$a1");
    final moved = "$cdn/files/avatars/$ann/$a1";
    expect(alter['avatar_url'], moved);
    final fields = utf8.decode(base64Decode(alter['fields']));
    expect(fields, contains("$cdn/files/images/$ann/${uuid(41)}) é"));
    expect((await ok("ann", "GET", "/alter/$a2"))['avatar_url'], "");

    // What people choose afterwards stays, however often this runs.
    store.files["images/$ann/new"] = store.files["avatars/$ann/$a1"]!;
    for (final (id, name) in [(a2, "new"), (a1, uuid(41)), (a1, "")]) {
      await ok("ann", "PATCH", "/alter/$id", {
        "alter": {"avatar": name},
      });
      expect((await run(true)).altersChanged, 0);
      expect(await avatar(id), name);
    }
    for (final (id, name) in [(a2, ""), (a1, a1)]) {
      await ok("ann", "PATCH", "/alter/$id", {
        "alter": {"avatar": name},
      });
    }
    // As an earlier version left it, with the avatars among the images.
    expect(await deleteOldImages(pool, store, cdn), isNotEmpty);
    expect((await run(true)).altersChanged, 1);
    expect(await avatar(a1), moved);
    expect((await run(true)).altersChanged, 0);
    expect(await deleteOldImages(pool, store, cdn), isEmpty);
  });

  test("who may do what", () async {
    await refused("E1A01", "", "GET", "/alters");
    await refused("E1A01", "nobody", "GET", "/alters");
    await refused("E1A04", "reader", "PUT", "/alters/order", {"ids": []});
    await refused("E1A04", "reader", "DELETE", "/wipe");
    await refused("E0B01", "ann", "GET", "/wipe");
    await refused("E3A01", "bob", "GET", "/alters/$ann");
    await refused("E3A01", "bob", "GET", "/alter/$a1");
    await refused("E3A01", "bot", "PATCH", "/alter/$a1", {"alter": {}});
    await refused("E1A04", "bob", "GET", "/fronting?user=$ann");
    await refused("E1A04", "ann", "GET", "/discord/fronting?since=0");
    expect((await ok("bot", "GET", "/alters/$ann"))['total'], 2);
    expect((await ok("bot", "GET", "/alter/$a1"))['name'], "Zed");
    expect((await ok("reader", "GET", "/auth/check"))['access'], "read");
    for (final gone in [
      "/auth/login",
      "/auth/tokens",
      "/sync/key",
      "/images/x",
      "/folders",
    ]) {
      expect((await call("ann", "GET", gone))['status'], 400, reason: gone);
    }
    atlantisAway = true;
    final away = await call("other", "GET", "/alters");
    atlantisAway = false;
    expect((away['status'], away['reason']), (503, "E2A03"));
  });

  test("a new account gets its fields, a banned one nothing", () async {
    expect(await ok("eve", "GET", "/fields") as List, hasLength(3));
    expect((await ok("eve", "GET", "/user"))['user'], "eve");
    who["eve2"] = (eve, "user", null);
    await sql("UPDATE users SET AccountLevel = 8 WHERE ID = :id;", {"id": eve});
    await refused("E1A03", "eve2", "GET", "/alters");
  });

  test("only employees can have the seal as a field, and only once", () async {
    who["sia"] = (uuid(820), "user", null);
    await ok("sia", "GET", "/user");
    Future<List<dynamic>> seals() async => [
      for (final f in await ok("sia", "GET", "/fields") as List)
        if (f["type"] == 8) f,
    ];
    Future<void> employee(int on) => sql(
      "UPDATE users SET Employee = $on WHERE ID = :id;",
      {"id": uuid(820)},
    );
    const seal = {"name": "Mine", "type": 8, "order": 7};
    Future<void> import(String mode) => ok("sia", "POST", "/import", {
      "mode": mode,
      "data": {
        "format": "switchboard",
        "version": 1,
        "fields": [
          {"id": uuid(821), "name": "Mine", "type": 8, "order": 0},
          {"id": uuid(822), "name": "Again", "type": 8, "order": 1},
          {"id": uuid(823), "name": "Role", "type": 0, "order": 2},
        ],
        "alters": [
          {
            "id": uuid(824),
            "name": "A",
            "fields": {
              uuid(822): {"type": 7, "data": ["small"]},
            },
          },
        ],
      },
    });
    await refused("E1A04", "sia", "POST", "/field/new", seal);
    await import("merge");
    expect(await seals(), isEmpty);
    final role = (await ok("sia", "GET", "/fields") as List).firstWhere(
      (f) => f["name"] == "Role",
    )["id"];

    await employee(1);
    // Both at once: only one gets through.
    final both = await Future.wait([
      for (var i = 0; i < 2; i++) call("sia", "POST", "/field/new", seal),
    ]);
    expect([for (final r in both) r["success"]], unorderedEquals([true, false]));
    final mine = (await seals()).single;
    expect(mine["name"], "Seal of Astara");
    await refused("E0B00", "sia", "POST", "/field/$role", seal);
    await refused("E0B00", "sia", "POST", "/field/${mine["id"]}", {
      "name": "x",
      "type": 0,
    });

    // It can still be moved and deleted by who doesn't work there any more.
    await employee(0);
    await ok("sia", "POST", "/field/${mine["id"]}", {...seal, "order": 2});
    expect((await seals()).single["order"], 2);
    await ok("sia", "DELETE", "/field/${mine["id"]}");
    expect(await seals(), isEmpty);

    await employee(1);
    await import("replace");
    final back = (await seals()).single;
    expect(back["name"], "Seal of Astara");
    final alter = ((await ok("sia", "GET", "/alters"))["alters"] as List).single;
    expect(ServerAlter.parseFields(alter["fields"]).single["id"], back["id"]);
  });

  test("a name that somebody else still has is left to them", () async {
    // Banned, so it isn't moved.
    who["amy"] = (uuid(5), "user", null);
    await sql(
      "INSERT INTO users (ID, UserName, AccountLevel) VALUES (:id, 'amy', 9);",
      {"id": uuid(6)},
    );
    expect((await ok("amy", "GET", "/user"))['id'], uuid(5));
  });

  group("an account that has another ID in Atlantis", () {
    String field(int n, int type) => uuid(9000 + n - type);

    // [name]'s old account, with an alter that has an avatar on the CDN.
    Future<void> old(String name, int n, {int level = 1}) async {
      final id = uuid(n), alter = uuid(n + 1);
      await sql(
        "INSERT INTO users (ID, UserName, DisplayName, AccountLevel) VALUES (:id, :n, 'Old name', :l);",
        {"id": id, "n": name, "l": level},
      );
      for (final type in [-1, -2, -3]) {
        await sql(
          "INSERT INTO Fields (User, ID, FieldName, FieldType) VALUES (:u, :id, 'f', :t);",
          {"u": id, "id": field(n, type), "t": type},
        );
      }
      await sql(
        "INSERT INTO Alters (User, ID, Name, Avatar) VALUES (:u, :id, 'Old', :a);",
        {"u": id, "id": alter, "a": "$cdn/files/avatars/$id/$alter"},
      );
      await sql(
        "INSERT INTO Avatars (User, AlterId, ImageBinary, Timestamp) VALUES (:u, :id, :b, 1);",
        {"u": id, "id": alter, "b": png},
      );
      await sql(
        "INSERT INTO Folders (ID, Name, UserID, Created, Modified) VALUES (:id, 'F', :u, 1, 1);",
        {"id": uuid(n + 2), "u": id},
      );
      await sql("INSERT INTO PushSettings (User) VALUES (:u);", {"u": id});
      await sql("INSERT INTO DiscordSettings (User, Tag) VALUES (:u, 't');", {
        "u": id,
      });
    }

    Future<List> alters(String token) async =>
        (await ok(token, "GET", "/alters"))['alters'];

    test("moves, along with what is new", () async {
      await old("dan", 100, level: 129);
      final now = uuid(110);
      // Signed in before, when it wasn't moved yet, and made something.
      who["dan"] = (now, "user", null);
      beforeMove = () async => throw const HttpException("away");
      expect(await alters("dan"), isEmpty);
      beforeMove = () async {};
      final made = await ok("dan", "PUT", "/alter/new", {
        "alter": {
          "name": "New",
          "parent": "00000000-0000-0000-0000-000000000000",
          "subid": 0,
        },
      });
      final newFields = [
        for (final f in await ok("dan", "GET", "/fields") as List) f['id'],
      ];
      await sql("UPDATE Alters SET Fields = :f WHERE ID = :id;", {
        "f": utf8.encode('{"A":[{"id":"${newFields.first}","value":{}}]}'),
        "id": made['id'],
      });
      await sql("INSERT INTO PushSettings (User, System) VALUES (:u, 0);", {
        "u": now,
      });

      // Another token of theirs, as the answer about the first is remembered.
      who["dan2"] = (now, "admin", null);
      final both = {for (final a in await alters("dan2")) a['name']: a};
      expect(both.keys, unorderedEquals(["Old", "New"]));
      expect(both.values.map((a) => a['user']).toSet(), {now});

      final user = await ok("dan2", "GET", "/user");
      expect((user['id'], user['displayName']), (now, "Old name"));
      expect(user['level'] & 129, 129);
      final fields = {
        for (final f in await ok("dan2", "GET", "/fields") as List) f['id'],
      };
      expect(fields, {
        for (final t in [-1, -2, -3]) field(100, t),
      });
      final used = ServerAlter.parseFields(both["New"]['fields']).first['id'];
      expect(fields, contains(used));
      expect((await ok("dan2", "GET", "/organize"))['folders'], hasLength(1));
      final left = await pool.execute(
        "SELECT (SELECT COUNT(*) FROM users WHERE ID = '${uuid(100)}') AS u, "
        "(SELECT `System` FROM PushSettings WHERE User = '$now') AS p, "
        "(SELECT COUNT(*) FROM Avatars WHERE User = '$now') AS a;",
      );
      expect(left.rows.first.assoc().values.map((v) => "$v"), ["0", "0", "1"]);

      // Then the images on the CDN follow, also those that aren't in the old
      // tables, with everything that points to them.
      final store = FakeStore(), before = uuid(100);
      store.files["avatars/$before/${uuid(101)}"] = png;
      store.files["images/$before/pic"] = bmp;
      store.files["images/$ann/theirs"] = png;
      await sql("UPDATE Alters SET Banner = :b, Fields = :f WHERE ID = :id;", {
        "b": "$cdn/files/images/$before/pic",
        "f": utf8.encode(
          '{"A":[{"id":"${uuid(9101)}","value":{"type":0,"data":"![]($cdn/files/images/$before/pic) $cdn/files/images/$ann/theirs"}}]}',
        ),
        "id": uuid(101),
      });
      Future<ImageMigrationReport> run(bool apply) => ImageMigration(
        pool: pool,
        store: store,
        cdnUrl: cdn,
        apply: apply,
        log: (_) {},
      ).run();
      List<String> at(String id) => [
        for (final k in store.files.keys)
          if (k.contains("/$id/")) k,
      ];

      final plan = await run(false);
      expect((plan.moved, plan.removed), (2, 2));
      expect(at(before), hasLength(2));
      expect(await deleteOldImages(pool, store, cdn), isNotEmpty);

      // Nothing old goes away unless everything arrived.
      store.away = true;
      expect((await run(true)).problems, isNotEmpty);
      expect(at(before), hasLength(2));
      store.away = false;

      final done = await run(true);
      expect(done.problems, isEmpty);
      expect((done.moved, done.removed), (2, 2));
      expect(at(before), isEmpty);
      expect(
        at(now),
        unorderedEquals(["avatars/$now/${uuid(101)}", "images/$now/pic"]),
      );
      expect(store.files, contains("images/$ann/theirs"));
      final alter = await ok("dan2", "GET", "/alter/${uuid(101)}");
      expect(alter['avatar_url'], "$cdn/files/avatars/$now/${uuid(101)}");
      expect(alter['banner_url'], "$cdn/files/images/$now/pic");
      final text = utf8.decode(base64Decode(alter['fields']));
      expect(text, contains("$cdn/files/images/$now/pic) "));
      expect(text, contains("$cdn/files/images/$ann/theirs"));
      expect(text, isNot(contains(before)));
      final again = await run(true);
      expect((again.moved, again.removed, again.altersChanged), (0, 0, 0));

      // What somebody erased doesn't come back.
      store.files["images/$before/late"] = png;
      await ok("dan2", "DELETE", "/wipe");
      expect((await run(true)).removed, 1);
      expect(at(before), isEmpty);
      expect(store.files, isNot(contains("images/$now/late")));
    });

    test("moves for anybody with the same name", () async {
      await old("Cat", 120);
      who["cat"] = (uuid(130), "user", null);
      expect(await alters("cat"), hasLength(1));
    });

    test("stays when it may be somebody else's", () async {
      // Nobody is moved while it isn't known who was deleted, but they can
      // sign in.
      await old("fay", 140);
      who["fay"] = (uuid(150), "user", null);
      beforeMove = () async => throw const HttpException("away");
      expect(await alters("fay"), isEmpty);
      // The name was free as its owner had deleted their account.
      await old("eva", 220);
      who["eva"] = (uuid(230), "user", null);
      beforeMove = () => eraseAccount(pool, UUID.parse(uuid(220)));
      expect(await alters("eva"), isEmpty);
      expect((await ok("eva", "GET", "/user"))['id'], uuid(230));
      beforeMove = () async {};
      // Tokens for programs, whatever they may do.
      await old("gus", 160);
      who["gus"] = (uuid(170), "admin", "admin");
      expect(await alters("gus"), isEmpty);
      // The database takes these for the same name.
      await old("hal", 180);
      await syncAccount(
        pool,
        Identity(
          id: UUID.parse(uuid(190)),
          username: "hàl",
          access: TokenAccess.admin,
          personal: false,
        ),
      );
      await old("ian", 200, level: 9);
      who["ian"] = (uuid(210), "admin", null);
      expect(await alters("ian"), isEmpty);
      for (final n in [140, 160, 180, 200]) {
        final r = await pool.execute(
          "SELECT 1 FROM Alters WHERE User = '${uuid(n)}';",
        );
        expect(r.rows, hasLength(1), reason: "$n");
      }
    });
  });

  test("long profiles are saved, and listed in smaller pages", () async {
    final before = (await ok("eve", "GET", "/alters"))['total'] as int;
    // Every byte, as they come through the database.
    final fields = base64.encode([for (var i = 0; i < 1 << 20; i++) i & 0xFF]);
    final made = <String>{};
    for (var i = 0; i < 6; i++) {
      final id = (await ok("eve", "PUT", "/alter/new", {
        "alter": {"name": "Long $i", "fields": fields},
      }))['id'];
      made.add(id);
      await ok("eve", "PATCH", "/alter/$id", {
        "alter": {"fields": fields},
      });
      expect((await ok("eve", "GET", "/alter/$id"))['fields'], fields);
    }
    // As the app does.
    final seen = <String>[];
    var pages = 0;
    while (true) {
      final page = await ok(
        "eve",
        "GET",
        "/alters?skip=${seen.length}&count=200",
      );
      pages++;
      seen.addAll([for (final a in page['alters']) a['id']]);
      if (page['done']) break;
      expect(pages, lessThan(9));
    }
    expect(pages, 2);
    expect(seen, hasLength(before + 6));
    expect(seen.toSet(), containsAll(made));

    final id = made.first;
    await refused("E0B02", "eve", "PATCH", "/alter/$id", {
      "alter": {"fields": base64.encode(List.filled((1 << 20) + 1, 65))},
    });
    await refused("E0B02", "eve", "PATCH", "/alter/$id", {
      "alter": {
        "proxies": ["x" * 70000],
      },
    });
    for (final id in made) {
      await ok("eve", "DELETE", "/alter/$id");
    }
  });

  test("order of alters", () async {
    List<dynamic> ids(dynamic d) => [for (final a in d['alters']) a['id']];
    expect(ids(await ok("ann", "GET", "/alters")), [a2, a1]);
    await ok("ann", "PUT", "/alters/order", {
      "ids": [a1],
    });
    expect(ids(await ok("ann", "GET", "/alters")), [a1, a2]);
    await refused("E3A01", "ann", "PUT", "/alters/order", {
      "ids": [b1],
    });
    await refused("E0B00", "ann", "PUT", "/alters/order", {
      "ids": [a1, a1],
    });
    final made = await ok("ann", "PUT", "/alter/new", {
      "alter": {"name": "New", "banner": "sky"},
    });
    expect(ids(await ok("ann", "GET", "/alters")).last, made['id']);
    await refused("E0B00", "ann", "PATCH", "/alter/$a1", {
      "alter": {"avatar": "javascript:x"},
    });
    await ok("ann", "DELETE", "/alter/${made['id']}");
  });

  test("folders", () async {
    final top = (await ok("ann", "POST", "/folder/new", {"name": "Top"}))['id'];
    final low = (await ok("ann", "POST", "/folder/new", {
      "name": "Low",
      "parent": top,
    }))['id'];
    await refused("E3A04", "ann", "PATCH", "/folder/$top", {"parent": low});
    await refused("E3A04", "ann", "PATCH", "/folder/$top", {"parent": top});
    await refused("E3A00", "bob", "PATCH", "/folder/$top", {"name": "x"});
    await refused("E3A00", "bob", "POST", "/folder/new", {
      "name": "x",
      "parent": top,
    });
    await ok("ann", "PATCH", "/folder/$top", {
      "name": "T",
      "color": "ff112233",
      "desc": "d",
    });
    await ok("ann", "PUT", "/folder/$low", {
      "alters": [a2, a1],
    });
    await refused("E3A01", "ann", "PUT", "/folder/$low", {
      "alters": [b1],
    });
    final tag = (await ok("ann", "POST", "/tag/new", {"name": "Tag"}))['id'];
    await ok("ann", "PUT", "/tag/$tag", {
      "alters": [a1],
    });
    await refused("E0B00", "ann", "PATCH", "/tag/$tag", {"color": "red"});

    var data = await ok("ann", "GET", "/organize");
    dynamic find(String kind, String id) =>
        (data[kind] as List).where((f) => f['id'] == id).firstOrNull;
    expect(find("folders", low)['alters'], [a2, a1]);
    expect(find("folders", top)['color'], "FF112233");
    // Older apps make them, and they are folders.
    expect(data["tags"], isEmpty);
    expect(find("folders", tag)['alters'], [a1]);
    await ok("ann", "PATCH", "/folder/$tag", {"parent": low});
    await ok("ann", "PATCH", "/folder/$tag", {"parent": null});
    await ok("ann", "PATCH", "/folder/$low", {"parent": null});
    await ok("ann", "PATCH", "/folder/$low", {"parent": top});
    await ok("ann", "DELETE", "/folder/$top");
    data = await ok("ann", "GET", "/organize");
    expect(find("folders", low), isNull);
    expect((await ok("ann", "GET", "/alters"))['total'], 2);
  });

  test("linking Discord, and what the bot is told", () async {
    const discord = "123456789012345678";
    Future<String> start() async => (await ok("bot", "POST", "/discord/link", {
      "discord_id": discord,
      "discord_name": "ann#1",
    }))['code'];

    final code = await start();
    await refused("E4A00", "ann", "POST", "/discord/confirm", {
      "code": "WRONG",
    });
    final c = await ok("ann", "POST", "/discord/confirm", {
      "code": code.toLowerCase(),
    });
    expect(c['discord_name'], "ann#1");
    await refused("E4A00", "bob", "POST", "/discord/confirm", {"code": code});
    for (var i = 0; i < 5; i++) {
      await refused("E4A00", "bot", "PUT", "/discord/link", {
        "discord_id": discord,
        "confirmation": "NO",
      });
    }
    await refused("E4A00", "bot", "PUT", "/discord/link", {
      "discord_id": discord,
      "confirmation": c['confirmation'],
    });

    final c2 = await ok("ann", "POST", "/discord/confirm", {
      "code": await start(),
    });
    final link = await ok("bot", "PUT", "/discord/link", {
      "discord_id": discord,
      "confirmation": c2['confirmation'],
    });
    expect(link, {"user": ann, "username": "ann"});

    await ok("ann", "PATCH", "/alter/$a1", {
      "alter": {
        "banner": "sky",
        "proxies": ["Z:text"],
      },
    });
    await ok("ann", "POST", "/fronting", {"alter": a1});
    final user = await ok("bot", "GET", "/discord/users/$discord");
    expect(user['proxy_mode'], "tags");
    final card = user['fronting'].single;
    expect(card['name'], "Zed");
    expect(card['proxies'], ["Z:text"]);
    expect(card['avatar'], "$cdn/files/avatars/$ann/$a1");
    expect(card['banner'], "$cdn/files/images/$ann/sky");
    expect(card['bio'], contains("é"));
    expect(
      (await ok("bot", "GET", "/discord/alters/$discord")) as List,
      hasLength(2),
    );
    expect((await ok("bot", "GET", "/discord/fronting?since=0"))['changed'], [
      discord,
    ]);

    expect((user['tag'], user['show_pronouns']), ("", false));
    Future<void> settings(
      String who,
      String tag,
      bool on,
      bool pronouns,
    ) async => expect(await ok(who, "GET", "/discord/settings"), {
      "tag": tag,
      "tag_on": on,
      "show_pronouns": pronouns,
    });
    await settings("ann", "", true, false);
    await ok("ann", "PATCH", "/discord/settings", {
      "tag": " tag\n🦊 tag ",
      "show_pronouns": true,
    });
    await settings("ann", "tag 🦊 tag", true, true);
    var told = await ok("bot", "GET", "/discord/users/$discord");
    expect((told['tag'], told['show_pronouns']), ("tag 🦊 tag", true));
    // Turned off, the tag is kept.
    await ok("ann", "PATCH", "/discord/settings", {"tag_on": false});
    await settings("ann", "tag 🦊 tag", false, true);
    told = await ok("bot", "GET", "/discord/users/$discord");
    expect(told['tag'], "");
    // The bot can, for whoever is linked, and nobody else for others.
    expect(
      await ok("bot", "PATCH", "/discord/settings", {
        "discord_id": discord,
        "tag": "x",
        "tag_on": true,
      }),
      {"tag": "x", "tag_on": true, "show_pronouns": true},
    );
    await settings("ann", "x", true, true);
    await refused("E3A00", "bob", "PATCH", "/discord/settings", {
      "discord_id": discord,
      "tag": "mine",
    });
    await refused("E3A00", "bot", "PATCH", "/discord/settings", {
      "discord_id": "5",
      "tag": "x",
    });
    for (final bad in [
      {"tag": "x" * 61},
      {"tag": 5},
      {"tag_on": 1},
      {"show_pronouns": "yes"},
    ]) {
      await refused("E0B00", "ann", "PATCH", "/discord/settings", bad);
    }
    await settings("ann", "x", true, true);
    await settings("bob", "", true, false);

    await refused("E3A00", "bob", "PATCH", "/discord", {
      "discord_id": discord,
      "proxy_mode": "off",
    });
    await refused("E0B00", "ann", "PATCH", "/discord", {
      "discord_id": discord,
      "proxy_mode": "x",
    });
    await ok("ann", "PATCH", "/discord", {
      "discord_id": discord,
      "proxy_mode": "front",
    });
    expect((await ok("ann", "GET", "/discord")).single['proxy_mode'], "front");
    await ok("ann", "PATCH", "/discord", {
      "discord_id": discord,
      "proxy_mode": "sticky",
    });
    expect(user['last'], isNull);

    final message = {
      "message_id": "99",
      "channel_id": "5",
      "discord_id": discord,
    };
    await refused("E3A00", "bot", "POST", "/discord/messages", {
      ...message,
      "alter": b1,
    });
    await ok("bot", "POST", "/discord/messages", {...message, "alter": a1});
    final m = await ok("bot", "GET", "/discord/messages/99");
    expect((m['discord_id'], m['alter']['name']), (discord, "Zed"));
    final now = await ok("bot", "GET", "/discord/users/$discord");
    expect((now['proxy_mode'], now['last']), ("sticky", a1));
    await executeCronJobs(pool);
    await ok("ann", "DELETE", "/discord", {"discord_id": discord});
    await refused("E3A00", "bot", "GET", "/discord/messages/99");
    await refused("E3A00", "bot", "GET", "/discord/users/$discord");
  });

  group("import", () {
    String x(int n) => uuid(900 + n);
    Map<String, dynamic> file() => {
      "format": "switchboard",
      "version": 1,
      "fields": [
        {"id": x(1), "name": "About", "type": -1},
        {"id": x(2), "name": "Role", "type": 0, "order": 999},
        {"id": x(3), "name": "Unknown", "type": -77},
      ],
      "alters": [
        {
          "id": x(11),
          "name": "Kit :v0x1 '; DROP TABLE Alters; -- 🦊",
          "avatar": "https://cdn.example.com/files/avatars/a/b",
          "banner": "abc",
          "subid": 7,
          "flags": 3,
          "proxy_name": "K",
          "proxies": ["k:text"],
          "fields": {
            x(1): {"type": 1, "data": "é" * 60000},
            x(2): {"type": 0, "data": "host"},
            x(3): {"type": 0, "data": "?"},
          },
        },
        {"id": x(12), "name": "Lee", "parent": x(11)},
      ],
      "fronting": [
        {"alter": x(11), "start": 100, "end": 200},
        {"alter": x(12), "start": 150, "end": 0},
        for (var i = 0; i < 450; i++)
          {"alter": x(12), "start": 1000 + i, "end": 2000 + i},
      ],
      // Out of order: the first is in the second.
      "folders": [
        {
          "id": x(21),
          "name": "In",
          "parent": x(22),
          "alters": [x(12), x(11)],
        },
        {"id": x(22), "name": "Out", "color": "ff112233", "desc": "d"},
      ],
      "tags": [
        {
          "id": x(31),
          "name": "T",
          "alters": [x(11)],
        },
      ],
    };
    Future<dynamic> send(String who, String mode, [Object? data]) =>
        ok(who, "POST", "/import", {"mode": mode, "data": data ?? file()});
    Future<Map<String, dynamic>> all(String who) async => {
      for (final p in [
        "/alters",
        "/fields",
        "/organize",
        "/fronting?history=true",
      ])
        p: await ok(who, "GET", p),
    };

    test("Discord settings come along", () async {
      Future<dynamic> now() => ok("eve", "GET", "/discord/settings");
      Map<String, dynamic> of(Object? discord) => {
        "format": "switchboard",
        "version": 1,
        "discord": discord,
      };
      const first = {"tag": "🦊", "tag_on": false, "show_pronouns": true};
      const second = {"tag": "b", "tag_on": true, "show_pronouns": false};
      await send("eve", "merge", of(first));
      expect(await now(), first);
      await send("eve", "merge", of(second));
      expect(await now(), first);
      // Not in older files.
      await send("eve", "merge", of(null));
      expect(await now(), first);
      await ok("eve", "PATCH", "/discord/settings", {"tag": ""});
      await send("eve", "merge", of(second));
      expect(await now(), {...second, "show_pronouns": true});
      await refused("E0B00", "eve", "POST", "/import", {
        "mode": "merge",
        "data": of({"tag": "x" * 61}),
      });
    });

    test("adds what isn't there, once", () async {
      final before = await all("bob");
      expect(await send("bob", "merge"), {
        "fields": 1,
        "alters": 2,
        "fronting": 452,
        "folders": 3,
        "friends": 0,
      });
      final after = await all("bob");
      final alters = after["/alters"]["alters"] as List;
      expect(alters, hasLength(before["/alters"]["total"] + 2));
      final kit = alters.firstWhere((a) => a["name"].startsWith("Kit"));
      final lee = alters.firstWhere((a) => a["name"] == "Lee");
      expect(kit["name"], file()["alters"][0]["name"]);
      expect(kit["id"], isNot(x(11)));
      expect(lee["parent"], kit["id"]);
      expect(
        [kit["subid"], kit["flags"], kit["banner_url"], kit["proxies"]],
        [
          7,
          3,
          "abc",
          ["k:text"],
        ],
      );
      final values =
          json.decode(utf8.decode(base64.decode(kit["fields"])))["A"] as List;
      expect(values, hasLength(2));
      expect(values[0]["id"], fieldOf(bob, -1));
      expect(values[0]["value"]["data"], "é" * 60000);
      final folders = after["/organize"]["folders"] as List;
      final inner = folders.firstWhere((f) => f["name"] == "In");
      final outer = folders.firstWhere((f) => f["name"] == "Out");
      expect(inner["parent"], outer["id"]);
      expect(inner["alters"], [lee["id"], kit["id"]]);
      expect(outer["color"], "FF112233");

      expect((await send("bob", "merge")).values.toSet(), {0});
      expect(await all("bob"), after);
    });

    test("only brings back what was deleted since", () async {
      final organized = await ok("bob", "GET", "/organize");
      final tag = (organized["folders"] as List).firstWhere(
        (f) => f["name"] == "T",
      );
      await ok("bob", "PUT", "/tag/${tag["id"]}", {"alters": []});
      final lee = ((await ok("bob", "GET", "/alters"))["alters"] as List)
          .firstWhere((a) => a["name"] == "Lee");
      await ok("bob", "DELETE", "/alter/${lee["id"]}");
      final added = await send("bob", "merge");
      expect([added["alters"], added["fronting"]], [1, 451]);
      final now = await ok("bob", "GET", "/organize");
      expect(
        (now["folders"] as List).firstWhere((f) => f["name"] == "T")["alters"],
        isEmpty,
      );
      expect(
        (now["folders"] as List).firstWhere((f) => f["name"] == "In")["alters"],
        hasLength(2),
      );
    });

    test("somebody else's IDs aren't taken", () async {
      final bobs = await all("bob");
      final stolen = json.decode(json.encode(file()).replaceAll(x(11), b1));
      await send("eve", "merge", stolen);
      expect(await all("bob"), bobs);
      final mine = (await ok("eve", "GET", "/alters"))["alters"] as List;
      expect(mine.map((a) => a["id"]), isNot(contains(b1)));
    });

    test("replacing keeps only the file, and the IDs", () async {
      final before = (await ok("eve", "GET", "/alters"))["alters"] as List;
      final own = file();
      final id = before.firstWhere((a) => a["name"] == "Lee")["id"];
      own["alters"] = [
        {"id": id, "name": "Alone"},
      ];
      own["fronting"] = own["folders"] = own["tags"] = [];
      const discord = {"tag": "", "tag_on": false, "show_pronouns": false};
      own["discord"] = discord;
      await ok("eve", "PATCH", "/discord/settings", {
        "tag": "gone",
        "show_pronouns": true,
      });
      expect((await send("eve", "replace", own))["alters"], 1);
      expect(await ok("eve", "GET", "/discord/settings"), discord);
      final after = await all("eve");
      expect(after["/alters"]["alters"].single["id"], id);
      expect(after["/fronting?history=true"], isNull);
      expect(after["/organize"], {"folders": [], "tags": []});
      expect([
        for (final f in after["/fields"]) f["name"],
      ], unorderedEquals(["About", "Role", "Color", "Pronouns"]));
    });

    test("a bad file changes nothing", () async {
      final before = await all("bob");
      Future<void> bad(void Function(Map<String, dynamic> f) spoil) async {
        final f = json.decode(json.encode(file())) as Map<String, dynamic>;
        spoil(f);
        await refused("E0B00", "bob", "POST", "/import", {
          "mode": "replace",
          "data": f,
        });
      }

      await bad((f) => f["format"] = "other");
      await bad((f) => f["version"] = 2);
      await bad((f) => f["alters"][0]["name"] = "x" * 256);
      await bad((f) => f["alters"][0]["avatar"] = "javascript:alert(1)");
      await bad((f) => f["alters"][1]["id"] = x(11));
      await bad((f) => f["alters"][0]["fields"] = []);
      await bad((f) => f["fronting"][0]["end"] = 1);
      await bad((f) => f["fronting"][0]["start"] = 1 << 40);
      // Only noticed once the old system would be gone.
      await bad((f) => f["fronting"][0]["alter"] = x(99));
      await bad((f) => f["tags"][0]["alters"] = [x(99)]);
      await bad((f) => f["folders"][0]["parent"] = x(99));
      await refused("E3A04", "bob", "POST", "/import", {
        "mode": "replace",
        "data": file()..["folders"][1]["parent"] = x(21),
      });
      await refused("E0B02", "bob", "POST", "/import", {
        "mode": "replace",
        "data": file()
          ..["alters"][0]["fields"] = {
            x(2): {"type": 0, "data": "é" * (1 << 19)},
          },
      });
      await refused("E0B00", "bob", "POST", "/import", {"data": file()});
      await refused("E0B01", "bob", "GET", "/import");
      await refused("E1A01", "", "POST", "/import", {"mode": "merge"});
      await refused("E1A04", "reader", "POST", "/import", {"mode": "merge"});
      expect(await all("bob"), before);
    });

    test("only here, and signed in, a request can be large", () async {
      final f = file()..["note"] = "x" * (3 << 20);
      expect((await send("bob", "merge", f)).values.toSet(), {0});
      for (final (who, path) in [("bob", "/alter/new"), ("", "/import")]) {
        // The server may hang up before it has read it all.
        try {
          final r = await call(who, "POST", path, {"mode": "merge", "data": f});
          expect(r["status"], 413);
        } on IOException catch (_) {}
      }
    });
  });

  group("friends", () {
    final flo = uuid(801), gil = uuid(802), hug = uuid(803), ida = uuid(804);
    late String one, two, three, custom, friendsGroup, everyone;

    Future<dynamic> seen(String token, [String of = "flo"]) =>
        ok(token, "GET", "/shared?user=$of");
    List<Object?> names(dynamic shared) => [
      for (final a in shared["alters"]) a["name"],
    ];
    Future<void> set(String group, Map<String, dynamic> rules) async =>
        ok("flo", "PATCH", "/groups/$group", rules);
    Future<void> assign(List<String> groups) =>
        ok("flo", "PATCH", "/friends/$gil", {"groups": groups});

    setUpAll(() async {
      who["flo"] = (flo, "user", null);
      who["gil"] = (gil, "user", null);
      who["hug"] = (hug, "user", null);
      who["ida"] = (ida, "user", null);
      for (final name in ["flo", "gil", "hug", "ida"]) {
        await ok(name, "GET", "/user");
      }
      Future<String> alter(String name) async {
        final id = (await ok("flo", "PUT", "/alter/new", {
          "alter": {"name": name},
        }))["id"];
        final fields = await ok("flo", "GET", "/fields") as List;
        String field(int type) =>
            fields.firstWhere((f) => f["type"] == type)["id"];
        await ok("flo", "PATCH", "/alter/$id", {
          "alter": {
            "name": name,
            "avatar": "https://cdn.example.com/$name-avatar",
            "banner": "https://cdn.example.com/$name-banner",
            "proxies": ["secret:text"],
            "fields": base64.encode(
              utf8.encode(
                json.encode({
                  "A": [
                    {
                      "id": field(-1),
                      "value": {"type": 1, "data": "about $name"},
                    },
                    {
                      "id": custom,
                      "value": {"type": 0, "data": "role of $name"},
                    },
                  ],
                }),
              ),
            ),
          },
        });
        return id;
      }

      await ok("flo", "POST", "/field/new", {"name": "Role", "type": 0});
      custom = (await ok("flo", "GET", "/fields") as List).firstWhere(
        (f) => f["name"] == "Role",
      )["id"];
      one = await alter("One");
      two = await alter("Two");
      three = await alter("Three");
      final groups = await ok("flo", "GET", "/groups") as List;
      expect([for (final g in groups) g["kind"]], ["friends", "everyone"]);
      friendsGroup = groups[0]["id"];
      everyone = groups[1]["id"];
    });

    test("asking, declining and accepting", () async {
      await refused("E1A00", "gil", "POST", "/friends", {"name": "nobody"});
      await refused("E0B00", "gil", "POST", "/friends", {"name": "gil"});
      await refused("E1A04", "reader", "POST", "/friends", {"name": "flo"});
      await refused("E1A01", "", "GET", "/friends");
      expect(await ok("gil", "POST", "/friends", {"name": "flo"}), {
        "state": "sent",
      });
      expect((await ok("flo", "GET", "/friends"))["incoming"][0]["id"], gil);
      // Waiting shows nothing yet.
      expect((await seen("gil"))["alters"], isEmpty);

      // Whoever was declined can't tell, or ask again.
      await ok("flo", "DELETE", "/friends/$gil", {"from": "incoming"});
      for (var i = 0; i < 2; i++) {
        expect((await ok("flo", "GET", "/friends"))["incoming"], isEmpty);
        expect((await ok("gil", "GET", "/friends"))["outgoing"], hasLength(1));
        await ok("gil", "DELETE", "/friends/$flo", {"from": "outgoing"});
        expect((await ok("gil", "GET", "/friends"))["outgoing"], isEmpty);
        await ok("gil", "POST", "/friends", {"name": "flo"});
      }

      expect(await ok("flo", "POST", "/friends", {"name": "gil"}), {
        "state": "friends",
      });
      final mine = await ok("flo", "GET", "/friends");
      expect(mine["friends"][0]["groups"], [friendsGroup]);
      expect([mine["incoming"], mine["outgoing"]], [isEmpty, isEmpty]);
      expect((await ok("gil", "GET", "/friends"))["friends"][0]["name"], "flo");
      await ok("gil", "POST", "/friends", {"name": "flo"});
      expect((await ok("flo", "GET", "/friends"))["friends"], hasLength(1));
    });

    test("friends see alters, and others nothing", () async {
      final shared = await seen("gil");
      expect(names(shared), ["One", "Two", "Three"]);
      expect(shared["count"], 3);
      final first = shared["alters"][0];
      expect(first["avatar_url"], "https://cdn.example.com/One-avatar");
      expect(first["fields"], hasLength(1));
      expect(first["fields"][0]["value"]["data"], "about One");
      // What nobody chose to show isn't even mentioned.
      expect("$shared", isNot(contains("Role")));
      expect("$shared", isNot(contains("secret")));

      final other = await seen("hug");
      expect(
        [other["alters"], other["fields"], other["count"]],
        [isEmpty, isEmpty, null],
      );
      await refused("E1A01", "", "GET", "/shared?user=flo");
      await refused("E3A01", "gil", "GET", "/alters/$flo");

      for (final (token, count) in [("gil", 3), ("hug", 0), ("", 0)]) {
        final user = await ok(token, "GET", "/user/flo");
        expect([user["alter_count"], user["fields"]], [count, isEmpty]);
        expect(user, isNot(contains("counted_alters")));
      }
      expect((await ok("flo", "GET", "/user"))["counted_alters"], 3);
    });

    test("single alters can be shown in part, or not at all", () async {
      await set(friendsGroup, {
        "alters": {
          one: {"description": false, "banner": false},
          two: {"name": false, "description": false},
          three: {"visible": false},
        },
      });
      final shared = await seen("gil");
      expect(names(shared), ["One", null]);
      final [first, second] = shared["alters"];
      expect([first["banner_url"], first["fields"]], ["", isEmpty]);
      expect(second["avatar_url"], "https://cdn.example.com/Two-avatar");
      // Not a trace of the third, in number neither.
      expect("$shared", isNot(contains(three)));
      expect(shared["count"], 2);
      expect((await ok("gil", "GET", "/user/flo"))["alter_count"], 2);
      final pages = [
        for (var i = 0; i < 2; i++)
          await ok("gil", "GET", "/shared?user=flo&skip=$i&count=1"),
      ];
      expect([for (final p in pages) p["next"]], [1, null]);

      await set(friendsGroup, {
        "alters": {
          one: null,
          two: null,
          three: {"visible": null},
        },
      });
      expect(names(await seen("gil")), ["One", "Two", "Three"]);
    });

    test("the first group that says something is right", () async {
      Future<String> make(String name, Map<String, dynamic> rules) async {
        final id = (await ok("flo", "POST", "/groups", {"name": name}))["id"];
        await set(id, rules);
        return id;
      }

      final yes = await make("Yes", {
        "all": {"name": true, custom: true, "front": true},
      });
      final no = await make("No", {
        "all": {"name": false},
        "alters": {
          one: {"visible": false},
        },
      });
      await assign([yes, no, friendsGroup]);
      var shared = await seen("gil");
      expect(names(shared), ["Two", "Three"]);
      expect(shared["fields"].map((f) => f["name"]), contains("Role"));
      await assign([no, yes, friendsGroup]);
      expect(names(await seen("gil")), [null, null]);
      await assign([friendsGroup, no]);
      expect(names(await seen("gil")), ["One", "Two", "Three"]);
      // The owner sees the same beforehand.
      final preview = await ok("flo", "GET", "/shared?id=$flo&groups=$no,$yes");
      expect(preview["alters"], isEmpty);

      // Everyone comes last, and is also for those who aren't friends.
      await set(everyone, {
        "all": {"visible": true, "name": true, "count": true},
      });
      expect(names(await seen("hug")), ["One", "Two", "Three"]);
      expect((await ok("hug", "GET", "/user/flo"))["alter_count"], 3);
      expect((await ok("", "GET", "/user/flo"))["alter_count"], 0);
      await assign([no]);
      expect(names(await seen("gil")), [null, null]);
      await assign([]);
      expect(names(await seen("gil")), ["One", "Two", "Three"]);
      await set(everyone, {
        "all": {"visible": null, "name": null, "count": null},
      });
      expect((await seen("gil"))["alters"], isEmpty);

      // Who fronts is only told where that is allowed.
      await assign([yes, friendsGroup]);
      await ok("flo", "POST", "/fronting", {"alter": one});
      expect((await seen("gil"))["alters"][0]["front"], greaterThan(0));
      await ok("flo", "DELETE", "/groups/$yes");
      expect((await seen("gil"))["alters"][0]["front"], isNull);
      expect((await ok("flo", "GET", "/friends"))["friends"][0]["groups"], [
        friendsGroup,
      ]);
      await ok("flo", "DELETE", "/groups/$no");
      await assign([friendsGroup]);
    });

    test("only one's own groups, alters and fields", () async {
      await refused("E3A00", "gil", "PATCH", "/groups/$friendsGroup", {
        "all": {"name": false},
      });
      await refused("E3A00", "gil", "PATCH", "/friends/$flo", {
        "groups": [friendsGroup],
      });
      await refused("E3A00", "flo", "PATCH", "/friends/$gil", {
        "groups": [everyone],
      });
      await refused("E3A00", "flo", "PATCH", "/friends/$hug", {"groups": []});
      await refused("E0B00", "flo", "DELETE", "/groups/$friendsGroup");
      for (final rules in [
        {
          "all": {"nonsense": true},
        },
        {
          "all": {"name": "yes"},
        },
        {
          "alters": {
            one: {"count": true},
          },
        },
        {"name": "Mine"},
        {
          "all": {fieldOf(ann, -1): true},
        },
      ]) {
        await refused("E0B00", "flo", "PATCH", "/groups/$friendsGroup", rules);
      }
      await refused("E3A01", "flo", "PATCH", "/groups/$friendsGroup", {
        "alters": {
          b1: {"name": true},
        },
      });
    });

    test("alters and folders can be left out of the count", () async {
      Future<int> count() async => (await seen("gil"))["count"];
      final out = (await ok("flo", "POST", "/folder/new", {
        "name": "Out",
        "counted": false,
      }))["id"];
      final inner = (await ok("flo", "POST", "/folder/new", {
        "name": "In",
        "parent": out,
      }))["id"];
      await ok("flo", "PUT", "/folder/$inner", {
        "alters": [one, two],
      });
      expect(await count(), 1);
      expect(names(await seen("gil")), hasLength(3));
      await ok("flo", "PATCH", "/folder/$inner", {"counted": true});
      expect(await count(), 3);
      // The lower one matters, also for those who are in both.
      await ok("flo", "PUT", "/folder/$out", {
        "alters": [one, three],
      });
      expect(await count(), 2);
      await ok("flo", "PUT", "/folder/$out", {"alters": []});
      final tag = (await ok("flo", "POST", "/tag/new", {"name": "T"}))["id"];
      await ok("flo", "PUT", "/tag/$tag", {
        "alters": [two],
      });
      await ok("flo", "PATCH", "/tag/$tag", {"counted": false});
      expect(await count(), 2);
      await ok("flo", "PATCH", "/alter/$one", {
        "alter": {"name": "One", "flags": 2},
      });
      expect(await count(), 1);
      final mine = await ok("flo", "GET", "/user");
      expect([mine["alter_count"], mine["counted_alters"]], [3, 1]);
      final data = await ok("flo", "GET", "/organize");
      expect(
        [for (final f in data["folders"]) f["counted"]],
        [false, true, false],
      );
    });

    Map<String, dynamic> file() => {
      "format": "switchboard",
      "version": 1,
      "alters": [
        {"id": uuid(701), "name": "Shown"},
        {"id": uuid(702), "name": "Hidden"},
      ],
      "folders": [
        {"id": uuid(703), "name": "F", "counted": false},
      ],
      "groups": [
        {
          "id": uuid(711),
          "kind": "friends",
          "name": "Friends",
          "all": {"visible": true, "name": true, "count": true},
          "alters": {
            uuid(702): {"visible": false},
          },
        },
        {
          "id": uuid(712),
          "kind": "custom",
          "name": "Close",
          "all": {"front": true},
        },
      ],
      "friends": [
        {
          "id": gil,
          "name": "gil",
          "groups": [uuid(712), uuid(711)],
        },
        {
          "id": uuid(799),
          "name": "gone",
          "groups": [uuid(712)],
        },
        {"id": hug, "name": "hug", "groups": []},
      ],
    };

    test("importing makes nobody a friend, and keeps their groups", () async {
      Future<dynamic> send(String mode, [Object? data]) =>
          ok("hug", "POST", "/import", {"mode": mode, "data": data ?? file()});
      final added = await send("merge");
      expect(added["friends"], 2);
      expect((await send("merge"))["friends"], 0);
      var mine = await ok("hug", "GET", "/friends");
      expect(mine["friends"], isEmpty);
      expect([for (final f in mine["imported"]) f["name"]], ["gil", "gone"]);
      final groups = await ok("hug", "GET", "/groups") as List;
      final close = groups.firstWhere((g) => g["name"] == "Close")["id"];
      expect(mine["imported"][0]["groups"], [close, groups[0]["id"]]);
      await refused("E1A00", "hug", "POST", "/friends", {"id": uuid(799)});
      await ok("hug", "DELETE", "/friends/${uuid(799)}", {"from": "imported"});

      await ok("hug", "POST", "/friends", {"id": gil});
      expect((await seen("gil", "hug"))["alters"], isEmpty);
      await ok("gil", "POST", "/friends", {"id": hug});
      mine = await ok("hug", "GET", "/friends");
      expect(mine["imported"], isEmpty);
      expect(mine["friends"][0]["groups"], [close, groups[0]["id"]]);
      // Hidden in the file, so not shown by the group that was here.
      expect(names(await seen("gil", "hug")), ["Shown"]);

      // Without the group that they had, they see nothing.
      final without = file()
        ..["groups"] = [file()["groups"][0]]
        ..["friends"] = [];
      await send("replace", without);
      mine = await ok("hug", "GET", "/friends");
      expect(mine["friends"][0]["groups"], isEmpty);
      expect((await seen("gil", "hug"))["alters"], isEmpty);
      await send("replace");
      expect(
        (await ok("hug", "GET", "/friends"))["friends"][0]["groups"],
        hasLength(2),
      );
      expect(names(await seen("gil", "hug")), ["Shown"]);

      // Files from before there were groups leave them alone.
      final before = await ok("hug", "GET", "/groups");
      final older = file()
        ..remove("groups")
        ..remove("friends");
      await send("merge", older);
      expect(await ok("hug", "GET", "/groups"), before);
      for (final bad in [
        file()..["groups"][0]["kind"] = "admin",
        file()..["groups"][0]["all"] = {"x": true},
        file()..["groups"][1]["kind"] = "friends",
        file()..["friends"][0]["id"] = "x",
      ]) {
        await refused("E0B00", "hug", "POST", "/import", {
          "mode": "merge",
          "data": bad,
        });
      }
    });

    test("friends follow an account that moves", () async {
      final old = uuid(805), now = uuid(806);
      who["kai"] = (old, "user", null);
      await ok("kai", "POST", "/friends", {"name": "flo"});
      await ok("flo", "POST", "/friends", {"name": "kai"});
      who["kai2"] = (now, "user", null);
      await syncAccount(
        pool,
        Identity(
          id: UUID.parse(now),
          username: "kai",
          access: TokenAccess.write,
          personal: false,
        ),
      );
      final friends = (await ok("flo", "GET", "/friends"))["friends"] as List;
      expect([for (final f in friends) f["id"]], [gil, now]);
    });

    test("friends see who is an employee, as Atlantis said last", () async {
      Future<void> says(bool? employee) => syncAccount(
        pool,
        Identity(
          id: UUID.parse(gil),
          username: "gil",
          access: TokenAccess.write,
          personal: false,
          employee: employee,
        ),
      );
      Future<List<Object?>> marks() async => [
        (await ok(
          "flo",
          "GET",
          "/friends",
        ))["friends"].firstWhere((f) => f["id"] == gil)["employee"],
        (await ok("flo", "GET", "/user/gil"))["employee"],
        (await seen("flo", "gil"))["employee"],
      ];
      expect(await marks(), [false, false, false]);
      await says(true);
      expect(await marks(), [true, true, true]);
      // An answer without it changes nothing.
      await says(null);
      expect(await marks(), [true, true, true]);
      expect(
        (await ok("gil", "GET", "/friends"))["friends"][0]["employee"],
        false,
      );
      await says(false);
      expect(await marks(), [false, false, false]);
    });

    test("removing somebody hides everything again, on both sides", () async {
      await ok("gil", "DELETE", "/friends/$flo", {"from": "friends"});
      expect((await seen("gil"))["alters"], isEmpty);
      expect(
        (await ok("flo", "GET", "/friends"))["friends"].map((f) => f["id"]),
        isNot(contains(gil)),
      );
    });

    test("two who ask each other at once are friends", () async {
      await Future.wait([
        ok("gil", "POST", "/friends", {"name": "ida"}),
        ok("ida", "POST", "/friends", {"name": "gil"}),
      ]);
      for (final name in ["gil", "ida"]) {
        final all = await ok(name, "GET", "/friends");
        expect(
          [all["incoming"], all["outgoing"]],
          [isEmpty, isEmpty],
          reason: name,
        );
      }
      await ok("ida", "DELETE", "/wipe");
      expect((await ok("ida", "GET", "/friends"))["friends"], isEmpty);
    });
  });

  group("backgrounds", () {
    final lou = uuid(821), max = uuid(822);
    const color = {
      "type": "color",
      "colors": ["#102030"],
      "dim": 0,
    };
    const glow = {
      "type": "gradient",
      "colors": ["#102030", "#405060", "#708090"],
      "shape": "glow",
      "angle": 45,
      "dim": 10,
    };
    const image = {"type": "image", "image": "sky", "fit": "tile", "dim": 40};
    late String alter, friends;

    Future<dynamic> seen() => ok("max", "GET", "/shared?user=lou");
    Future<void> rules(Map<String, dynamic> rules) =>
        ok("lou", "PATCH", "/groups/$friends", rules);

    setUpAll(() async {
      who["lou"] = (lou, "user", null);
      who["max"] = (max, "user", null);
      await ok("lou", "GET", "/user");
      await ok("max", "POST", "/friends", {"name": "lou"});
      await ok("lou", "POST", "/friends", {"name": "max"});
      alter = (await ok("lou", "PUT", "/alter/new", {
        "alter": {"name": "One", "background": color},
      }))["id"];
      friends = (await ok("lou", "GET", "/groups"))[0]["id"];
    });

    test("are kept, and only as the app makes them", () async {
      final alters = await ok("lou", "GET", "/alters");
      expect(alters["alters"][0]["background"], color);
      await ok("lou", "PATCH", "/alter/$alter", {
        "alter": {"name": "One", "background": image},
      });
      // Older versions of the app don't send one.
      await ok("lou", "PATCH", "/alter/$alter", {
        "alter": {"name": "One"},
      });
      expect((await ok("lou", "GET", "/alter/$alter"))["background"], image);
      await ok("lou", "PUT", "/background", {"background": glow});
      expect((await ok("lou", "GET", "/user"))["background"], glow);
      expect(
        await ok("max", "GET", "/user/lou"),
        isNot(contains("background")),
      );

      for (final bad in [
        "x",
        {"type": "video"},
        {...color, "colors": <String>[]},
        {
          ...color,
          "colors": ["red"],
        },
        {...color, "dim": 100},
        {...glow, "colors": List.filled(7, "#000000")},
        {...glow, "angle": 360},
        {...image, "image": ""},
        {...image, "image": "http://example.com/a.gif"},
        {...image, "image": "javascript:alert(1)"},
        {...image, "image": "https://example.com/${"a" * 1024}"},
      ]) {
        await refused("E0B00", "lou", "PUT", "/background", {
          "background": bad,
        });
        await refused("E0B00", "lou", "PATCH", "/alter/$alter", {
          "alter": {"name": "One", "background": bad},
        });
      }
      await refused("E0B00", "lou", "PUT", "/background", {});
      await refused("E1A04", "reader", "PUT", "/background", {
        "background": null,
      });
      await refused("E1A01", "", "PUT", "/background", {"background": null});
      expect((await ok("lou", "GET", "/user"))["background"], glow);
    });

    test("are shown to whoever may see them", () async {
      var shared = await seen();
      expect(shared["background"], glow);
      expect(shared["alters"][0]["background"], {
        ...image,
        "image": "$cdn/files/images/$lou/sky",
      });
      await rules({
        "all": {"app_background": false},
        "alters": {
          alter: {"background": false},
        },
      });
      shared = await seen();
      expect(shared["background"], isNull);
      expect(shared["alters"][0]["background"], isNull);
      expect("$shared", isNot(contains("sky")));
      // This one isn't about an alter.
      await refused("E0B00", "lou", "PATCH", "/groups/$friends", {
        "alters": {
          alter: {"app_background": true},
        },
      });

      // Everybody who is signed in, if that is wanted.
      await ok("max", "DELETE", "/friends/$lou", {"from": "friends"});
      final everyone = (await ok("lou", "GET", "/groups"))[1]["id"];
      expect((await seen())["background"], isNull);
      await ok("lou", "PATCH", "/groups/$everyone", {
        "all": {"app_background": true},
      });
      expect((await seen())["background"], glow);
      expect((await seen())["alters"], isEmpty);
      await ok("lou", "PATCH", "/groups/$everyone", {
        "all": {"app_background": null},
      });
      await rules({
        "all": {"app_background": true},
      });
    });

    test("are imported", () async {
      Map<String, dynamic> file(Object? background) => {
        "format": "switchboard",
        "version": 1,
        "background": background,
        "alters": [
          {"id": uuid(823), "name": "Two", "background": color},
        ],
        "groups": [
          {
            "id": uuid(824),
            "kind": "friends",
            "name": "Friends",
            "all": {"visible": true},
          },
        ],
      };
      Future<dynamic> send(String mode, Object? background) => ok(
        "lou",
        "POST",
        "/import",
        {"mode": mode, "data": file(background)},
      );
      Future<dynamic> now() async =>
          (await ok("lou", "GET", "/user"))["background"];
      Future<dynamic> shown() async =>
          (await ok("lou", "GET", "/groups"))[0]["all"]["app_background"];

      await send("merge", color);
      expect(await now(), glow);
      expect(await shown(), true);
      await ok("lou", "PUT", "/background", {"background": null});
      await send("merge", color);
      expect(await now(), color);
      // It was hidden in the file.
      expect(await shown(), isNull);
      await send("replace", null);
      expect(await now(), isNull);
      final alters = await ok("lou", "GET", "/alters");
      expect(alters["alters"][0]["background"], color);
      await refused("E0B00", "lou", "POST", "/import", {
        "mode": "merge",
        "data": file({"type": "color"}),
      });
      await ok("lou", "PUT", "/background", {"background": glow});
    });

    test("follow an account that moves, and go when it is wiped", () async {
      final now = uuid(825);
      await syncAccount(
        pool,
        Identity(
          id: UUID.parse(now),
          username: "lou",
          access: TokenAccess.write,
          personal: false,
        ),
      );
      who["lou2"] = (now, "user", null);
      expect((await ok("lou2", "GET", "/user"))["background"], glow);
      await ok("lou2", "DELETE", "/wipe");
      expect(await ok("lou2", "GET", "/user"), isNot(contains("background")));
    });
  });

  test("the times of a front can be corrected", () async {
    who["ivy"] = (uuid(841), "user", null);
    await ok("ivy", "GET", "/user");
    final alter = (await ok("ivy", "PUT", "/alter/new", {
      "alter": {"name": "One"},
    }))["id"];
    final now = (await ok("ivy", "POST", "/fronting", {"alter": alter}));
    await ok("ivy", "PATCH", "/fronting", {
      "front": now["id"],
      "start": now["start"] - 3600,
    });
    Future<dynamic> fronts([bool history = false]) =>
        ok("ivy", "GET", "/fronting?history=$history");
    final after = (await fronts() as List).single;
    expect(after, {
      "id": now["id"],
      "alter": alter,
      "start": now["start"] - 3600,
      "end": 0,
    });
    for (final bad in [null, 0, -5, "x", now["start"] + 7200]) {
      await refused("E0B00", "ivy", "PATCH", "/fronting", {
        "front": now["id"],
        "start": bad,
      });
    }
    // Only one's own.
    await refused("E3A00", "bob", "PATCH", "/fronting", {
      "front": now["id"],
      "start": 5,
    });
    expect((await fronts() as List).single, after);

    // One that is over can't start after its end.
    final past = await ok("ivy", "PUT", "/fronting", {
      "alter": alter,
      "start": 1000,
      "end": 2000,
    });
    await refused("E0B00", "ivy", "PATCH", "/fronting", {
      "front": past["id"],
      "start": 2001,
    });
    await ok("ivy", "PATCH", "/fronting", {"front": past["id"], "start": 1500});
    expect((await fronts(true) as List).last["start"], 1500);
    await ok("ivy", "PATCH", "/fronting", {
      "front": past["id"],
      "start": 3000,
      "end": 4000,
    });
    final moved = (await fronts(true) as List).last;
    expect([moved["start"], moved["end"]], [3000, 4000]);
    for (final end in [2999, 0, null, "x", now["start"] + 7200]) {
      await refused("E0B00", "ivy", "PATCH", "/fronting", {
        "front": past["id"],
        "start": 3000,
        "end": end,
      });
    }
    // This isn't how somebody is taken out.
    await refused("E0B00", "ivy", "PATCH", "/fronting", {
      "front": now["id"],
      "start": now["start"],
      "end": now["start"],
    });
    expect((await fronts() as List).single, after);
    // Taking them out still works.
    await ok("ivy", "PATCH", "/fronting", {"id": alter});
    expect(await fronts(), isNull);
  });

  test("a field can be a list of colors", () async {
    final id = (await ok("bob", "POST", "/field/new", {
      "name": "Flag",
      "type": 6,
    }))["id"];
    // Moving or renaming it keeps the type.
    await ok("bob", "POST", "/field/$id", {
      "name": "Pride",
      "type": 6,
      "order": 7,
    });
    expect(await ok("bob", "GET", "/field/$id"), {
      "id": id,
      "name": "Pride",
      "type": 6,
      "order": 7,
    });
    await ok("bob", "DELETE", "/field/$id");
  });

  group("the bio", () {
    final sol = uuid(831), kim = uuid(832);
    late String friends;
    Future<dynamic> seen() async =>
        (await ok("kim", "GET", "/shared?user=sol"))["bio"];
    Future<dynamic> own([String w = "sol"]) async =>
        (await ok(w, "GET", "/user"))["bio"];
    Future<void> write(Object? bio) => ok("sol", "PUT", "/bio", {"bio": bio});

    setUpAll(() async {
      who["sol"] = (sol, "user", null);
      who["kim"] = (kim, "user", null);
      await ok("sol", "GET", "/user");
      await ok("kim", "GET", "/user");
      friends = (await ok("sol", "GET", "/groups"))[0]["id"];
    });

    test("is kept, unless it is too long", () async {
      expect(await own(), isNull);
      await write("  We are **five** 🌻\n");
      expect(await own(), "We are **five** 🌻");
      await write("🌻" * 5000);
      expect((await own()).length, 10000);
      await refused("E0B02", "sol", "PUT", "/bio", {"bio": "a" * 10001});
      await refused("E0B00", "sol", "PUT", "/bio", {"bio": 5});
      await refused("E0B00", "sol", "PUT", "/bio", {});
      await refused("E1A04", "reader", "PUT", "/bio", {"bio": "x"});
      await refused("E1A01", "", "PUT", "/bio", {"bio": "x"});
      await write(" ");
      expect(await own(), isNull);
      await write("Hello");
    });

    test("is shown to friends, as far as a group allows it", () async {
      expect(await seen(), isNull);
      expect(await ok("kim", "GET", "/user/sol"), isNot(contains("bio")));
      await ok("kim", "POST", "/friends", {"name": "sol"});
      expect(await seen(), isNull);
      await ok("sol", "POST", "/friends", {"name": "kim"});
      expect(await seen(), "Hello");
      await ok("sol", "PATCH", "/groups/$friends", {
        "all": {"bio": false},
      });
      expect(await seen(), isNull);
      await ok("sol", "PATCH", "/groups/$friends", {
        "all": {"bio": true},
      });
    });

    test("is imported, and stays hidden if it was", () async {
      Future<dynamic> send(String mode, Object? bio) =>
          ok("sol", "POST", "/import", {
            "mode": mode,
            "data": {
              "format": "switchboard",
              "version": 1,
              "bio": bio,
              "groups": [
                {
                  "id": uuid(833),
                  "kind": "friends",
                  "name": "Friends",
                  "all": {"visible": true},
                },
              ],
            },
          });
      await send("merge", "From the file");
      expect(await own(), "Hello");
      expect(await seen(), "Hello");
      await write(null);
      await send("merge", "From the file");
      expect(await own(), "From the file");
      expect(await seen(), isNull);
      await send("replace", null);
      expect(await own(), isNull);
      await write("Hello");
    });

    test("follows an account that moves, and goes when it is wiped", () async {
      final now = uuid(834);
      await syncAccount(
        pool,
        Identity(
          id: UUID.parse(now),
          username: "sol",
          access: TokenAccess.write,
          personal: false,
        ),
      );
      who["sol2"] = (now, "user", null);
      expect(await own("sol2"), "Hello");
      await ok("sol2", "DELETE", "/wipe");
      expect(await own("sol2"), isNull);
    });
  });

  test("wiping leaves nothing but the account", () async {
    final bobs = await ok("bob", "GET", "/alters");
    await ok("ann", "DELETE", "/wipe");
    expect((await ok("ann", "GET", "/alters"))['total'], 0);
    expect(await ok("ann", "GET", "/organize"), {"folders": [], "tags": []});
    expect(await ok("ann", "GET", "/fields") as List, hasLength(3));
    expect(await ok("bob", "GET", "/alters"), bobs);
  });

  group("push", () {
    final phone = "a" * 64, other = "b" * 64, android = "droid:${"c" * 30}";
    Map<String, Object> ios(String token) => {
      "platform": "ios",
      "token": token,
      "sandbox": true,
    };

    test("phones and settings", () async {
      expect(await ok("ann", "GET", "/push"), {
        "ios": false,
        "android": null,
        "updates": true,
        "alerts": true,
        "requests": true,
        "fronts": true,
        "share_fronts": false,
        // As apps before 0.4.3 know them.
        "switchboard": true,
        "system": true,
      });
      await ok("ann", "PUT", "/push", {"switchboard": true, "system": false});
      expect((await ok("ann", "GET", "/push"))['system'], isFalse);
      expect((await ok("bob", "GET", "/push"))['system'], isTrue);
      expect((await ok("ann", "GET", "/push"))['alerts'], isFalse);
      await ok("ann", "PUT", "/push", {"share_fronts": true});
      final now = await ok("ann", "GET", "/push");
      expect([now['share_fronts'], now['alerts']], [true, false]);
      await ok("ann", "PUT", "/push", {"share_fronts": false});
      for (final bad in [
        {},
        {"alerts": 1},
        {"alerts": null},
        {"User": true},
        {"alerts": true, "x": true},
      ]) {
        await refused("E0B00", "ann", "PUT", "/push", bad);
      }
      await refused("E1A01", "", "GET", "/push");
      await refused("E1A04", "bot", "POST", "/push/devices", ios(phone));
      await refused("E0B00", "ann", "POST", "/push/devices", ios("../x"));
      await refused("E0B00", "ann", "POST", "/push/devices", {
        ...ios(phone),
        "platform": "windows",
      });

      Future<List<String>> phones(String user) async => [
        for (final r in (await pool.execute(
          "SELECT Token FROM PushDevices WHERE User = :u ORDER BY Token;",
          {"u": user},
        )).rows)
          "${r.colByName('Token')}",
      ];
      await ok("ann", "POST", "/push/devices", ios(phone));
      // Bob signs in on the same phone, and nobody else can take it away.
      await ok("bob", "POST", "/push/devices", ios(phone));
      expect(await phones(ann), isEmpty);
      await ok("ann", "DELETE", "/push/devices", {"token": phone});
      expect(await phones(bob), [phone]);
      await ok("bob", "DELETE", "/push/devices", {"token": phone});
      expect(await phones(bob), isEmpty);

      for (int i = 0; i < 20; i++) {
        await sql(
          "INSERT INTO PushDevices (Token, User, Platform, SeenAt) VALUES (:t, :u, 'ios', :s);",
          {"t": "old$i", "u": ann, "s": i + 1},
        );
      }
      await ok("ann", "POST", "/push/devices", ios(phone));
      final left = await phones(ann);
      expect(left, hasLength(20));
      expect(left, contains(phone));
      expect(left, isNot(contains("old0")));
      expect(await pruneDevices(pool), 19);
      await ok("bob", "POST", "/push/devices", ios(other));
      await ok("bob", "POST", "/push/devices", {
        "platform": "android",
        "token": android,
      });
    });

    test("notices of both feeds arrive once", () async {
      int now = 1000000;
      final all = <Map<String, Object?>>[], own = <Map<String, Object?>>[];
      bool allAway = false;
      List<dynamic> after(List<Map<String, Object?>> l, int id) =>
          l.where((n) => (n['id'] as int) > id).toList().reversed.toList();
      Map<String, Object?> notice(
        int id,
        String? product, {
        int age = 0,
        int? ends,
        String? link,
        String kind = "news",
      }) {
        String at(int s) => DateTime.fromMillisecondsSinceEpoch(
          s * 1000,
          isUtc: true,
        ).toIso8601String();
        return {
          "id": id,
          "product": product,
          "product_name": product?.toUpperCase(),
          "kind": kind,
          "title": "Notice $id",
          "body": "é" * 500,
          "link": link,
          "sent_at": at(now - age),
          "expires_at": ends == null ? null : at(now + ends),
        };
      }

      final apple = FakePush(), google = FakePush();
      PushService service() => PushService(
        pool: pool,
        product: "switchboard",
        now: () => now,
        senders: {"ios": apple, "android": google},
        feeds: {
          "all": (id) async {
            if (allAway) throw const HttpException("away");
            return after(all, id);
          },
          "switchboard": (id) async => after(own, id),
        },
      );
      Future<List<(String, int)>> round() async {
        apple.sent.clear();
        google.sent.clear();
        await service().checkNotices();
        await service().sendDue();
        return [
          for (final m in [...apple.sent, ...google.sent]) (m.token, m.notice),
        ];
      }

      // Those from before the server knew of phones are not sent.
      all.add(notice(1, null));
      own.add(notice(1, null));
      expect(await round(), isEmpty);

      // Ann doesn't want alerts, and gets updates.
      final update = notice(
        3,
        "switchboard",
        kind: "update",
        link: "https://example.com/a",
      );
      all.addAll([
        notice(2, null, link: "https://www.patreon.com/x"),
        update,
        notice(4, "bugvault"),
      ]);
      own.addAll([notice(2, null), update]);
      expect(
        await round(),
        unorderedEquals([
          (other, 2),
          (android, 2),
          (phone, 3),
          (other, 3),
          (android, 3),
          (other, 4),
          (android, 4),
        ]),
      );
      final m = google.sent;
      expect(m.map((m) => m.title), [
        "Notice 2",
        "Notice 3",
        "BUGVAULT: Notice 4",
      ]);
      expect(m[0].link, isNull, reason: "not in the stores");
      expect(m[1].link, "https://example.com/a");
      expect(m[0].body.runes.length, 400);
      expect(apple.sent.first.sandbox, isTrue);
      expect(await round(), isEmpty);

      // Only in the feed of a product that isn't published, while the other
      // is away. That one catches up, without sending it again.
      allAway = true;
      own.add(notice(5, "switchboard"));
      all.addAll([notice(5, "switchboard"), notice(6, null)]);
      expect((await round()).map((s) => s.$2).toSet(), {5});
      allAway = false;
      expect((await round()).map((s) => s.$2).toSet(), {6});

      // Too old, over, or about to be.
      all.addAll([
        notice(7, null, age: 90000),
        notice(8, null, ends: -1),
        notice(9, null, ends: 20),
      ]);
      apple.answer = (_) => PushResult.later;
      expect(await round(), [(other, 9), (android, 9)]);
      expect(await round(), isEmpty, reason: "waits before it tries again");
      now += 30;
      expect(await round(), isEmpty, reason: "over by now");

      all.add(notice(10, null));
      expect(await round(), [(other, 10), (android, 10)]);
      now += 30;
      apple.answer = (_) => PushResult.sent;
      expect(await round(), [(other, 10)]);

      // The app was removed.
      apple.answer = (m) =>
          m.token == other ? PushResult.gone : PushResult.sent;
      all.add(notice(11, null));
      await round();
      all.add(notice(12, null));
      expect(await round(), [(android, 12)]);

      await sql("UPDATE users SET AccountLevel = 8 WHERE ID = :u;", {"u": bob});
      all.add(notice(13, null));
      expect(await round(), isEmpty);
      await sql("UPDATE users SET AccountLevel = 0 WHERE ID = :u;", {"u": bob});
    });
  });

  group("news of friends", () {
    final mio = uuid(901), nia = uuid(902), oli = uuid(903);
    final phones = {
      for (final (i, p) in [mio, nia, oli].indexed) p: "${i + 1}" * 64,
    };
    final apple = FakePush();
    late String ada, ben, group;

    /// What arrives once some time has gone by: whose phone, title and text.
    Future<List<(String, String, String)>> arrives([int seconds = 100]) async {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000 + seconds;
      apple.sent.clear();
      await tellFronts(pool, now);
      await PushService(
        pool: pool,
        product: "switchboard",
        now: () => now,
        senders: {"ios": apple},
        feeds: {},
      ).sendDue();
      final whose = {for (final e in phones.entries) e.value: e.key};
      return [
        for (final m in apple.sent)
          if (whose[m.token] case final who?) (who, m.title, m.body),
      ];
    }

    Future<void> front(String alter) =>
        ok("mio", "POST", "/fronting", {"alter": alter});
    Future<void> leave(String alter) =>
        ok("mio", "PATCH", "/fronting", {"id": alter});
    Future<void> rules(Map<String, dynamic> rules) =>
        ok("mio", "PATCH", "/groups/$group", rules);

    setUpAll(() async {
      for (final (name, id) in [("mio", mio), ("nia", nia), ("oli", oli)]) {
        who[name] = (id, "user", null);
        await ok(name, "GET", "/user");
        await ok(name, "POST", "/push/devices", {
          "platform": "ios",
          "token": phones[id]!,
        });
      }
      Future<String> alter(String name) async => (await ok(
        "mio",
        "PUT",
        "/alter/new",
        {
          "alter": {"name": name},
        },
      ))["id"];
      ada = await alter("Ada");
      ben = await alter("Ben");
      group = (await ok("mio", "GET", "/groups") as List)[0]["id"];
      await arrives();
    });

    test("somebody who is asked hears of it once", () async {
      await ok("nia", "POST", "/friends", {"name": "mio"});
      expect(await arrives(), [
        (mio, "Friend request", "nia wants to be your friend."),
      ]);
      expect(apple.sent.single.notice, lessThan(0));
      // Not again, however often it is sent.
      await ok("nia", "POST", "/friends", {"name": "mio"});
      await ok("nia", "DELETE", "/friends/$mio", {"from": "outgoing"});
      await ok("nia", "POST", "/friends", {"name": "mio"});
      expect(await arrives(), isEmpty);
      await ok("mio", "POST", "/friends", {"name": "nia"});
      expect(await arrives(), isEmpty);

      // Taken back before it was sent.
      await ok("oli", "POST", "/friends", {"name": "nia"});
      await ok("oli", "DELETE", "/friends/$nia", {"from": "outgoing"});
      expect(await arrives(), isEmpty);

      await ok("mio", "PUT", "/push", {"requests": false});
      await ok("oli", "POST", "/friends", {"name": "mio"});
      expect(await arrives(), isEmpty);
      await ok("mio", "POST", "/friends", {"name": "oli"});
    });

    test("a front is only told if everybody involved wants it", () async {
      Future<List<(String, String, String)>> change() async {
        await front(ada);
        final told = await arrives();
        await leave(ada);
        await arrives();
        return told;
      }

      const on = {"hear_front": true}, off = {"hear_front": false};
      await rules({
        "all": {"front": true},
      });
      final friend = (await ok("mio", "GET", "/friends"))["friends"][0];
      expect([friend["tell_front"], friend["hear_front"]], [true, false]);
      expect(await change(), isEmpty, reason: "nobody asked for it");
      await ok("nia", "PATCH", "/friends/$mio", on);
      expect(await change(), isEmpty, reason: "not shared");
      await ok("mio", "PUT", "/push", {"share_fronts": true});
      final told = [(nia, "mio", "Fronting now: Ada")];
      expect(await change(), told, reason: "oli didn't ask for it");

      await ok("mio", "PATCH", "/friends/$nia", {"tell_front": false});
      expect(await change(), isEmpty, reason: "not with nia");
      await ok("mio", "PATCH", "/friends/$nia", {"tell_front": true});
      await ok("nia", "PUT", "/push", {"fronts": false});
      expect(await change(), isEmpty, reason: "nia turned all off");
      await ok("nia", "PUT", "/push", {"fronts": true});
      await ok("nia", "PATCH", "/friends/$mio", off);
      expect(await change(), isEmpty, reason: "nia turned mio off");
      await ok("nia", "PATCH", "/friends/$mio", on);
      expect(await change(), told);

      // The groups are as they were.
      expect(
        (await ok("mio", "GET", "/friends"))["friends"][0]["groups"],
        [group],
      );
      for (final bad in [
        {},
        {"tell_front": 1},
        {"groups": null},
      ]) {
        await refused("E0B00", "mio", "PATCH", "/friends/$nia", bad);
      }
      await refused("E3A00", "mio", "PATCH", "/friends/$eve", on);
    });

    test("it says no more than the groups allow", () async {
      await rules({
        "alters": {
          ben: {"front": false},
        },
      });
      await front(ben);
      expect(await arrives(), isEmpty, reason: "Ben's front is hidden");
      await front(ada);
      expect(await arrives(), [(nia, "mio", "Fronting now: Ada")]);
      await leave(ben);
      expect(await arrives(), isEmpty);
      await rules({
        "alters": {
          ada: {"name": false},
        },
      });
      await leave(ada);
      final hidden = "Not fronting any more: 1 alter whose name is hidden";
      expect(await arrives(), [(nia, "mio", hidden)]);
      await rules({
        "alters": {
          ada: {"visible": false},
        },
      });
      await front(ada);
      expect(await arrives(), isEmpty);
      await leave(ada);
      await arrives();
      await rules({
        "alters": {ada: null, ben: null},
      });
    });

    test("only what is left after a while, and once", () async {
      await front(ada);
      expect(await arrives(0), isEmpty, reason: "too early");
      await leave(ada);
      expect(await arrives(), isEmpty, reason: "a mistake");
      await front(ada);
      await front(ben);
      await leave(ada);
      expect(await arrives(), [(nia, "mio", "Fronting now: Ben")]);
      expect(await arrives(), isEmpty);
      // Correcting the past isn't news.
      await ok("mio", "PUT", "/fronting", {"alter": ada, "start": 5, "end": 9});
      expect(await arrives(), isEmpty);
      // The server couldn't send anything for a long time.
      await front(ada);
      expect(await arrives(9000), isEmpty);
      await leave(ada);
      expect(await arrives(), [(nia, "mio", "Fronting now: Ben")]);
    });

    test("what waits is dropped with the friend", () async {
      apple.answer = (_) => PushResult.later;
      await front(ada);
      expect(await arrives(), hasLength(1));
      apple.answer = (_) => PushResult.sent;
      await ok("mio", "DELETE", "/friends/$nia", {"from": "friends"});
      expect(await arrives(200), isEmpty);
      await ok("mio", "DELETE", "/wipe");
      expect(await arrives(), isEmpty);
    });
  });

  group("what people have here", () {
    final cleo = uuid(801), dan = uuid(802), eve = uuid(803);
    late List<(String, Map<String, Object>)> told;
    late List<Map<String, String>> wanted;
    Object? broken;

    Atlantis asking() => Atlantis(
      (_) async => {
        "active": true,
        "account_id": cleo,
        "username": "cleopatra",
        "role": "user",
      },
      onSeen: (who) => syncAccount(pool, who),
      data: (path, body) async {
        // Read again, as what comes out has to be JSON.
        told.add((path, json.decode(json.encode(body)).cast<String, Object>()));
        if (broken != null) throw broken!;
        if (path != "deletions") return {"usage": 0};
        wanted.removeWhere((w) => (body["done"] as List).contains(w["id"]));
        return {"deletions": [...wanted]};
      },
    );

    Map<String, (int, int)> usage((String, Map<String, Object>) said) => {
      for (final u in said.$2["usage"] as List)
        u["account_id"]: (u["bytes"], u["items"]),
    };

    Future<int> rows(String table, String column, String user) async => int.parse(
      "${(await pool.execute("SELECT COUNT(*) AS n FROM `$table` WHERE `$column` = :u;", {"u": user})).rows.first.colByName('n')}",
    );

    setUp(() async {
      told = [];
      wanted = [];
      broken = null;
      for (final (id, name) in [(cleo, "cleopatra"), (dan, "dante"), (eve, "evelyn")]) {
        await sql("DELETE FROM users WHERE ID = :id;", {"id": id});
        await sql(
          "INSERT INTO users (ID, UserName, DisplayName) VALUES (:id, :n, :n);",
          {"id": id, "n": name},
        );
      }
      await sql(
        "INSERT INTO Alters (User, ID, Name) VALUES (:u, :a, 'Ada');",
        {"u": cleo, "a": uuid(811)},
      );
      await sql(
        "INSERT INTO Fronting (ID, User, AlterID, StartTime) VALUES (:f, :u, :a, 5);",
        {"f": uuid(812), "u": cleo, "a": uuid(811)},
      );
      await sql(
        "INSERT INTO Friends (User, Friend, `Groups`, Since) VALUES (:u, :f, '[]', 1), (:f, :u, '[]', 1);",
        {"u": cleo, "f": dan},
      );
      await sql(
        "INSERT INTO ImportedFriends (User, Friend, Name, `Groups`) VALUES (:u, :f, 'cleo', '[]');",
        {"u": eve, "f": cleo},
      );
      await sql(
        "INSERT INTO DiscordMessages (MessageID, ChannelID, DiscordID, AlterID, SentAt) VALUES ('801', '1', '2', :a, 1);",
        {"a": uuid(811)},
      );
    });

    test("is measured in every table", () async {
      final before = (await measureUsage(pool))[cleo]!;
      expect(before.items, 2);
      await sql("UPDATE users SET Bio = REPEAT('a', 5000) WHERE ID = :u;", {
        "u": cleo,
      });
      await sql("UPDATE Alters SET Fields = REPEAT('b', 70000) WHERE ID = :a;", {
        "a": uuid(811),
      });
      await sql("UPDATE DiscordMessages SET ChannelID = '12345' WHERE MessageID = '801';");
      final after = (await measureUsage(pool))[cleo]!;
      expect(after.bytes - before.bytes, 5000 + 70000 + 4);
      expect(after.items, 2);
    });

    test("is told whole once a day, and otherwise when it changes", () async {
      var now = DateTime(2030);
      final keeper = DataKeeper(pool, asking(), now: () => now);
      expect(await keeper.report(), greaterThanOrEqualTo(3));
      expect(told.single.$1, "usage");
      expect(told.single.$2["all"], isTrue);
      expect(usage(told.single)[cleo]!.$2, 2);

      told.clear();
      expect(await keeper.report(), 0);
      expect(told, isEmpty);

      await sql("DELETE FROM Fronting WHERE User = :u;", {"u": cleo});
      await sql("DELETE FROM users WHERE ID = :u;", {"u": eve});
      expect(await keeper.report(), 2);
      expect(told.single.$2["all"], isFalse);
      expect(usage(told.single)[cleo]!.$2, 1);
      expect(usage(told.single)[eve], (0, 0));

      // What didn't arrive is told whole the next time.
      told.clear();
      await sql("UPDATE users SET Bio = 'x' WHERE ID = :u;", {"u": cleo});
      broken = const HttpException("away");
      await expectLater(keeper.report(), throwsException);
      broken = null;
      await keeper.report();
      expect(told.last.$2["all"], isTrue);

      told.clear();
      now = now.add(const Duration(days: 1));
      await keeper.report();
      expect(told.single.$2["all"], isTrue);
    });

    test("is deleted when they ask for it, and then confirmed", () async {
      final atlantis = asking();
      final keeper = DataKeeper(pool, atlantis);
      expect(await keeper.honor(), 0);
      await atlantis.identify("cleo.x.y");
      told.clear();

      wanted = [
        {"id": "request-1", "account_id": cleo},
        // Somebody who never was here.
        {"id": "request-2", "account_id": uuid(899)},
      ];
      expect(await keeper.honor(wait: 25), 2);
      expect(told.map((t) => t.$1), ["deletions", "deletions", "usage"]);
      expect(told[0].$2["wait"], 25);
      expect(told[0].$2["done"], isEmpty);
      expect(told[1].$2["done"], ["request-1", "request-2"]);
      expect(usage(told[2])[cleo], (0, 0));
      for (final (table, column) in [
        ("users", "ID"),
        ("Alters", "User"),
        ("Fronting", "User"),
        ("Friends", "User"),
        ("Friends", "Friend"),
        ("ImportedFriends", "Friend"),
        ("DiscordMessages", "AlterID"),
      ]) {
        final whose = table == "DiscordMessages" ? uuid(811) : cleo;
        expect(await rows(table, column, whose), 0, reason: table);
      }
      expect(await rows("users", "ID", dan), 1);
      expect(await rows("users", "ID", eve), 1);
      expect(await measureUsage(pool), isNot(contains(cleo)));
      expect(await keeper.honor(), 0);

      // They still have their account, and start anew with the same token.
      await atlantis.identify("cleo.x.y");
      expect(await rows("users", "ID", cleo), 1);
      expect(await rows("Alters", "User", cleo), 0);
    });

    test("isn't confirmed if it couldn't be deleted", () async {
      final keeper = DataKeeper(pool, asking());
      wanted = [
        {"id": "request-1", "account_id": "nonsense"},
        {"id": "request-2", "account_id": cleo},
      ];
      await expectLater(keeper.honor(), throwsFormatException);
      expect(told[1].$2["done"], ["request-2"]);
      expect(await rows("users", "ID", cleo), 0);
      expect(wanted.single["id"], "request-1");
    });

    test("doesn't lift a ban", () async {
      await sql("UPDATE users SET AccountLevel = 9 WHERE ID = :u;", {"u": cleo});
      final atlantis = asking();
      wanted = [
        {"id": "request-1", "account_id": cleo},
      ];
      expect(await DataKeeper(pool, atlantis).honor(), 1);
      expect(await rows("Alters", "User", cleo), 0);
      final left = (await pool.execute(
        "SELECT UserName, DisplayName, AccountLevel FROM users WHERE ID = :u;",
        {"u": cleo},
      )).rows.single.assoc();
      expect(left["UserName"], isNull);
      expect(left["DisplayName"], isNull);
      expect("${left["AccountLevel"]}", "8");
      await expectLater(
        atlantis.identify("cleo.x.y"),
        throwsA(isA<BannedException>()),
      );
    });

    test("is asked for the way Atlantis takes it", () async {
      final bodies = <(String, String?, Object?)>[];
      final fake = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      fake.listen((r) async {
        bodies.add((
          r.uri.path,
          r.headers.value("authorization"),
          json.decode(await utf8.decoder.bind(r).join()),
        ));
        if (r.uri.path.endsWith("usage")) r.response.statusCode = 404;
        r.response.write('{"deletions": []}');
        await r.response.close();
      });
      addTearDown(() => fake.close(force: true));
      final atlantis = Atlantis.http(
        url: Uri.parse("http://127.0.0.1:${fake.port}"),
        serverToken: "secret",
        product: "switchboard",
        onSeen: (_) async {},
      );
      expect(await atlantis.askDeletions(wait: 1, done: ["x"]), isEmpty);
      await expectLater(
        atlantis.sayUsage({}, all: true),
        throwsA(isA<AtlantisRefused>().having((e) => e.status, "status", 404)),
      );
      expect(bodies[0].$1, "/auth/data/deletions");
      expect(bodies[0].$2, "Bearer secret");
      expect(bodies[0].$3, {"wait": 1, "done": ["x"], "product": "switchboard"});
      expect(bodies[1].$3, {"all": true, "usage": [], "product": "switchboard"});
    });
  });

  test(
    "who deletes their account in Atlantis is erased, and nobody else",
    () async {
      Future<int> count(String table, String column, String user) async {
        final res = await pool.execute(
          "SELECT COUNT(*) AS `n` FROM `$table` WHERE `$column` = :u;",
          {"u": user},
        );
        return int.parse("${res.rows.first.colByName('n')}");
      }

      await sql(
        "INSERT INTO DiscordLinks (DiscordID, User, DiscordName, LinkedAt) VALUES ('77', :u, 'bob', 1);",
        {"u": bob},
      );
      await sql("REPLACE INTO DiscordSettings (User, Tag) VALUES (:u, 't');", {
        "u": bob,
      });
      final asked = <int>[];
      bool away = true;
      final atlantis = Atlantis(
        (_) async => {
          "active": true,
          "account_id": bob,
          "username": "bob",
          "role": "user",
        },
        onSeen: (_) async {},
        deleted: (after) async {
          asked.add(after);
          // The second page doesn't arrive the first time.
          if (after == 5 && away) throw const HttpException("away");
          return after == 0
              ? {
                  "deleted": [uuid(99), "nonsense"],
                  "next": 5,
                  "more": true,
                }
              : {
                  "deleted": [bob],
                  "next": 7,
                  "more": false,
                };
        },
      );
      const token = "bob.x.y";
      await atlantis.identify(token);

      await expectLater(eraseDeletedAccounts(pool, atlantis), throwsException);
      expect(await count("users", "ID", bob), 1);
      away = false;
      expect(await eraseDeletedAccounts(pool, atlantis), 1);
      expect(asked, [0, 5, 5]);
      for (final (table, column) in [
        ("users", "ID"),
        ("Alters", "User"),
        ("Fields", "User"),
        ("Fronting", "User"),
        ("Folders", "UserID"),
        ("Tags", "UserID"),
        ("DiscordLinks", "User"),
        ("PushDevices", "User"),
        ("DiscordSettings", "User"),
      ]) {
        expect(await count(table, column, bob), 0, reason: table);
      }
      expect(await count("users", "ID", ann), 1);
      expect(await count("Fields", "User", ann), greaterThan(0));

      // The same one again does no harm.
      expect(await eraseDeletedAccounts(pool, atlantis), 0);
    },
  );
}
