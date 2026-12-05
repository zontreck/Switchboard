import 'dart:convert';

import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/payloads.dart';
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

Future<bool> usernameExists(MySQLConnectionPool pool, String username) async {
  var res = await pool.execute(
    "SELECT `ID` FROM users WHERE `UserName` = :user LIMIT 1;",
    {"user": username},
  );
  return res.rows.isNotEmpty;
}

Future<void> insertNewUser(
  MySQLConnectionPool pool,
  String username,
  UUID userID,
  String passwordHash,
  String passwordSalt,
) async {
  await pool.execute(
    "INSERT INTO users (ID, UserName, PasswordHash, PasswordSalt, DisplayName) VALUES (:id, :username, :hash, :salt, :username);",
    {
      "id": userID.toString(),
      "username": username,
      "hash": passwordHash,
      "salt": passwordSalt,
    },
  );
}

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

Future<void> createNewFolder(
  MySQLConnectionPool pool,
  UUID userID,
  UUID folderID,
  String folderName,
  String? parentFolder,
  int createdAt,
  int lastModified,
) async {
  await pool.execute(
    "INSERT INTO `Folders` (ID, Name, ParentFolder, UserID, Created, Modified) VALUES (:id, :name, :parent, :user, :created, :mod);",
    {
      "id": folderID.toString(),
      "name": folderName,
      "parent": parentFolder,
      "user": userID.toString(),
      "created": createdAt,
      "mod": lastModified,
    },
  );
}

/// Returns the user's root folder ID, or null if the user has none.
///
/// Root folders created by the folders migration may carry a zero UUID parent
/// instead of NULL, so both are accepted.
Future<UUID?> getRootFolderID(MySQLConnectionPool pool, UUID userID) async {
  var res = await pool.execute(
    "SELECT `ID` FROM `Folders` WHERE `UserID` = :user AND (`ParentFolder` IS NULL OR `ParentFolder` = :zero) AND `Name` = 'root' ORDER BY `Created` ASC LIMIT 1;",
    {"user": userID.toString(), "zero": UUID.ZERO.toString()},
  );
  if (res.rows.isEmpty) return null;
  return dbUUID(res.rows.first.colByName("ID"));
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
    passwordHash: dbString(row["PasswordHash"]),
    passwordSalt: dbString(row["PasswordSalt"]),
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

    // Images
    await conn.execute("DELETE FROM `Images` WHERE `OwnerID`=:user;", user);

    // FolderEntries
    await conn.execute("DELETE FROM `FolderEntries` WHERE `UserID`=:user;", user);

    // Folders: everything except the root folder.
    await conn.execute(
      "DELETE FROM `Folders` WHERE `UserID`=:user AND NOT ((`ParentFolder` IS NULL OR `ParentFolder` = :zero) AND `Name` = 'root');",
      {"user": userID.toString(), "zero": UUID.ZERO.toString()},
    );
  });
}

Future<void> updateUserPassword(
  MySQLConnectionPool pool,
  UUID user,
  String hash,
  String salt,
) async {
  await pool.execute(
    "UPDATE `users` SET `PasswordSalt` = :salt, `PasswordHash` = :hash WHERE `ID` = :id;",
    {"salt": salt, "hash": hash, "id": user.toString()},
  );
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

ServerAlter rowToServerAlter(Map<String, dynamic> row) {
  return ServerAlter(
    id: dbUUID(row['ID']),
    user: dbUUID(row['User']),
    name: dbString(row['Name']),
    avatarUrl: dbString(row['Avatar']),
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
      "SELECT * FROM `Alters` WHERE `User` = :user ORDER BY SubID ASC;",
      {"user": user.toString()},
    );
  } else {
    res = await pool.execute(
      "SELECT * FROM `Alters` WHERE `User` = :user ORDER BY SubID ASC LIMIT :count OFFSET :skip;",
      {"user": user.toString(), "count": count, "skip": skip},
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

/// Number of alters with flag 1 ("Allow Tracking"), as shown on public profiles.
Future<int> getTrackedAlterCount(MySQLConnectionPool pool, UUID user) async {
  var res = await pool.execute(
    "SELECT COUNT(*) AS c FROM `Alters` WHERE `User` = :user AND (`Flags` & 1) = 1;",
    {"user": user.toString()},
  );
  if (res.rows.isEmpty) return 0;
  return dbInt(res.rows.first.colByName("c"));
}
