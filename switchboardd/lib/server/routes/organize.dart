import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/server/context.dart';
import 'package:switchboardd/server/routes/alter.dart' show maxAlters;

const int _maxName = 255;
const int _maxDescription = 65535;

/// Most folders, and most tags, one account can have.
const int maxGroups = 1000;

/// Hard stop when walking up folders, in case of corrupt data.
const int _maxDepth = 256;

final RegExp _color = RegExp(r'^[0-9A-Fa-f]{8}$');

/// Folders and tags work the same, except that folders nest and have a
/// description. An alter can be in any number of either.
enum _Kind {
  folder("Folders", "AlterFolders", "FolderID"),
  tag("Tags", "AlterTags", "TagID");

  final String table;
  final String members;
  final String key;
  const _Kind(this.table, this.members, this.key);
}

Future<void> handleFolder(RequestContext ctx) => _handle(ctx, _Kind.folder);
Future<void> handleTag(RequestContext ctx) => _handle(ctx, _Kind.tag);

/// GET /organize: all folders and tags, with the alters in them.
Future<void> handleOrganize(RequestContext ctx) async {
  final user = {"user": ctx.requireLogin().id.toString()};
  if (ctx.method != "GET") {
    throw RequestError(ServerErrorCodes.error_method_not_allowed);
  }

  Future<List<Map<String, dynamic>>> load(_Kind kind) async {
    final rows = await ctx.pool.execute(
      "SELECT * FROM `${kind.table}` WHERE `UserID` = :user ORDER BY `SortOrder`, `Name`;",
      user,
    );
    final members = await ctx.pool.execute(
      "SELECT m.`${kind.key}` AS owner, m.`AlterID` FROM `${kind.members}` m "
      "JOIN `${kind.table}` t ON t.`ID` = m.`${kind.key}` "
      "WHERE t.`UserID` = :user ORDER BY m.`SortOrder`, m.`AlterID`;",
      user,
    );
    final alters = <String, List<String>>{};
    for (final row in members.rows) {
      alters
          .putIfAbsent(dbString(row.colByName('owner')), () => [])
          .add(dbString(row.colByName('AlterID')));
    }
    return [
      for (final r in rows.rows.map((r) => r.assoc()))
        {
          "id": dbString(r['ID']),
          "name": dbString(r['Name']),
          "color": dbString(r['Color']),
          "order": dbInt(r['SortOrder']),
          if (kind == _Kind.folder) ...{
            "parent": dbStringOrNull(r['ParentFolder']),
            "desc": dbString(r['Description']),
          },
          "alters": alters[dbString(r['ID'])] ?? <String>[],
        },
    ];
  }

  ctx.sendData({"folders": await load(_Kind.folder), "tags": await load(_Kind.tag)});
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

Future<void> _handle(RequestContext ctx, _Kind kind) async {
  final auth = ctx.requireLogin();
  final user = auth.id.toString();
  final isFolder = kind == _Kind.folder;
  final now = TimeUtils.getUnixTimestamp();
  final body = ctx.body;

  if (ctx.method == "POST") {
    if (ctx.pathArg != "new") {
      throw RequestError(ServerErrorCodes.error_bad_request);
    }
    final name = groupName(body['name']);
    final color = groupColor(body['color']);
    final desc = groupDescription(body['desc']);
    final id = UUID.v4().toString();
    await ctx.pool.transactional((conn) async {
      final parent = isFolder
          ? await _parentOf(conn, user, body['parent'])
          : null;
      final res = await conn.execute(
        "SELECT COUNT(*) AS c, COALESCE(MAX(`SortOrder`) + 1, 0) AS next FROM `${kind.table}` WHERE `UserID` = :user;",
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
      };
      if (isFolder) {
        await conn.execute(
          "INSERT INTO `Folders` (`ID`, `ParentFolder`, `Name`, `UserID`, `Created`, `Modified`, `Color`, `Description`, `SortOrder`) "
          "VALUES (:id, :parent, :name, :user, :now, :now, :color, :desc, :next);",
          {...values, "parent": parent, "desc": desc, "now": now},
        );
      } else {
        await conn.execute(
          "INSERT INTO `Tags` (`ID`, `UserID`, `Name`, `Color`, `SortOrder`) VALUES (:id, :user, :name, :color, :next);",
          values,
        );
      }
    });
    ctx.sendData({"id": id});
    return;
  }

  final id = jsUUID(ctx.pathArg)?.toString();
  if (id == null) throw RequestError(ServerErrorCodes.error_not_found);
  final keys = {"id": id, "user": user};
  await ctx.pool.transactional((conn) async {
    final found = await conn.execute(
      "SELECT `ID` FROM `${kind.table}` WHERE `ID` = :id AND `UserID` = :user FOR UPDATE;",
      keys,
    );
    if (found.rows.isEmpty) throw RequestError(ServerErrorCodes.error_not_found);

    switch (ctx.method) {
      case "PATCH":
        final set = <String, dynamic>{
          if (body.containsKey('name')) 'Name': groupName(body['name']),
          if (body.containsKey('color')) 'Color': groupColor(body['color']),
          if (body.containsKey('order'))
            'SortOrder':
                jsInt(body['order']) ??
                (throw RequestError(ServerErrorCodes.error_bad_request)),
          if (isFolder && body.containsKey('desc'))
            'Description': groupDescription(body['desc']),
          if (isFolder && body.containsKey('parent'))
            'ParentFolder': await _parentOf(
              conn,
              user,
              body['parent'],
              moving: id,
            ),
          if (isFolder) 'Modified': now,
        };
        if (set.isEmpty) return;
        // The columns come from the list above, never from the request.
        await conn.execute(
          "UPDATE `${kind.table}` SET ${set.keys.map((c) => '`$c` = :$c').join(', ')} "
          "WHERE `ID` = :id AND `UserID` = :user;",
          {...set, ...keys},
        );
      case "DELETE":
        // Subfolders, and who is in it, go by foreign key.
        await conn.execute(
          "DELETE FROM `${kind.table}` WHERE `ID` = :id AND `UserID` = :user;",
          keys,
        );
      case "PUT":
        final alters = await ownAlters(conn, auth.id, body['alters']);
        await conn.execute(
          "DELETE FROM `${kind.members}` WHERE `${kind.key}` = :id;",
          {"id": id},
        );
        for (final (i, alter) in alters.indexed) {
          await conn.execute(
            "INSERT INTO `${kind.members}` (`${kind.key}`, `AlterID`, `SortOrder`) VALUES (:id, :alter, :order);",
            {"id": id, "alter": alter, "order": i},
          );
        }
      default:
        throw RequestError(ServerErrorCodes.error_method_not_allowed);
    }
  });
  ctx.sendOk();
}
