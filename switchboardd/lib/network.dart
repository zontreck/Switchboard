import 'dart:convert';

import 'package:switchboardd/background.dart';
import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/payloads.dart';
import 'package:switchboardd/users.dart';
import 'package:switchboardd/db.dart';

class NetworkCache {
  String path;
  DateTime requestTime;
  dynamic responseData;

  bool isStale() {
    return DateTime.now().difference(requestTime).inMinutes > 5;
  }

  NetworkCache({
    required this.path,
    required this.requestTime,
    required this.responseData,
  });
}

class NetworkCaches {
  static Map<String, NetworkCache> registry = {};
  static bool _blkRefresh = false;
  static void suspendRefresh() {
    _blkRefresh = true;
  }

  static void resumeRefresh() {
    _blkRefresh = false;
  }

  static bool get refreshSuspended => _blkRefresh;

  static void Function() onInvalidate = () {};

  /// To be used by any methods that would change server-side data, to force refresh on next call.
  static void invalidate() {
    if (refreshSuspended) {
      return;
    }
    registry.clear();
    onInvalidate();
  }
}

List<Map<String, dynamic>> defaultUserFields = [
  {"Name": "Description", "Type": -1, "Order": 0},
  {"Name": "Color", "Type": -2, "Order": 1},
  {"Name": "Pronouns", "Type": -3, "Order": 2},
];

Future<void> sanityCheckUserFields(
  MySQLConnectionPool pool,
  UUID userID,
) async {
  for (var field in defaultUserFields) {
    if (await fieldExists(pool, userID, field["Type"])) {
      continue;
    }
    // Generate the field in the database.
    UUID fieldID = UUID.v4();

    await pool.execute(
      "INSERT INTO `Fields` (ID, User, FieldName, FieldType, SortOrder) VALUES (:id, :user, :name, :type, :order);",
      {
        "id": fieldID.toString(),
        "user": userID.toString(),
        "name": field["Name"],
        "type": field["Type"],
        "order": field["Order"],
      },
    );
  }
}

Future<UUID> getFieldIDForUser(
  MySQLConnectionPool pool,
  UUID userID,
  int fieldType,
) async {
  var result = await pool.execute(
    "SELECT `ID` FROM `Fields` WHERE `User` = :user AND `FieldType` = :type LIMIT 1;",
    {"user": userID.toString(), "type": fieldType},
  );

  if (result.rows.isEmpty) return UUID.ZERO;
  return dbUUID(result.rows.first.colByName("ID"));
}

Future<bool> fieldExists(
  MySQLConnectionPool pool,
  UUID userID,
  int fieldType,
) async {
  return (await getFieldIDForUser(pool, userID, fieldType)) != UUID.ZERO;
}

ServerField _rowToField(Map<String, dynamic> row) {
  return ServerField(
    fieldID: dbUUID(row["ID"]),
    fieldName: dbString(row["FieldName"]),
    fieldType: ServerFieldType.valueOf(dbInt(row["FieldType"], -9999)),
    sortOrder: dbInt(row["SortOrder"]),
  );
}

Future<List<ServerField>> getAllUserFields(
  MySQLConnectionPool pool,
  UUID userID,
) async {
  var result = await pool.execute(
    "SELECT * FROM `Fields` WHERE `User` = :user ORDER BY `SortOrder` ASC;",
    {"user": userID.toString()},
  );
  return result.rows.map((r) => _rowToField(r.assoc())).toList();
}

/// Returns a single field owned by [userID], or null.
Future<ServerField?> getUserField(
  MySQLConnectionPool pool,
  UUID userID,
  UUID fieldID,
) async {
  var result = await pool.execute(
    "SELECT * FROM `Fields` WHERE `User` = :user AND `ID` = :id LIMIT 1;",
    {"user": userID.toString(), "id": fieldID.toString()},
  );
  if (result.rows.isEmpty) return null;
  return _rowToField(result.rows.first.assoc());
}

Future<int> getUserAccountLevel(MySQLConnectionPool pool, UUID userID) async {
  var res = await pool.execute(
    "SELECT `AccountLevel` FROM users WHERE ID=:id LIMIT 1;",
    {"id": userID.toString()},
  );
  if (res.rows.isEmpty) return 0;
  return dbInt(res.rows.first.colByName("AccountLevel"));
}

Future<ServerUser> _rowToServerUser(
  MySQLConnectionPool pool,
  Map<String, dynamic> row,
) async {
  final userID = dbUUID(row['ID']);
  return ServerUser(
    username: dbString(row["UserName"]),
    userID: userID,
    alterCount: await getAlterCount(pool, userID),
    accountLevel: dbInt(row["AccountLevel"]),
    displayName: dbString(row["DisplayName"]),
  );
}

Future<ServerUser?> getServerUser(MySQLConnectionPool pool, UUID userID) async {
  var res = await pool.execute(
    "SELECT * FROM users WHERE `ID` = :id LIMIT 1;",
    {"id": userID.toString()},
  );
  if (res.rows.isEmpty) return null;
  return _rowToServerUser(pool, res.rows.first.assoc());
}

Future<ServerUser?> getServerUserByName(
  MySQLConnectionPool pool,
  String username,
) async {
  var res = await pool.execute(
    "SELECT * FROM users WHERE `UserName` = :name LIMIT 1;",
    {"name": username},
  );
  if (res.rows.isEmpty) return null;
  return _rowToServerUser(pool, res.rows.first.assoc());
}

Future<void> wipeAccount(MySQLConnectionPool pool, UUID userID) async {
  final user = {"user": userID.toString()};
  await pool.transactional((conn) async {
    // Fronting and Avatars cascade from Alters, but are cleared explicitly too.
    await conn.execute("DELETE FROM `Fronting` WHERE `User`=:user;", user);
    await conn.execute("DELETE FROM `Avatars` WHERE `User`=:user;", user);
    await conn.execute("DELETE FROM `Alters` WHERE `User`=:user;", user);

    // Fields (system fields are kept)
    await conn.execute(
      "DELETE FROM `Fields` WHERE `User`=:user AND `FieldType` >= 0;",
      user,
    );

    // The app deletes their images on the CDN, but only those under their
    // present ID. Any under an older one mustn't follow them any more.
    await conn.execute(
      "UPDATE `MovedAccounts` SET `NewID` = '' WHERE `NewID` = :user;",
      user,
    );

    // Images from before they moved to the CDN, until those tables are gone.
    await conn.execute("DELETE FROM `Images` WHERE `OwnerID`=:user;", user);

    for (final table in const [
      "Folders",
      "Tags",
      "FoldersBefore0009",
      "FolderEntriesBefore0009",
    ]) {
      await conn.execute("DELETE FROM `$table` WHERE `UserID`=:user;", user);
    }

    await conn.execute(
      "DELETE m FROM `DiscordMessages` m JOIN `DiscordLinks` l ON l.`DiscordID` = m.`DiscordID` WHERE l.`User`=:user;",
      user,
    );
    await conn.execute("DELETE FROM `DiscordLinks` WHERE `User`=:user;", user);
    await conn.execute(
      "DELETE FROM `DiscordSettings` WHERE `User`=:user;",
      user,
    );
    for (final sql in const [
      "DELETE FROM `PermissionGroups` WHERE `User`=:user;",
      "DELETE FROM `Friends` WHERE `User`=:user OR `Friend`=:user;",
      // Whoever they declined stays declined.
      "DELETE FROM `FriendRequests` WHERE `Sender`=:user AND `State`=0;",
      "DELETE FROM `FriendRequests` WHERE `Receiver`=:user AND `State`=0;",
      "DELETE FROM `ImportedFriends` WHERE `User`=:user;",
    ]) {
      await conn.execute(sql, user);
    }
    await conn.execute(
      "DELETE FROM `DiscordPending` WHERE `User`=:user;",
      user,
    );
    await conn.execute(
      "UPDATE `users` SET `Background` = NULL, `Bio` = NULL WHERE `ID`=:user;",
      user,
    );
  });
}

/// Erases everything about an account that was deleted in Atlantis, and the
/// account itself. Answers whether it was here.
Future<bool> eraseAccount(MySQLConnectionPool pool, UUID userID) async {
  final id = {"id": userID.toString()};
  // Their name can also be in what others imported.
  await pool.execute("DELETE FROM `ImportedFriends` WHERE `Friend` = :id;", id);
  final known = await pool.execute(
    "SELECT 1 FROM `users` WHERE `ID` = :id LIMIT 1;",
    id,
  );
  if (known.rows.isEmpty) return false;
  await wipeAccount(pool, userID);
  // Whatever else there is goes along with it.
  await pool.execute("DELETE FROM `users` WHERE `ID` = :id;", id);
  return true;
}

/// Erases everything about somebody who asked for that in Atlantis, but still has
/// their account there. If they come back, they start anew.
///
/// Whoever is banned stays banned: their ID is kept for that, and nothing else.
Future<void> eraseData(MySQLConnectionPool pool, UUID userID) async {
  final id = {"id": userID.toString()};
  await wipeAccount(pool, userID);
  await pool.transactional((conn) async {
    await conn.execute(
      "DELETE FROM `ImportedFriends` WHERE `Friend` = :id;",
      id,
    );
    final banned = await conn.execute(
      "SELECT 1 FROM `users` WHERE `ID` = :id AND `AccountLevel` & $USER_LEVEL_BANNED <> 0 FOR UPDATE;",
      id,
    );
    // Whatever else there is goes along with it.
    await conn.execute("DELETE FROM `users` WHERE `ID` = :id;", id);
    if (banned.rows.isNotEmpty) {
      await conn.execute(
        "INSERT INTO `users` (`ID`, `AccountLevel`) VALUES (:id, $USER_LEVEL_BANNED);",
        id,
      );
    }
  });
}

List<String> _decodeProxies(dynamic raw) {
  final str = dbStringOrNull(raw);
  if (str == null || str.isEmpty) return [];
  try {
    final decoded = json.decode(str);
    if (decoded is List) return decoded.map((e) => e.toString()).toList();
  } catch (_) {}
  return [];
}

/// What [user] has behind the app.
Future<Background?> getBackground(MySQLConnection conn, UUID user) async {
  final res = await conn.execute(
    "SELECT `Background` FROM `users` WHERE `ID` = :user;",
    {"user": user.toString()},
  );
  return storedBackground(res.rows.firstOrNull?.colByName('Background'));
}

/// What [user] wrote about their system, or null.
Future<String?> getBio(MySQLConnection conn, UUID user) async {
  final res = await conn.execute(
    "SELECT `Bio` FROM `users` WHERE `ID` = :user;",
    {"user": user.toString()},
  );
  return dbStringOrNull(res.rows.firstOrNull?.colByName('Bio'));
}

/// What is in a column for one.
Background? storedBackground(dynamic column) {
  final text = dbString(column);
  return text.isEmpty ? null : Background.read(json.decode(text));
}

ServerAlter rowToServerAlter(Map<String, dynamic> row) {
  return ServerAlter(
    id: dbUUID(row['ID']),
    user: dbUUID(row['User']),
    name: dbString(row['Name']),
    avatarUrl: dbString(row['Avatar']),
    bannerUrl: dbString(row['Banner']),
    background: storedBackground(row['Background']),
    sortOrder: dbInt(row['SortOrder']),
    subid: dbInt(row['SubID']),
    parent: dbUUID(row['ParentID']),
    flags: dbInt(row['Flags']),
    fields: ServerAlter.decodeFields(
      ServerAlter.parseFields(base64Encode(dbBytes(row['Fields']))),
    ),
    proxyName: dbString(row['ProxyName']),
    proxies: _decodeProxies(row['Proxies']),
  );
}

/// How much of what is filled in for alters fits into one page of them.
const int maxPageBytes = 4 * 1024 * 1024;

/// With [chunking], this is one page: [count] alters, or fewer if they have
/// more than [maxPageBytes]. It has at least one, if there are any left.
Future<List<ServerAlter>> getAlters(
  MySQLConnectionPool pool,
  UUID user, {
  int skip = 0,
  int count = 0,
  bool chunking = false,
}) async {
  IResultSet res;
  if (!chunking) {
    res = await pool.execute(
      "SELECT * FROM `Alters` WHERE `User` = :user ORDER BY `SortOrder`, `SubID`, `ID`;",
      {"user": user.toString()},
    );
  } else {
    res = await pool.execute(
      "SELECT a.* FROM `Alters` a JOIN ("
      "SELECT p.`ID`, SUM(p.`Size`) OVER (ORDER BY p.`SortOrder`, p.`SubID`, p.`ID`) - p.`Size` AS `Before` FROM ("
      "SELECT `ID`, `SortOrder`, `SubID`, COALESCE(LENGTH(`Fields`), 0) AS `Size` FROM `Alters` "
      "WHERE `User` = :user ORDER BY `SortOrder`, `SubID`, `ID` LIMIT :count OFFSET :skip"
      ") p) s ON s.`ID` = a.`ID` WHERE s.`Before` < :most ORDER BY a.`SortOrder`, a.`SubID`, a.`ID`;",
      {
        "user": user.toString(),
        "count": count,
        "skip": skip,
        "most": maxPageBytes,
      },
    );
  }

  return res.rows.map((r) => rowToServerAlter(r.assoc())).toList();
}

Future<int> getAlterCount(MySQLConnectionPool pool, UUID user) async {
  var res = await pool.execute(
    "SELECT COUNT(*) AS c FROM `Alters` WHERE `User` = :user;",
    {"user": user.toString()},
  );
  if (res.rows.isEmpty) return 0;
  return dbInt(res.rows.first.colByName("c"));
}

/// The alters that somebody has in the count that others see.
///
/// An alter is left out by itself, or by any folder that it is in. What a
/// folder says is also for those below it, up to one that says otherwise. For
/// whoever is in a folder and in one below it, only the lower one matters.
Future<Set<String>> getCountedAlters(MySQLConnection conn, UUID user) async {
  final id = {"user": user.toString()};
  final folders = await conn.execute(
    "SELECT `ID`, `ParentFolder`, `Counted` FROM `Folders` WHERE `UserID` = :user;",
    id,
  );
  final above = <String, String?>{};
  final said = <String, bool>{};
  for (final r in folders.rows) {
    final folder = dbString(r.colByName('ID'));
    above[folder] = dbStringOrNull(r.colByName('ParentFolder'));
    final counted = r.colByName('Counted');
    if (counted != null) said[folder] = dbBool(counted);
  }
  // The folder, and all above it. Folders can't go in circles, but this must
  // end whatever is in there.
  Set<String> path(String folder) {
    final path = <String>{};
    for (String? at = folder; at != null && path.add(at); at = above[at]) {}
    return path;
  }

  bool counts(String folder) =>
      path(folder).map((f) => said[f]).nonNulls.firstOrNull ?? true;

  final out = <String>{};
  final inside = await conn.execute(
    "SELECT m.`AlterID`, m.`FolderID` FROM `AlterFolders` m "
    "JOIN `Folders` f ON f.`ID` = m.`FolderID` WHERE f.`UserID` = :user;",
    id,
  );
  final foldersOf = <String, Set<String>>{};
  for (final r in inside.rows) {
    (foldersOf[dbString(r.colByName('AlterID'))] ??= {}).add(
      dbString(r.colByName('FolderID')),
    );
  }
  foldersOf.forEach((alter, all) {
    final higher = {for (final f in all) ...path(f)..remove(f)};
    if (!all.difference(higher).every(counts)) out.add(alter);
  });

  final alters = await conn.execute(
    "SELECT `ID` FROM `Alters` WHERE `User` = :user AND (`Flags` & $ALTER_NOT_COUNTED) = 0;",
    id,
  );
  return {for (final r in alters.rows) dbString(r.colByName('ID'))}
      .difference(out);
}

/// Notes that who is fronting, or how they are shown, changed. The Discord bot
/// asks for that.
///
/// Friends who want to know are told a while later: see server/news.dart. With
/// [quiet], they aren't, such as after an import.
Future<void> touchFront(
  MySQLConnectionPool pool,
  UUID user, {
  bool quiet = false,
}) async {
  final id = {"id": user.toString()};
  final now = TimeUtils.getUnixTimestamp();
  await pool.execute(
    "UPDATE `users` SET `FrontChanged` = :now WHERE `ID` = :id;",
    {"now": now, ...id},
  );
  if (!quiet) {
    await pool.execute(
      "INSERT INTO `FrontNews` (`User`, `Told`, `DueAt`) VALUES (:id, '[]', :due) "
      "ON DUPLICATE KEY UPDATE `DueAt` = VALUES(`DueAt`);",
      {...id, "due": now + FRONT_REST_SECONDS},
    );
    return;
  }
  final fronts = await pool.execute(
    "SELECT `AlterID` FROM `Fronting` WHERE `User` = :id AND `EndTime` = 0;",
    id,
  );
  await pool.execute(
    "REPLACE INTO `FrontNews` (`User`, `Told`, `DueAt`) VALUES (:id, :told, NULL);",
    {
      ...id,
      "told": json.encode([
        for (final f in fronts.rows) dbString(f.colByName('AlterID')),
      ]),
    },
  );
}

/// Switching is often taking somebody out and putting somebody in, or undoing a
/// mistake. That is announced once, when nothing changed for that long.
const int FRONT_REST_SECONDS = 60;
