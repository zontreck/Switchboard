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
import 'package:switchboardd/server/image_migration.dart';
import 'package:switchboardd/server/maintenance.dart';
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

  test("old folders became a tree", () async {
    final data = await ok("ann", "GET", "/organize");
    final folders = {for (final f in data['folders']) f['name']: f};
    expect(folders.keys, unorderedEquals(["Work", "Sub", "Listed"]));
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

  test("a name that somebody else still has is left to them", () async {
    // Banned, so it isn't moved.
    who["amy"] = (uuid(5), "user", null);
    await sql("INSERT INTO users (ID, UserName, AccountLevel) VALUES (:id, 'amy', 9);", {
      "id": uuid(6),
    });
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
        "alter": {"name": "New", "parent": "00000000-0000-0000-0000-000000000000", "subid": 0},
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
      expect(fields, {for (final t in [-1, -2, -3]) field(100, t)});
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
      await sql(
        "UPDATE Alters SET Banner = :b, Fields = :f WHERE ID = :id;",
        {
          "b": "$cdn/files/images/$before/pic",
          "f": utf8.encode(
            '{"A":[{"id":"${uuid(9101)}","value":{"type":0,"data":"![]($cdn/files/images/$before/pic) $cdn/files/images/$ann/theirs"}}]}',
          ),
          "id": uuid(101),
        },
      );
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

  test("folders and tags", () async {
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
    expect(find("tags", tag)['alters'], [a1]);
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
    await executeCronJobs(pool);
    await ok("ann", "DELETE", "/discord", {"discord_id": discord});
    await refused("E3A00", "bot", "GET", "/discord/messages/99");
    await refused("E3A00", "bot", "GET", "/discord/users/$discord");
  });

  test("wiping leaves nothing but the account", () async {
    await ok("ann", "DELETE", "/wipe");
    expect((await ok("ann", "GET", "/alters"))['total'], 0);
    expect(await ok("ann", "GET", "/organize"), {"folders": [], "tags": []});
    expect(await ok("ann", "GET", "/fields") as List, hasLength(3));
    expect((await ok("bob", "GET", "/alters"))['total'], 1);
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
        "switchboard": true,
        "system": true,
      });
      await ok("ann", "PUT", "/push", {"switchboard": true, "system": false});
      expect((await ok("ann", "GET", "/push"))['system'], isFalse);
      expect((await ok("bob", "GET", "/push"))['system'], isTrue);
      await refused("E0B00", "ann", "PUT", "/push", {"system": true});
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
      }) {
        String at(int s) => DateTime.fromMillisecondsSinceEpoch(
          s * 1000,
          isUtc: true,
        ).toIso8601String();
        return {
          "id": id,
          "product": product,
          "product_name": product?.toUpperCase(),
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

      // Ann doesn't want the system's, and gets Switchboard's.
      final update = notice(3, "switchboard", link: "https://example.com/a");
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
