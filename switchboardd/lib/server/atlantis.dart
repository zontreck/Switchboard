import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:libac_dart/utils/Hashing.dart';
import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/users.dart';

/// What the token of a request allows.
enum TokenAccess { read, write, admin }

/// Who is making a request, as Atlantis says. Accounts, passwords and tokens
/// all live there; this server only keeps the account's ID and its data.
class Identity {
  final UUID id;
  final String username;
  final TokenAccess access;

  /// True for a personal access token, false for somebody who signed in.
  final bool personal;

  /// Works for Astara Studios, which is only shown and allows nothing. Null if
  /// Atlantis didn't say.
  final bool? employee;

  Identity({
    required this.id,
    required this.username,
    required this.access,
    required this.personal,
    this.employee,
  });

  /// May see and change other accounts' data.
  bool get isAdmin => access == TokenAccess.admin;
  bool get canWrite => access != TokenAccess.read;
}

/// The account is banned on this server.
class BannedException implements Exception {}

/// Atlantis could not be asked. The token may be perfectly fine.
class AtlantisUnavailable implements Exception {
  final Object cause;
  AtlantisUnavailable(this.cause);
  @override
  String toString() => "Atlantis can't be reached: $cause";
}

/// Reads an answer of `POST /auth/introspect`, or null if the token is no good.
Identity? identityFromIntrospection(Map<String, dynamic> js) {
  if (js['active'] != true) return null;
  final id = js['account_id'];
  final username = js['username'];
  if (id is! String || !UUID.validate(id) || username is! String) return null;

  final personal = js.containsKey('access');
  final TokenAccess access;
  if (personal) {
    // Anything unknown gets the least.
    access = switch (js['access']) {
      'admin' => TokenAccess.admin,
      'write' => TokenAccess.write,
      _ => TokenAccess.read,
    };
  } else {
    access = js['role'] == 'admin' ? TokenAccess.admin : TokenAccess.write;
  }
  return Identity(
    id: UUID.parse(id),
    username: username,
    access: access,
    personal: personal,
    employee: js['employee'] is bool ? js['employee'] : null,
  );
}

/// Whether [token] looks like something Atlantis could have made, so that
/// nonsense isn't passed on. Machine tokens (`atl_`) are never accepted here.
bool looksLikeToken(String token) =>
    token.length <= 4096 &&
    (RegExp(r'^atp_[A-Za-z0-9_-]{20,}$').hasMatch(token) ||
        RegExp(r'^[\w-]+\.[\w-]+\.[\w-]+$').hasMatch(token));

typedef Introspect = Future<Map<String, dynamic>> Function(String token);

/// The accounts that were deleted, after what an earlier answer had as `next`.
typedef Deleted = Future<Map<String, dynamic>> Function(int after);

/// A question about what this server has of people: `POST /auth/data/...`.
typedef AskData = Future<Map<String, dynamic>> Function(
  String path,
  Map<String, Object> body,
);

/// Atlantis answered, but not with what it was asked for.
class AtlantisRefused extends HttpException {
  final int status;
  AtlantisRefused(String path, this.status) : super("$path answered $status");
}

/// Asks Atlantis whose token a request came with, and remembers the answer for
/// a minute.
class Atlantis {
  /// How long an answer counts: a deleted token works that much longer.
  static const goodFor = Duration(seconds: 60);
  static const badFor = Duration(seconds: 10);
  static const _mostRemembered = 10000;

  final Introspect _introspect;
  final Deleted? _deleted;
  final AskData? _data;
  final DateTime Function() _now;

  /// Runs once for each fresh answer, before it is used.
  final Future<void> Function(Identity who) onSeen;

  final _answers = <String, ({DateTime until, Identity? who})>{};
  final _asking = <String, Future<Identity?>>{};

  Atlantis(
    this._introspect, {
    required this.onSeen,
    this._deleted,
    this._data,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  factory Atlantis.http({
    required Uri url,
    required String serverToken,
    required String product,
    required Future<void> Function(Identity who) onSeen,
  }) {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..idleTimeout = const Duration(seconds: 30);
    Future<Map<String, dynamic>> post(
      String path,
      Map<String, Object> body,
    ) async {
      final request = await client.postUrl(url.resolve(path));
      request.followRedirects = false;
      request.headers
        ..contentType = ContentType.json
        ..set(HttpHeaders.authorizationHeader, "Bearer $serverToken");
      request.add(utf8.encode(json.encode({...body, "product": product})));
      final response = await request.close();
      final text = await utf8.decoder.bind(response).join();
      if (response.statusCode != 200) {
        throw AtlantisRefused(path, response.statusCode);
      }
      return json.decode(text) as Map<String, dynamic>;
    }

    return Atlantis(
      (token) => post('/auth/introspect', {"token": token, "personal": true}),
      deleted: (after) => post('/auth/deleted', {"after": after}),
      data: (path, body) => post('/auth/data/$path', body),
      onSeen: onSeen,
    );
  }

  int _deletedUntil = 0;

  /// Hands [erase] everyone who deleted their account since the last time, and
  /// the first time all of them, in case a backup brought somebody back. Those
  /// of the last minutes come twice, as a remembered token may still have let
  /// them write something. If anything fails, the same ones come again.
  Future<void> forEachDeleted(Future<void> Function(UUID account) erase) async {
    final deleted = _deleted;
    if (deleted == null) return;
    while (true) {
      final js = await deleted(_deletedUntil)
          .timeout(const Duration(seconds: 30));
      for (final id in js['deleted'] as List) {
        if (id is! String || !UUID.validate(id)) continue;
        final account = UUID.parse(id);
        forget(account);
        await erase(account);
      }
      _deletedUntil = js['next'] as int;
      if (js['more'] != true) return;
    }
  }

  /// Asks anew the next time that [account] makes a request.
  void forget(UUID account) {
    final id = account.toString().toLowerCase();
    _answers.removeWhere((_, a) => a.who?.id.toString().toLowerCase() == id);
  }

  /// Says how much this server has of these accounts. With [all], nobody else
  /// has anything here.
  Future<void> sayUsage(
    Map<String, ({int bytes, int items})> usage, {
    bool all = false,
  }) async {
    await _data
        ?.call("usage", {
          "all": all,
          "usage": [
            for (final MapEntry(:key, :value) in usage.entries)
              {"account_id": key, "bytes": value.bytes, "items": value.items},
          ],
        })
        .timeout(const Duration(seconds: 30));
  }

  /// Who wants their data deleted. If that is nobody, it waits for up to [wait]
  /// seconds. The requests in [done] don't come again.
  Future<List<({String request, String account})>> askDeletions({
    int wait = 0,
    List<String> done = const [],
  }) async {
    final js = await _data
        ?.call("deletions", {"wait": wait, "done": done})
        .timeout(Duration(seconds: wait + 30));
    return [
      for (final d in js?['deletions'] as List? ?? const [])
        (request: "${d['id']}", account: "${d['account_id']}"),
    ];
  }

  Future<Identity?> identify(String token) {
    if (!looksLikeToken(token)) return Future.value(null);
    final key = Hashing.sha256Hash(token);
    final known = _answers[key];
    if (known != null) {
      if (known.until.isAfter(_now())) return Future.value(known.who);
      _answers.remove(key);
    }
    return _asking[key] ??= _ask(key, token).whenComplete(() {
      _asking.remove(key);
    });
  }

  Future<Identity?> _ask(String key, String token) async {
    final Identity? who;
    try {
      who = identityFromIntrospection(
        await _introspect(token).timeout(const Duration(seconds: 10)),
      );
    } catch (e) {
      throw AtlantisUnavailable(e);
    }
    if (who != null) await onSeen(who);
    if (_answers.length >= _mostRemembered) _answers.clear();
    _answers[key] = (
      until: _now().add(who == null ? badFor : goodFor),
      who: who,
    );
    return who;
  }
}

/// Makes sure the account exists here, and carries its present name.
///
/// Accounts imported into Atlantis kept their ID, so their data is found again.
/// Whoever had an account of that name there before the import has another ID,
/// and gets their data by [_adopt]. That goes by the name alone: nobody can
/// change theirs in Atlantis, so somebody else can only have it after the account
/// was deleted. [beforeMove] has to erase those here first. If it fails, nobody
/// is moved, and it is tried again later.
Future<void> syncAccount(
  MySQLConnectionPool pool,
  Identity who, {
  Future<void> Function()? beforeMove,
}) async {
  // One at a time for each account, as an app can sign in with several tokens
  // at once.
  final id = who.id.toString();
  while (_syncing[id] != null) {
    await _syncing[id];
  }
  final done = Completer<void>();
  _syncing[id] = done.future;
  try {
    await _syncAccount(pool, who, beforeMove);
  } finally {
    _syncing.remove(id);
    done.complete();
  }
}

final _syncing = <String, Future<void>>{};

Future<void> _syncAccount(
  MySQLConnectionPool pool,
  Identity who,
  Future<void> Function()? beforeMove,
) async {
  final id = who.id.toString();
  final employee = who.employee == true ? 1 : 0;
  final res = await pool.execute(
    "SELECT `UserName`, `AccountLevel`, `Employee` FROM `users` WHERE `ID` = :id LIMIT 1;",
    {"id": id},
  );
  if (res.rows.isEmpty) {
    await pool.execute(
      "INSERT IGNORE INTO `users` (`ID`, `UserName`, `DisplayName`, `Employee`) VALUES (:id, NULL, :name, :employee);",
      {"id": id, "name": who.username, "employee": employee},
    );
    await sanityCheckUserFields(pool, who.id);
  } else {
    final level =
        int.tryParse("${res.rows.first.colByName('AccountLevel')}") ?? 0;
    if (level & USER_LEVEL_BANNED == USER_LEVEL_BANNED) throw BannedException();
    if (who.employee != null &&
        dbInt(res.rows.first.colByName('Employee')) != employee) {
      await pool.execute(
        "UPDATE `users` SET `Employee` = :employee WHERE `ID` = :id;",
        {"id": id, "employee": employee},
      );
    }
    final current = res.rows.first.colByName('UserName');
    if (current?.toString() == who.username) return;
  }
  final others = await pool.execute(
    "SELECT 1 FROM `users` WHERE `UserName` = :name AND `ID` <> :id LIMIT 1;",
    {"id": id, "name": who.username},
  );
  // Not for personal tokens, which may be in the hands of a program.
  if (others.rows.isNotEmpty && !who.personal) {
    try {
      await beforeMove?.call();
      if (await _adopt(pool, who)) return;
    } catch (e) {
      // Nothing was changed. They can still sign in, and it is tried again.
      print("[ERR] The old account of $id could not be moved: $e");
    }
  }
  // An account that wasn't moved keeps the name, and nothing is mixed up, since
  // everything goes by ID.
  final named = await pool.execute(
    "UPDATE IGNORE `users` SET `UserName` = :name WHERE `ID` = :id;",
    {"id": id, "name": who.username},
  );
  if (named.affectedRows == BigInt.zero && _toldAbout.add(id)) {
    print(
      "[WARN] ${who.username} is $id in Atlantis, but another account here has "
      "that name, and was not moved. "
      "${who.personal ? "That happens once they sign in to the app." : "See above for why, or README.md."}",
    );
  }
}

/// Whose old account the log said was not moved, to say it once.
final _toldAbout = <String>{};

/// Gives [who] everything of the account here that has their name but another
/// ID, and removes that account. What they made since they signed in stays.
/// Answers whether there was one.
Future<bool> _adopt(MySQLConnectionPool pool, Identity who) async {
  final id = who.id.toString();
  return await pool.transactional((conn) async {
    final found = await conn.execute(
      "SELECT `ID`, `UserName`, `DisplayName`, `AccountLevel` FROM `users` "
      "WHERE `UserName` = :name AND `ID` <> :id FOR UPDATE;",
      {"name": who.username, "id": id},
    );
    if (found.rows.isEmpty) return false;
    final row = found.rows.first.assoc();
    // The database takes names for the same that aren't, such as with accents.
    if (dbString(row['UserName']).toLowerCase() != who.username.toLowerCase()) {
      return false;
    }
    final old = dbString(row['ID']);
    if (dbInt(row['AccountLevel']) & USER_LEVEL_BANNED != 0) {
      print("[WARN] The old account $old of $id is banned, so it stays there");
      return false;
    }
    final ids = {"old": old, "id": id};

    // Everyone has these fields once. The old ones stay, as the old alters use
    // them, and any new alters are changed to use those too.
    final fields = await conn.execute(
      "SELECT n.`ID` AS `new`, MIN(o.`ID`) AS `old` FROM `Fields` n "
      "JOIN `Fields` o ON o.`User` = :old AND o.`FieldType` = n.`FieldType` "
      "WHERE n.`User` = :id AND n.`FieldType` < 0 GROUP BY n.`ID`;",
      ids,
    );
    for (final f in fields.rows) {
      final field = {
        "new": dbString(f.colByName('new')),
        "old": dbString(f.colByName('old')),
        "id": id,
      };
      await conn.execute(
        "UPDATE `Alters` SET `Fields` = REPLACE(`Fields`, :new, :old) WHERE `User` = :id;",
        field,
      );
      await conn.execute("DELETE FROM `Fields` WHERE `ID` = :new;", {
        "new": field["new"],
      });
    }

    await conn.execute(
      "UPDATE `users` n JOIN `users` o ON o.`ID` = :old "
      "SET n.`Background` = COALESCE(n.`Background`, o.`Background`), "
      "n.`Bio` = COALESCE(n.`Bio`, o.`Bio`) WHERE n.`ID` = :id;",
      ids,
    );

    // Everyone has two of these groups once. The newer ones stay.
    await conn.execute(
      "DELETE o FROM `PermissionGroups` o JOIN `PermissionGroups` n "
      "ON n.`User` = :id AND n.`Kind` = o.`Kind` "
      "WHERE o.`User` = :old AND o.`Kind` <> 0;",
      ids,
    );

    final tables = await conn.execute(
      "SELECT k.`TABLE_NAME` AS t, k.`COLUMN_NAME` AS c "
      "FROM `information_schema`.`KEY_COLUMN_USAGE` k "
      "WHERE k.`TABLE_SCHEMA` = DATABASE() AND k.`REFERENCED_TABLE_SCHEMA` = DATABASE() "
      "AND k.`REFERENCED_TABLE_NAME` = 'users' AND k.`REFERENCED_COLUMN_NAME` = 'ID' "
      // These copies refer to nothing.
      "UNION SELECT c.`TABLE_NAME`, c.`COLUMN_NAME` FROM `information_schema`.`COLUMNS` c "
      "WHERE c.`TABLE_SCHEMA` = DATABASE() AND c.`COLUMN_NAME` = 'UserID' "
      "AND c.`TABLE_NAME` IN ('FoldersBefore0009', 'FolderEntriesBefore0009');",
    );
    for (final t in tables.rows) {
      final table = dbString(t.colByName('t')),
          column = dbString(t.colByName('c'));
      // There is one row of these for each person, or two of them, and the
      // newer one stays.
      final ignore =
          const {
            "PushSettings",
            "DiscordSettings",
            "FrontNews",
            "RequestNews",
            "Friends",
            "FriendRequests",
            "ImportedFriends",
          }.contains(table)
          ? "IGNORE "
          : "";
      await conn.execute(
        "UPDATE $ignore`$table` SET `$column` = :id WHERE `$column` = :old;",
        ids,
      );
    }
    await conn.execute("DELETE FROM `users` WHERE `ID` = :old;", {"old": old});
    // In case the two were friends.
    for (final sql in const [
      "DELETE FROM `Friends` WHERE `User` = :id AND `Friend` = :id;",
      "DELETE FROM `FriendRequests` WHERE `Sender` = :id AND `Receiver` = :id;",
      "DELETE FROM `ImportedFriends` WHERE `User` = :id AND `Friend` = :id;",
    ]) {
      await conn.execute(sql, {"id": id});
    }
    // For the images on the CDN, see ImageMigration.
    await conn.execute(
      "UPDATE `MovedAccounts` SET `NewID` = :id WHERE `NewID` = :old;",
      ids,
    );
    await conn.execute(
      "REPLACE INTO `MovedAccounts` (`OldID`, `NewID`, `MovedAt`) VALUES (:old, :id, :now);",
      {...ids, "now": TimeUtils.getUnixTimestamp()},
    );
    await conn.execute(
      "UPDATE `users` SET `UserName` = :name, `DisplayName` = :display, "
      "`AccountLevel` = `AccountLevel` | :level, `FrontChanged` = :now WHERE `ID` = :id;",
      {
        "id": id,
        "name": who.username,
        "display": dbStringOrNull(row['DisplayName']) ?? who.username,
        "level": dbInt(row['AccountLevel']),
        "now": TimeUtils.getUnixTimestamp(),
      },
    );
    print("[OK]  Moved the old account $old to $id, its ID in Atlantis");
    return true;
  });
}
