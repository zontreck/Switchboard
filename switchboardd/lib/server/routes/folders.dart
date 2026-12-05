import 'dart:convert';

import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/exception.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/server/context.dart';

const int _maxName = 255;
const int _maxEntryType = 32;
const int _maxColor = 24;
const int _maxDescription = 65535;

/// Hard stop when walking folder ancestry, in case of pre-existing corrupt data.
const int _maxDepth = 256;

Future<Map<String, dynamic>?> _loadFolder(
  RequestContext ctx,
  UUID user,
  UUID folderID,
) async {
  final res = await ctx.pool.execute(
    "SELECT * FROM `Folders` WHERE `ID` = :id AND `UserID` = :user LIMIT 1;",
    {"id": folderID.toString(), "user": user.toString()},
  );
  if (res.rows.isEmpty) return null;
  return res.rows.first.assoc();
}

Future<Map<String, dynamic>> _folderJson(
  RequestContext ctx,
  UUID user,
  Map<String, dynamic> row,
) async {
  final folderID = dbString(row['ID']);
  final entries = await ctx.pool.execute(
    "SELECT * FROM `FolderEntries` WHERE `FolderID` = :id AND `UserID` = :user;",
    {"id": folderID, "user": user.toString()},
  );
  return {
    "id": folderID,
    "name": dbString(row['Name']),
    "created": dbInt(row['Created']),
    "modified": dbInt(row['Modified']),
    "color": dbString(row['Color']),
    "desc": dbString(row['Description']),
    "contents": entries.rows.map((r) {
      final e = r.assoc();
      return {
        "id": dbString(e['ID']),
        "name": dbString(e['Name']),
        "type": dbString(e['EntryType']),
        "target": dbStringOrNull(e['TargetID']),
        "created": dbInt(e['Created']),
      };
    }).toList(),
  };
}

String _requireText(dynamic value, int max) {
  if (value is! String || value.isEmpty || value.length > max) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  return value;
}

bool _isTrue(dynamic v) => v == 1 || v == "1" || v == true || v == "true";

/// Returns true if [candidate] is [folder] or lies beneath it.
Future<bool> _isSelfOrDescendant(
  MySQLConnection conn,
  UUID user,
  UUID folder,
  UUID candidate,
) async {
  String? current = candidate.toString();
  for (var depth = 0; current != null && depth < _maxDepth; depth++) {
    if (current == folder.toString()) return true;
    final res = await conn.execute(
      "SELECT `ParentFolder` FROM `Folders` WHERE `ID` = :id AND `UserID` = :user LIMIT 1;",
      {"id": current, "user": user.toString()},
    );
    if (res.rows.isEmpty) return false;
    current = dbStringOrNull(res.rows.first.colByName('ParentFolder'));
  }
  return current != null; // Too deep: treat as a cycle to be safe.
}

/// Collects [root] and every folder beneath it.
Future<List<String>> _collectSubtree(
  MySQLConnection conn,
  UUID user,
  UUID root,
) async {
  final all = <String>[root.toString()];
  var frontier = <String>[root.toString()];
  for (var depth = 0; frontier.isNotEmpty && depth < _maxDepth; depth++) {
    final next = <String>[];
    for (final id in frontier) {
      final res = await conn.execute(
        "SELECT `ID` FROM `Folders` WHERE `ParentFolder` = :id AND `UserID` = :user;",
        {"id": id, "user": user.toString()},
      );
      for (final r in res.rows) {
        final child = dbString(r.colByName('ID'));
        if (!all.contains(child)) {
          all.add(child);
          next.add(child);
        }
      }
    }
    frontier = next;
  }
  return all;
}

/// /folders
///
/// - GET    /folders?q=base64({root:1}|{id})                      a folder and its entries
/// - POST   /folders {name, parent?}                              create a folder
/// - PUT    /folders {id, parent, name, type, link, folder}       add an entry, or move a folder
/// - DELETE /folders {id, folder}                                 delete an entry, or a folder tree
/// - PATCH  /folders {id, name, color?, desc?, folder}            rename / restyle
Future<void> handleFolders(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  final user = auth.id;
  final userStr = user.toString();

  switch (ctx.method) {
    case "GET":
      {
        Map<String, dynamic> packet = {};
        try {
          final decoded = json.decode(
            utf8.decode(base64Decode(ctx.query['q'] ?? "")),
          );
          if (decoded is Map<String, dynamic>) packet = decoded;
        } catch (_) {
          throw RequestError(ServerErrorCodes.error_bad_request);
        }

        Map<String, dynamic>? row;
        if (_isTrue(packet['root'])) {
          final rootID = await getRootFolderID(ctx.pool, user);
          if (rootID != null) row = await _loadFolder(ctx, user, rootID);
        } else {
          final id = jsUUID(packet['id']);
          if (id != null) row = await _loadFolder(ctx, user, id);
        }
        if (row == null) throw RequestError(ServerErrorCodes.error_not_found);
        ctx.sendData(await _folderJson(ctx, user, row));
        return;
      }

    case "POST":
      {
        final name = _requireText(ctx.body['name'], _maxName);
        UUID? parent;
        if (ctx.body['parent'] != null) {
          parent = jsUUID(ctx.body['parent']);
          if (parent == null || await _loadFolder(ctx, user, parent) == null) {
            throw RequestError(ServerErrorCodes.error_not_found);
          }
        }

        final id = UUID.v4();
        final now = TimeUtils.getUnixTimestamp();
        const color = "FF000000";
        try {
          await ctx.pool.transactional((conn) async {
            await conn.execute(
              "INSERT INTO `Folders` (`ID`, `ParentFolder`, `Name`, `UserID`, `Created`, `Modified`, `Color`, `Description`) "
              "VALUES (:id, :parent, :name, :user, :now, :now, :color, '');",
              {
                "id": id.toString(),
                "parent": parent?.toString(),
                "name": name,
                "user": userStr,
                "now": now,
                "color": color,
              },
            );
            if (parent != null) {
              await conn.execute(
                "INSERT INTO `FolderEntries` (`ID`, `FolderID`, `Name`, `EntryType`, `TargetID`, `Created`, `UserID`) "
                "VALUES (:id, :parent, :name, 'folder', NULL, :now, :user);",
                {
                  "id": id.toString(),
                  "parent": parent.toString(),
                  "name": name,
                  "now": now,
                  "user": userStr,
                },
              );
            }
          });
        } on MySQLServerException {
          // Duplicate name within the parent folder.
          throw RequestError(ServerErrorCodes.error_bad_request);
        }

        ctx.sendData({
          "id": id.toString(),
          "name": name,
          "created": now,
          "modified": now,
          "color": color,
          "desc": "",
          "contents": [],
        }, reason: "Folder created");
        return;
      }

    case "PUT":
      {
        final parent = jsUUID(ctx.body['parent']);
        final name = _requireText(ctx.body['name'], _maxName);
        final type = _requireText(ctx.body['type'], _maxEntryType);
        final isFolder = _isTrue(ctx.body['folder']);
        final rawID = ctx.body['id'];
        if (parent == null || await _loadFolder(ctx, user, parent) == null) {
          throw RequestError(ServerErrorCodes.error_not_found);
        }

        final now = TimeUtils.getUnixTimestamp();
        try {
          await ctx.pool.transactional((conn) async {
            String entryID;
            String? target;
            if (isFolder) {
              final folderID = jsUUID(rawID);
              if (folderID == null ||
                  await _loadFolder(ctx, user, folderID) == null) {
                throw RequestError(ServerErrorCodes.error_not_found);
              }
              if (folderID == await getRootFolderID(ctx.pool, user)) {
                throw RequestError(ServerErrorCodes.error_folder_cycle);
              }
              if (await _isSelfOrDescendant(conn, user, folderID, parent)) {
                throw RequestError(ServerErrorCodes.error_folder_cycle);
              }
              // A move: drop the folder's entry from its previous parent.
              await conn.execute(
                "DELETE FROM `FolderEntries` WHERE `ID` = :id AND `UserID` = :user;",
                {"id": folderID.toString(), "user": userStr},
              );
              await conn.execute(
                "UPDATE `Folders` SET `ParentFolder` = :parent, `Modified` = :now WHERE `ID` = :id AND `UserID` = :user;",
                {
                  "parent": parent.toString(),
                  "now": now,
                  "id": folderID.toString(),
                  "user": userStr,
                },
              );
              entryID = folderID.toString();
            } else {
              // Any other object (alter, image, link) gets a fresh entry ID.
              target = _requireText(rawID, 64);
              entryID = UUID.v4().toString();
            }

            await conn.execute(
              "INSERT INTO `FolderEntries` (`ID`, `FolderID`, `Name`, `EntryType`, `TargetID`, `Created`, `UserID`) "
              "VALUES (:id, :parent, :name, :type, :target, :now, :user);",
              {
                "id": entryID,
                "parent": parent.toString(),
                "name": name,
                "type": type,
                "target": target,
                "now": now,
                "user": userStr,
              },
            );
            await conn.execute(
              "UPDATE `Folders` SET `Modified` = :now WHERE `ID` = :id AND `UserID` = :user;",
              {"now": now, "id": parent.toString(), "user": userStr},
            );
          });
        } on MySQLServerException {
          throw RequestError(ServerErrorCodes.error_bad_request);
        }
        ctx.sendOk();
        return;
      }

    case "DELETE":
      {
        final id = jsUUID(ctx.body['id']);
        if (id == null) throw RequestError(ServerErrorCodes.error_bad_request);
        final isFolder = _isTrue(ctx.body['folder']);

        if (!isFolder) {
          await ctx.pool.execute(
            "DELETE FROM `FolderEntries` WHERE `ID` = :id AND `UserID` = :user;",
            {"id": id.toString(), "user": userStr},
          );
          ctx.sendOk("Query executed");
          return;
        }

        if (await _loadFolder(ctx, user, id) == null) {
          throw RequestError(ServerErrorCodes.error_not_found);
        }
        if (id == await getRootFolderID(ctx.pool, user)) {
          throw RequestError(ServerErrorCodes.error_access_denied);
        }
        await ctx.pool.transactional((conn) async {
          final subtree = await _collectSubtree(conn, user, id);
          for (final folder in subtree) {
            final keys = {"id": folder, "user": userStr};
            // The folder's own entry inside its parent.
            await conn.execute(
              "DELETE FROM `FolderEntries` WHERE `ID` = :id AND `UserID` = :user;",
              keys,
            );
            // Its contents cascade from the folder row.
            await conn.execute(
              "DELETE FROM `Folders` WHERE `ID` = :id AND `UserID` = :user;",
              keys,
            );
          }
        });
        ctx.sendOk("Query executed");
        return;
      }

    case "PATCH":
      {
        final id = jsUUID(ctx.body['id']);
        if (id == null) throw RequestError(ServerErrorCodes.error_bad_request);
        final name = _requireText(ctx.body['name'], _maxName);
        final isFolder = _isTrue(ctx.body['folder']);
        final now = TimeUtils.getUnixTimestamp();

        try {
          await ctx.pool.transactional((conn) async {
            if (isFolder) {
              final row = await _loadFolder(ctx, user, id);
              if (row == null) throw RequestError(ServerErrorCodes.error_not_found);
              final color = ctx.body['color'] == null
                  ? dbString(row['Color'])
                  : _requireText(ctx.body['color'], _maxColor);
              final desc = ctx.body['desc'] == null
                  ? dbString(row['Description'])
                  : (ctx.body['desc'] is String &&
                            (ctx.body['desc'] as String).length <=
                                _maxDescription
                        ? ctx.body['desc'] as String
                        : throw RequestError(
                            ServerErrorCodes.error_bad_request,
                          ));
              await conn.execute(
                "UPDATE `Folders` SET `Name` = :name, `Color` = :color, `Description` = :desc, `Modified` = :now "
                "WHERE `ID` = :id AND `UserID` = :user;",
                {
                  "name": name,
                  "color": color,
                  "desc": desc,
                  "now": now,
                  "id": id.toString(),
                  "user": userStr,
                },
              );
            }
            await conn.execute(
              "UPDATE `FolderEntries` SET `Name` = :name WHERE `ID` = :id AND `UserID` = :user;",
              {"name": name, "id": id.toString(), "user": userStr},
            );
          });
        } on MySQLServerException {
          throw RequestError(ServerErrorCodes.error_bad_request);
        }
        ctx.sendOk("Updated database.");
        return;
      }

    default:
      throw RequestError(ServerErrorCodes.error_method_not_allowed);
  }
}
