import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/db.dart';

/// The collections that Switchboard's images are in: the avatars of alters, and
/// everything else.
const String AVATAR_COLLECTION = "avatars", IMAGE_COLLECTION = "images";

/// The sub-CDN, as far as the migration needs it.
abstract class ImageStore {
  /// The SHA-256 of each image that [owner] has in a collection, by name.
  Future<Map<String, String>> list(String collection, String owner);

  /// Stores an image, and answers with the SHA-256 of what arrived.
  Future<String> put(
    String collection,
    String owner,
    String name,
    String type,
    Uint8List bytes,
  );

  Future<({Uint8List bytes, String type})> get(
    String collection,
    String owner,
    String name,
  );

  Future<void> delete(String collection, String owner, String name);
}

/// The formats that the CDN keeps as they are, by how a file starts. Add one
/// here, and to the collections in Atlantis, to keep more.
const Map<String, List<int>> KEPT_FORMATS = {
  "image/png": [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
  "image/gif": [0x47, 0x49, 0x46, 0x38],
};

/// The image as the CDN keeps it. Anything not in [KEPT_FORMATS] becomes a PNG,
/// as most of the old ones do: those are WebP.
///
/// Goes by what the bytes are: the old tables say WebP for everything.
({Uint8List bytes, String type, bool converted}) forCdn(Uint8List bytes) {
  for (final MapEntry(key: type, value: start) in KEPT_FORMATS.entries) {
    if (bytes.length > start.length &&
        Iterable<int>.generate(start.length)
            .every((i) => bytes[i] == start[i])) {
      return (bytes: bytes, type: type, converted: false);
    }
  }
  final image = bytes.isEmpty ? null : img.decodeImage(bytes);
  if (image == null) {
    throw FormatException("not an image (${bytes.length} bytes)");
  }
  return (bytes: img.encodePng(image), type: "image/png", converted: true);
}

/// Points addresses of the old image endpoints in [value], which is JSON, to
/// the CDN. [places] has the collection and owner of each image, such as
/// `images/<owner>`; unknown ones stay as they are.
dynamic rewriteImageUrls(
  dynamic value,
  Map<String, String> places,
  String cdnUrl,
) {
  if (value is String) {
    return value.replaceAllMapped(_oldAddress, (m) {
      final id = m[1]!.toLowerCase();
      final place = places[id];
      return place == null ? m[0]! : "$cdnUrl/files/$place/$id";
    });
  }
  if (value is List) {
    return [for (final v in value) rewriteImageUrls(v, places, cdnUrl)];
  }
  if (value is Map) {
    return {
      for (final e in value.entries)
        e.key: rewriteImageUrls(e.value, places, cdnUrl),
    };
  }
  return value;
}

final RegExp _oldAddress = RegExp(
  r'https?://api(?:test)?\.systemswitchboard\.com/(?:images|avatar)/'
  r'([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})(?![0-9a-f-])(?:\?[\w=&.%-]*)?',
  caseSensitive: false,
);

class ImageMigrationReport {
  int found = 0, copied = 0, alreadyThere = 0, converted = 0;
  int altersChanged = 0, foldersChanged = 0;

  /// Files on the CDN that went from somebody's old ID to their present one,
  /// and those under old IDs that were deleted, copied before or not.
  int moved = 0, removed = 0;
  final problems = <String>[];

  /// Everything in the old tables is on the CDN.
  bool get complete => problems.isEmpty && copied + alreadyThere == found;
}

/// Copies the images in the `Avatars` and `Images` tables to the CDN. Before
/// that, moves what is there under an ID that somebody had before, see
/// `MovedAccounts`.
///
/// Can be run again and again: what is there already is left alone. The old
/// tables aren't changed; see [deleteOldImages].
class ImageMigration {
  final MySQLConnectionPool pool;
  final ImageStore store;
  final String cdnUrl;

  /// False only looks, and changes nothing anywhere.
  final bool apply;
  final void Function(String line) log;

  ImageMigration({
    required this.pool,
    required this.store,
    required this.cdnUrl,
    required this.apply,
    this.log = print,
  });

  Future<ImageMigrationReport> run() async {
    final report = ImageMigrationReport();
    final places = <String, String>{};
    final avatars = <String>{};
    final onCdn = <String, Map<String, String>>{};

    /// Those that didn't get to the CDN. Whoever has one is left alone.
    final failed = <String>{};

    /// So many at once aren't about the images any more.
    const most = 5;
    var inARow = 0;

    await _moveFiles(onCdn, report);

    for (final (table, key, owner, collection) in const [
      ("Avatars", "AlterId", "User", AVATAR_COLLECTION),
      ("Images", "ImageID", "OwnerID", IMAGE_COLLECTION),
    ]) {
      final rows = await pool.execute(
        "SELECT `$key` AS id, `$owner` AS owner FROM `$table` ORDER BY `$owner`, `$key`;",
      );
      log("$table: ${rows.rows.length}");
      for (final row in rows.rows) {
        report.found++;
        final id = dbString(row.colByName('id')).toLowerCase();
        final user = dbString(row.colByName('owner')).toLowerCase();
        try {
          final place = "$collection/$user";
          final there = onCdn[place] ??= await store.list(collection, user);
          if (await _copy(table, key, id, collection, user, there, report)) {
            places[id] = place;
            if (table == "Avatars") avatars.add(id);
          }
          inARow = 0;
        } catch (e) {
          failed.add(id);
          final problem = "$table $id of $user: $e";
          report.problems.add(problem);
          log("  $problem");
          // Before any alter is changed, as the others weren't tried.
          if (++inARow == most) {
            throw StateError("Stopped, because $most images in a row failed.");
          }
        }
      }
    }
    await _pointAlters(places, avatars, failed, report);
    await _pointFolders(places, report);
    return report;
  }

  /// Moves the files of accounts that have another ID now. An old file is only
  /// deleted once all of that collection arrived, and nothing points to it.
  Future<void> _moveFiles(
    Map<String, Map<String, String>> onCdn,
    ImageMigrationReport report,
  ) async {
    final accounts = await pool.execute(
      "SELECT `OldID`, `NewID` FROM `MovedAccounts` ORDER BY `OldID`;",
    );
    for (final row in accounts.rows) {
      final old = dbString(row.colByName('OldID')).toLowerCase();
      final now = dbString(row.colByName('NewID')).toLowerCase();
      // Would delete what was just copied.
      if (old.isEmpty || old == now) continue;
      for (final collection in const [AVATAR_COLLECTION, IMAGE_COLLECTION]) {
        try {
          final files = await store.list(collection, old);
          if (now.isNotEmpty) {
            final there = onCdn["$collection/$now"] ??= await store.list(
              collection,
              now,
            );
            for (final MapEntry(key: name, value: hash) in files.entries) {
              if (there[name] == hash) continue;
              if (there.containsKey(name)) {
                throw StateError("$now has a different image named $name");
              }
              if (apply) {
                final file = await store.get(collection, old, name);
                if (sha256.convert(file.bytes).toString() != hash) {
                  throw StateError("$name was not downloaded whole");
                }
                final arrived = await store.put(
                  collection,
                  now,
                  name,
                  file.type,
                  file.bytes,
                );
                if (arrived != hash) throw StateError("$name arrived damaged");
              }
              there[name] = hash;
              report.moved++;
            }
            // Even without files, as an app may have saved an old address.
            if (apply) await _pointToOwner(collection, old, now);
          }
          for (final name in files.keys) {
            if (apply) await store.delete(collection, old, name);
            report.removed++;
          }
        } catch (e) {
          final problem = "Moving $collection of $old to $now: $e";
          report.problems.add(problem);
          log("  $problem");
        }
      }
    }
    if (report.removed > 0) {
      log(
        "Under old IDs: ${report.removed} ${apply ? "moved or deleted" : "to move or delete"}",
      );
    }
  }

  Future<void> _pointToOwner(String collection, String old, String now) async {
    final from = "$cdnUrl/files/$collection/$old/";
    final to = "$cdnUrl/files/$collection/$now/";
    for (final (table, column) in const [
      ("Alters", "Avatar"),
      ("Alters", "Banner"),
      ("Alters", "Fields"),
      ("Folders", "Description"),
    ]) {
      await pool.execute(
        "UPDATE `$table` SET `$column` = REPLACE(`$column`, :from, :to) "
        "WHERE INSTR(`$column`, :from) > 0;",
        {"from": from, "to": to},
      );
    }
  }

  Future<bool> _copy(
    String table,
    String key,
    String id,
    String collection,
    String user,
    Map<String, String> there,
    ImageMigrationReport report,
  ) async {
    final res = await pool.execute(
      "SELECT `ImageBinary` FROM `$table` WHERE `$key` = :id LIMIT 1;",
      {"id": id},
    );
    // Deleted since the list was made.
    if (res.rows.isEmpty) {
      report.found--;
      return false;
    }
    final original = dbBytes(res.rows.first.colByName('ImageBinary'));
    // Decoding a large image takes a while; don't hold up anything else.
    final (:bytes, :type, :converted) = await Isolate.run(
      () => forCdn(original),
    );
    final hash = sha256.convert(bytes).toString();
    if (there[id] == hash) {
      report.alreadyThere++;
      return true;
    }
    // Replaces a copy that wasn't converted, but never anything else.
    if (there.containsKey(id) &&
        there[id] != sha256.convert(original).toString()) {
      throw StateError("the CDN has a different image of that name");
    }
    if (converted) report.converted++;
    if (apply) {
      final arrived = await store.put(collection, user, id, type, bytes);
      if (arrived != hash) throw StateError("arrived damaged");
      there[id] = hash;
    }
    report.copied++;
    if (report.copied % (apply ? 25 : 100) == 0) {
      log("  ${report.copied} ${apply ? "copied" : "would be copied"}");
    }
    return true;
  }

  Future<void> _pointAlters(
    Map<String, String> places,
    Set<String> avatars,
    Set<String> failed,
    ImageMigrationReport report,
  ) async {
    final moved = await _moved();
    final ids = await pool.execute("SELECT `ID` FROM `Alters`;");
    for (final row in ids.rows) {
      final id = dbString(row.colByName('ID'));
      try {
        final res = await pool.execute(
          "SELECT `User`, `Avatar`, `Fields` FROM `Alters` WHERE `ID` = :id;",
          {"id": id},
        );
        if (res.rows.isEmpty) continue;
        final oldAvatar = dbStringOrNull(res.rows.first.colByName('Avatar'));
        final oldFields = dbBytes(res.rows.first.colByName('Fields'));

        final user = dbString(res.rows.first.colByName('User')).toLowerCase();
        final alter = id.toLowerCase();
        if (failed.contains(alter) ||
            failed.contains(oldAvatar?.toLowerCase())) {
          continue;
        }

        // The old app showed the image that belongs to the alter, whatever it
        // said here, unless this was an address. That is so until the alter
        // was moved: from then on, this is what somebody chose.
        final first = avatars.contains(alter) && !moved.contains(alter);
        var avatar = oldAvatar ?? "";
        if (avatar.startsWith("http")) {
          avatar = rewriteImageUrls(avatar, places, cdnUrl) as String;
        } else if (avatar.isNotEmpty &&
            !places.containsKey(avatar.toLowerCase()) &&
            (await store.list(IMAGE_COLLECTION, user)).containsKey(avatar)) {
          // Chosen in the new app, before this ran.
        } else if (first) {
          avatar = "$cdnUrl/files/${places[alter]}/$alter";
        } else if (avatars.contains(avatar.toLowerCase())) {
          // An earlier version of this had them among the other images, where
          // a mere name still points to.
          final old = avatar.toLowerCase();
          avatar = "$cdnUrl/files/${places[old]}/$old";
        } else if (!places.containsKey(avatar.toLowerCase())) {
          avatar = "";
        }

        var fields = oldFields;
        if (oldFields.isNotEmpty) {
          final before = json.decode(utf8.decode(oldFields));
          final after = rewriteImageUrls(before, places, cdnUrl);
          if (json.encode(before) != json.encode(after)) {
            fields = utf8.encode(json.encode(after));
          }
        }
        if (avatar == (oldAvatar ?? "") && identical(fields, oldFields)) {
          if (first && apply) await _setMoved(alter);
          continue;
        }
        if (apply) {
          // Only if nobody changed the alter meanwhile.
          final done = await pool.execute(
            "UPDATE `Alters` SET `Avatar` = :avatar, `Fields` = :fields "
            "WHERE `ID` = :id AND `Avatar` <=> :oldAvatar AND COALESCE(`Fields`, '') = :oldFields;",
            {
              "avatar": avatar,
              "fields": fields,
              "id": id,
              "oldAvatar": oldAvatar,
              "oldFields": oldFields,
            },
          );
          if (done.affectedRows == BigInt.zero) {
            throw StateError("was changed meanwhile; run this again");
          }
          if (first) await _setMoved(alter);
        }
        report.altersChanged++;
      } catch (e) {
        report.problems.add("Alter $id: $e");
      }
    }
  }

  /// The alters whose old avatar was already given to them.
  Future<Set<String>> _moved() async {
    if (apply) {
      await pool.execute(
        "CREATE TABLE IF NOT EXISTS `AvatarsMoved` (`AlterId` varchar(64) NOT NULL PRIMARY KEY);",
      );
    } else {
      final res = await pool.execute(
        "SELECT 1 FROM `information_schema`.`TABLES` WHERE `TABLE_SCHEMA` = DATABASE() AND `TABLE_NAME` = 'AvatarsMoved';",
      );
      if (res.rows.isEmpty) return {};
    }
    final res = await pool.execute("SELECT `AlterId` FROM `AvatarsMoved`;");
    return {for (final r in res.rows) dbString(r.colByName('AlterId'))};
  }

  Future<void> _setMoved(String alter) => pool.execute(
    "INSERT IGNORE INTO `AvatarsMoved` (`AlterId`) VALUES (:id);",
    {"id": alter},
  );

  Future<void> _pointFolders(
    Map<String, String> places,
    ImageMigrationReport report,
  ) async {
    final res = await pool.execute(
      "SELECT `ID`, `Description` FROM `Folders` WHERE `Description` LIKE '%systemswitchboard.com/%';",
    );
    for (final row in res.rows) {
      final before = dbString(row.colByName('Description'));
      final after = rewriteImageUrls(before, places, cdnUrl) as String;
      if (after == before) continue;
      if (apply) {
        await pool.execute(
          "UPDATE `Folders` SET `Description` = :after WHERE `ID` = :id AND `Description` = :before;",
          {
            "after": after,
            "before": before,
            "id": dbString(row.colByName('ID')),
          },
        );
      }
      report.foldersChanged++;
    }
  }
}

/// Empties the old tables, if every image in them is on the CDN. Answers with
/// what is missing otherwise, and leaves them alone.
Future<List<String>> deleteOldImages(
  MySQLConnectionPool pool,
  ImageStore store,
  String cdnUrl,
) async {
  final check = await ImageMigration(
    pool: pool,
    store: store,
    cdnUrl: cdnUrl,
    apply: false,
    log: (_) {},
  ).run();
  if (check.problems.isNotEmpty) return check.problems;
  if (check.removed > 0) {
    return ["${check.removed} images on the CDN are still under an old ID"];
  }
  if (check.copied > 0) return ["${check.copied} images aren't on the CDN yet"];
  if (check.altersChanged + check.foldersChanged > 0) {
    return ["Some alters or folders still point to the old images"];
  }
  await pool.execute("DELETE FROM `Avatars`;");
  await pool.execute("DELETE FROM `Images`;");
  await pool.execute("DROP TABLE IF EXISTS `AvatarsMoved`;");
  return [];
}

/// The real sub-CDN, as somebody who is staff in Atlantis: they may change
/// everyone's files there.
class CdnImageStore implements ImageStore {
  final Uri atlantis;
  final String cdnUrl;
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10);
  late String _access;
  late String _refresh;
  late DateTime _renewAt;

  final void Function(String line) log;

  /// How long to wait before each further attempt, when the CDN has trouble.
  final List<Duration> waits;

  /// How long one request may take.
  final Duration timeout;

  CdnImageStore({
    required this.atlantis,
    required this.cdnUrl,
    this.log = print,
    this.waits = const [
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 10),
    ],
    this.timeout = const Duration(minutes: 2),
  });

  /// Throws [SecondFactorRequired] if [code] is needed.
  Future<void> signIn(String username, String password, {String? code}) =>
      _tokens("/auth/login", {
        "username": username,
        "password": password,
        "code": ?code,
      });

  /// Throws if whoever signed in can't change everyone's files, or a collection
  /// is missing, or the CDN can't store anything. Otherwise that would only turn
  /// out once files are copied. Uploads a tiny image to each collection, for an
  /// account that doesn't exist, and deletes it again.
  Future<void> checkAccess() async {
    for (final collection in const [AVATAR_COLLECTION, IMAGE_COLLECTION]) {
      try {
        // Everyone's files, which only staff may see.
        await _files("GET", collection, "");
      } on HttpException catch (e) {
        throw HttpException(
          "The collection \"$collection\" on the CDN: ${e.message} This needs "
          "an account with the role developer or admin in Atlantis.",
        );
      }
      const owner = "00000000-0000-4000-8000-000000000000", name = "test";
      final image = img.encodePng(img.Image(width: 1, height: 1));
      try {
        await put(collection, owner, name, "image/png", image);
        await _files("DELETE", collection, "$owner/$name");
      } on HttpException catch (e) {
        throw HttpException(
          "A test upload to the collection \"$collection\" failed: ${e.message} "
          "If the CDN had an internal error, its log says why. Often its data "
          "folder doesn't belong to the user that it runs as, 65532.",
        );
      }
    }
  }

  Future<void> signOut() async {
    await _json("POST", atlantis.resolve("/auth/logout"), {
      "refresh_token": _refresh,
    });
    _client.close();
  }

  Future<void> _tokens(String path, Map<String, dynamic> body) async {
    final (status, js) = await _json("POST", atlantis.resolve(path), body);
    if (status != 200) {
      final error = js['error'] as Map<String, dynamic>? ?? const {};
      if (error['code'] == "second_factor_required")
        throw SecondFactorRequired();
      throw HttpException("${error['message'] ?? 'Atlantis answered $status'}");
    }
    _access = js['access_token'] as String;
    _refresh = js['refresh_token'] as String;
    _renewAt = DateTime.now().add(const Duration(minutes: 10));
  }

  Future<(int, Map<String, dynamic>)> _json(
    String method,
    Uri url,
    Map<String, dynamic> body,
  ) async {
    final request = await _client.openUrl(method, url);
    request.headers.contentType = ContentType.json;
    request.add(utf8.encode(json.encode(body)));
    return _answer(await request.close());
  }

  Future<(int, Map<String, dynamic>)> _answer(HttpClientResponse r) async {
    final text = await utf8.decoder.bind(r).join();
    try {
      return (r.statusCode, json.decode(text) as Map<String, dynamic>);
    } catch (_) {
      return (r.statusCode, <String, dynamic>{});
    }
  }

  static Map<String, dynamic> _decode(List<int> body) {
    try {
      return json.decode(utf8.decode(body)) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  Future<Map<String, dynamic>> _files(
    String method,
    String collection,
    String path, {
    String? type,
    Uint8List? bytes,
  }) async => _decode(
    (await _request(
      method,
      collection,
      path,
      contentType: type,
      bytes: bytes,
    )).bytes,
  );

  Future<({Uint8List bytes, String type})> _request(
    String method,
    String collection,
    String path, {
    String? contentType,
    Uint8List? bytes,
  }) async {
    if (DateTime.now().isAfter(_renewAt)) {
      await _tokens("/auth/refresh", {"refresh_token": _refresh});
    }
    for (var attempt = 0; ; attempt++) {
      String problem;
      var again = true;
      try {
        final (:status, :type, :body) = await _once(
          method,
          collection,
          path,
          contentType,
          bytes,
        ).timeout(timeout);
        if (status >= 200 && status < 300) return (bytes: body, type: type);
        again = status == 429 || status >= 500;
        final error = _decode(body)['error'];
        problem = error is Map ? "${error['message']}" : "No reason given.";
        problem = "$problem (The CDN answered $status.)";
      } on TimeoutException {
        problem = "The CDN didn't answer within ${timeout.inSeconds} seconds.";
      } on SocketException catch (e) {
        problem = "The CDN can't be reached: ${e.message}.";
      }
      if (!again || attempt == waits.length) throw HttpException(problem);
      log("  $problem Trying again in ${waits[attempt].inSeconds} seconds.");
      await Future<void>.delayed(waits[attempt]);
    }
  }

  Future<({int status, String type, Uint8List body})> _once(
    String method,
    String collection,
    String path,
    String? type,
    Uint8List? bytes,
  ) async {
    final request = await _client.openUrl(
      method,
      Uri.parse("$cdnUrl/files/$collection${path.isEmpty ? "" : "/$path"}"),
    );
    request.headers.set(HttpHeaders.authorizationHeader, "Bearer $_access");
    if (bytes != null) {
      request.headers.set(HttpHeaders.contentTypeHeader, type!);
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    final reply = await request.close();
    final body = BytesBuilder(copy: false);
    await reply.forEach(body.add);
    return (
      status: reply.statusCode,
      type: reply.headers.contentType?.mimeType ?? "",
      body: body.takeBytes(),
    );
  }

  @override
  Future<Map<String, String>> list(String collection, String owner) async => {
    for (final f in (await _files("GET", collection, owner))['files'] as List)
      f['name'] as String: f['sha256'] as String,
  };

  @override
  Future<String> put(
    String collection,
    String owner,
    String name,
    String type,
    Uint8List bytes,
  ) async =>
      (await _files(
            "PUT",
            collection,
            "$owner/$name",
            type: type,
            bytes: bytes,
          ))['sha256']
          as String;

  @override
  Future<({Uint8List bytes, String type})> get(
    String collection,
    String owner,
    String name,
  ) => _request("GET", collection, "$owner/$name");

  @override
  Future<void> delete(String collection, String owner, String name) =>
      _files("DELETE", collection, "$owner/$name");
}

class SecondFactorRequired implements Exception {}
