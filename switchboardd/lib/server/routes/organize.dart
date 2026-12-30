import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/server/context.dart';
import 'package:switchboardd/server/routes/alter.dart' show maxAlters;

const int _maxName = 255;
const int _maxDescription = 65535;

/// Most folders one account can have.
const int maxGroups = 2000;

/// Hard stop when walking up folders, in case of corrupt data.
const int _maxDepth = 256;

final RegExp _color = RegExp(r'^[0-9A-Fa-f]{8}$');

/// GET /organize: all folders, with the alters in them. `tags` is for older apps,
/// which had them apart; they are folders now.
Future<void> handleOrganize(RequestContext ctx) async {
  final user = {"user": ctx.requireLogin().id.toString()};
  if (ctx.method != "GET") {
    throw RequestError(ServerErrorCodes.error_method_not_allowed);
  }

  final rows = await ctx.pool.execute(
    "SELECT * FROM `Folders` WHERE `UserID` = :user ORDER BY `SortOrder`, `Name`;",
    user,
  );
  final members = await ctx.pool.execute(
    "SELECT m.`FolderID`, m.`AlterID` FROM `AlterFolders` m "
    "JOIN `Folders` f ON f.`ID` = m.`FolderID` "
    "WHERE f.`UserID` = :user ORDER BY m.`SortOrder`, m.`AlterID`;",
    user,
  );
  final alters = <String, List<String>>{};
  for (final row in members.rows) {
    alters
        .putIfAbsent(dbString(row.colByName('FolderID')), () => [])
        .add(dbString(row.colByName('AlterID')));
  }
  ctx.sendData({
    "folders": [
      for (final r in rows.rows.map((r) => r.assoc()))
        {
          "id": dbString(r['ID']),
          "name": dbString(r['Name']),
          "color": dbString(r['Color']),
          "order": dbInt(r['SortOrder']),
          "counted": r['Counted'] == null ? null : dbBool(r['Counted']),
          "parent": dbStringOrNull(r['ParentFolder']),
          "desc": dbString(r['Description']),
          "alters": alters[dbString(r['ID'])] ?? <String>[],
        },
    ],
    "tags": <Object>[],
  });
}

String groupName(dynamic value) {
  final name = jsString(value)?.trim() ?? "";
  if (name.isEmpty || name.length > _maxName) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  return name;
}

String groupColor(dynamic value) {
  if (value == null || value == "") return "";
  if (value is! String || !_color.hasMatch(value)) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  return value.toUpperCase();
}

/// Whether the alters in it are in the count that others see. Null is as in the
/// folder above.
bool? groupCounted(dynamic value) {
  if (value != null && value is! bool) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  return value;
}

String groupDescription(dynamic value) {
  final text = value == null ? "" : jsString(value);
  if (text == null || text.length > _maxDescription) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  return text;
}

/// The folder a folder goes into: null for the top, else one of the user's own
/// that isn't [moving] itself or anywhere below it.
Future<String?> _parentOf(
  MySQLConnection conn,
  String user,
  dynamic value, {
  String? moving,
}) async {
  if (value == null || value == "") return null;
  final parent = jsUUID(value);
  if (parent == null) throw RequestError(ServerErrorCodes.error_bad_request);
  String? current = parent.toString();
  for (var depth = 0; current != null; depth++) {
    if (current == moving || depth >= _maxDepth) {
      throw RequestError(ServerErrorCodes.error_folder_cycle);
    }
    final res = await conn.execute(
      "SELECT `ParentFolder` FROM `Folders` WHERE `ID` = :id AND `UserID` = :user LIMIT 1;",
      {"id": current, "user": user},
    );
    if (res.rows.isEmpty) throw RequestError(ServerErrorCodes.error_not_found);
    current = dbStringOrNull(res.rows.first.colByName('ParentFolder'));
  }
  return parent.toString();
}

/// Reads a list of the user's own alters. No duplicates, nobody else's.
Future<List<String>> ownAlters(
  MySQLConnection conn,
  UUID user,
  dynamic value,
) async {
  if (value is! List || value.length > maxAlters) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  final ids = <String>{};
  for (final entry in value) {
    final id = jsUUID(entry);
    if (id == null || !ids.add(id.toString())) {
      throw RequestError(ServerErrorCodes.error_bad_request);
    }
  }
  final own = await conn.execute(
    "SELECT `ID` FROM `Alters` WHERE `User` = :user;",
    {"user": user.toString()},
  );
  final known = {for (final r in own.rows) dbString(r.colByName('ID'))};
  if (!known.containsAll(ids)) {
    throw RequestError(ServerErrorCodes.error_access_denied);
  }
  return ids.toList();
}

/// /folder/{id}. Older apps also make some with `/tag/new`.
Future<void> handleFolder(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  final user = auth.id.toString();
  final now = TimeUtils.getUnixTimestamp();
  final body = ctx.body;

  if (ctx.method == "POST") {
    if (ctx.pathArg != "new") {
      throw RequestError(ServerErrorCodes.error_bad_request);
    }
    final name = groupName(body['name']);
    final color = groupColor(body['color']);
    final desc = groupDescription(body['desc']);
    final counted = groupCounted(body['counted']);
    final id = UUID.v4().toString();
    await ctx.pool.transactional((conn) async {
      final parent = await _parentOf(conn, user, body['parent']);
      final res = await conn.execute(
        "SELECT COUNT(*) AS c, COALESCE(MAX(`SortOrder`) + 1, 0) AS next FROM `Folders` WHERE `UserID` = :user;",
        {"user": user},
      );
      if (dbInt(res.rows.first.colByName('c')) >= maxGroups) {
        throw RequestError(ServerErrorCodes.error_too_many);
      }
      final values = {
        "id": id,
        "user": user,
        "name": name,
        "color": color,
        "next": dbInt(res.rows.first.colByName('next')),
        "counted": counted == null ? null : (counted ? 1 : 0),
      };
      await conn.execute(
        "INSERT INTO `Folders` (`ID`, `ParentFolder`, `Name`, `UserID`, `Created`, `Modified`, `Color`, `Description`, `SortOrder`, `Counted`) "
        "VALUES (:id, :parent, :name, :user, :now, :now, :color, :desc, :next, :counted);",
        {...values, "parent": parent, "desc": desc, "now": now},
      );
    });
    ctx.sendData({"id": id});
    return;
  }

  final id = jsUUID(ctx.pathArg)?.toString();
  if (id == null) throw RequestError(ServerErrorCodes.error_not_found);
  final keys = {"id": id, "user": user};
  await ctx.pool.transactional((conn) async {
    final found = await conn.execute(
      "SELECT `ID` FROM `Folders` WHERE `ID` = :id AND `UserID` = :user FOR UPDATE;",
      keys,
    );
    if (found.rows.isEmpty)
      throw RequestError(ServerErrorCodes.error_not_found);

    switch (ctx.method) {
      case "PATCH":
        final set = <String, dynamic>{
          if (body.containsKey('name')) 'Name': groupName(body['name']),
          if (body.containsKey('color')) 'Color': groupColor(body['color']),
          if (body.containsKey('counted'))
            'Counted': switch (groupCounted(body['counted'])) {
              null => null,
              final counted => counted ? 1 : 0,
            },
          if (body.containsKey('order'))
            'SortOrder':
                jsInt(body['order']) ??
                (throw RequestError(ServerErrorCodes.error_bad_request)),
          if (body.containsKey('desc'))
            'Description': groupDescription(body['desc']),
          if (body.containsKey('parent'))
            'ParentFolder': await _parentOf(
              conn,
              user,
              body['parent'],
              moving: id,
            ),
          'Modified': now,
        };
        // The columns come from the list above, never from the request.
        await conn.execute(
          "UPDATE `Folders` SET ${set.keys.map((c) => '`$c` = :$c').join(', ')} "
          "WHERE `ID` = :id AND `UserID` = :user;",
          {...set, ...keys},
        );
      case "DELETE":
        // Subfolders, and who is in it, go by foreign key.
        await conn.execute(
          "DELETE FROM `Folders` WHERE `ID` = :id AND `UserID` = :user;",
          keys,
        );
      case "PUT":
        final alters = await ownAlters(conn, auth.id, body['alters']);
        await conn.execute(
          "DELETE FROM `AlterFolders` WHERE `FolderID` = :id;",
          {"id": id},
        );
        for (final (i, alter) in alters.indexed) {
          await conn.execute(
            "INSERT INTO `AlterFolders` (`FolderID`, `AlterID`, `SortOrder`) VALUES (:id, :alter, :order);",
            {"id": id, "alter": alter, "order": i},
          );
        }
      default:
        throw RequestError(ServerErrorCodes.error_method_not_allowed);
    }
  });
  ctx.sendOk();
}
