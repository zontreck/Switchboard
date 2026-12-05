import 'dart:convert';
import 'dart:typed_data';

import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/server/context.dart';

/// Upper bound for the encoded per-alter field blob.
const int MAX_ALTER_FIELDS_BYTES = 1024 * 1024;

const int _maxName = 255;
const int _maxProxyName = 64;
const int _maxRef = 64;

Map<String, dynamic> _alterRowToJson(Map<String, dynamic> row) {
  List<dynamic> proxies = [];
  final rawProxies = dbStringOrNull(row['Proxies']);
  if (rawProxies != null && rawProxies.isNotEmpty) {
    try {
      final decoded = json.decode(rawProxies);
      if (decoded is List) proxies = decoded;
    } catch (_) {}
  }
  return {
    "user": dbString(row['User']),
    "id": dbString(row['ID']),
    "name": dbString(row['Name']),
    "avatar_url": dbStringOrNull(row['Avatar']),
    "fields": base64Encode(dbBytes(row['Fields'])),
    "subid": dbInt(row['SubID']),
    "parent": dbStringOrNull(row['ParentID']),
    "flags": dbInt(row['Flags']),
    "proxy_name": dbString(row['ProxyName']),
    "proxies": proxies,
  };
}

/// Decodes the client's base64 field blob, enforcing a size limit.
Uint8List _decodeFields(dynamic value) {
  if (value == null) return Uint8List(0);
  if (value is! String) throw RequestError(ServerErrorCodes.error_bad_request);
  try {
    final bytes = base64Decode(value);
    if (bytes.length > MAX_ALTER_FIELDS_BYTES) {
      throw RequestError(ServerErrorCodes.error_payload_too_large);
    }
    return bytes;
  } on FormatException {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
}

String _proxiesJson(dynamic value) {
  if (value == null) return "[]";
  if (value is! List) throw RequestError(ServerErrorCodes.error_bad_request);
  return json.encode(value.map((e) => e.toString()).toList());
}

String? _limited(dynamic value, int max, {bool nullable = true}) {
  if (value == null) {
    if (nullable) return null;
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  if (value is! String || value.length > max) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  return value;
}

/// A parent alter must be absent, the zero UUID, or one of the user's own alters.
Future<void> _checkParent(RequestContext ctx, UUID user, String? parent) async {
  if (parent == null || parent.isEmpty || parent == UUID.ZERO.toString()) {
    return;
  }
  if (!isUUID(parent)) throw RequestError(ServerErrorCodes.error_bad_request);
  final res = await ctx.pool.execute(
    "SELECT 1 FROM `Alters` WHERE `ID` = :id AND `User` = :user LIMIT 1;",
    {"id": parent, "user": user.toString()},
  );
  if (res.rows.isEmpty) throw RequestError(ServerErrorCodes.error_access_denied);
}

/// /alter/{id}
///
/// - GET    /alter/{id}             fetch one of the user's alters
/// - PUT    /alter/new {alter}      create an alter
/// - PATCH  /alter/{id} {alter}     update an alter (partial)
/// - DELETE /alter/{id}             delete an alter
Future<void> handleAlter(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  final arg = ctx.pathArg;
  if (arg == null) throw RequestError("No such alter");

  if (ctx.method == "PUT") {
    if (arg != "new") throw RequestError(ServerErrorCodes.error_bad_request);
    final alter = ctx.body['alter'];
    if (alter is! Map<String, dynamic>) {
      throw RequestError(ServerErrorCodes.error_bad_request);
    }

    final alterID = UUID.v4();
    final name = _limited(alter['name'], _maxName, nullable: false)!;
    final avatar = _limited(alter['avatar'], _maxRef);
    final parent = _limited(alter['parent'], _maxRef);
    final subid = jsInt(alter['subid']) ?? 0;
    final fields = _decodeFields(alter['fields']);
    final proxyName = _limited(alter['proxy_name'], _maxProxyName) ?? "";
    final proxies = _proxiesJson(alter['proxies']);
    await _checkParent(ctx, auth.id, parent);

    await ctx.pool.execute(
      "INSERT INTO `Alters` (`User`, `ID`, `Name`, `Avatar`, `Fields`, `SubID`, `ParentID`, `Flags`, `ProxyName`, `Proxies`) "
      "VALUES (:user, :id, :name, :avatar, :fields, :subid, :parent, 0, :pname, :proxies);",
      {
        "user": auth.id.toString(),
        "id": alterID.toString(),
        "name": name,
        "avatar": avatar,
        "fields": fields,
        "subid": subid,
        "parent": parent,
        "pname": proxyName,
        "proxies": proxies,
      },
    );

    ctx.sendData({
      "id": alterID.toString(),
      "user": auth.id.toString(),
      "name": name,
      "avatar_url": avatar,
      "fields": base64Encode(fields),
      "subid": subid,
      "parent": parent,
      "flags": 0,
      "proxy_name": proxyName,
      "proxies": json.decode(proxies),
    }, reason: "Alter created");
    return;
  }

  final alterID = jsUUID(arg);
  if (alterID == null) throw RequestError("No such alter");

  final res = await ctx.pool.execute(
    "SELECT * FROM `Alters` WHERE `ID` = :id LIMIT 1;",
    {"id": alterID.toString()},
  );
  if (res.rows.isEmpty) throw RequestError("No such alter");
  final row = res.rows.first.assoc();
  if (dbUUID(row['User']) != auth.id) throw RequestError("Access Denied");

  final ids = {"id": alterID.toString(), "user": auth.id.toString()};

  switch (ctx.method) {
    case "GET":
      ctx.sendData(_alterRowToJson(row), reason: "Alter exists");
      return;

    case "DELETE":
      await ctx.pool.execute(
        "DELETE FROM `Alters` WHERE `User` = :user AND `ID` = :id;",
        ids,
      );
      ctx.sendData(null, reason: "Alter deleted");
      return;

    case "PATCH":
      {
        final alter = ctx.body['alter'];
        if (alter is! Map<String, dynamic>) {
          throw RequestError(ServerErrorCodes.error_bad_request);
        }

        final fields = alter.containsKey('fields')
            ? _decodeFields(alter['fields'])
            : dbBytes(row['Fields']);
        final name = alter.containsKey('name')
            ? _limited(alter['name'], _maxName, nullable: false)
            : dbString(row['Name']);
        final avatar = alter.containsKey('avatar')
            ? _limited(alter['avatar'], _maxRef)
            : dbStringOrNull(row['Avatar']);
        final parent = alter.containsKey('parent')
            ? _limited(alter['parent'], _maxRef)
            : dbStringOrNull(row['ParentID']);
        final subid = jsInt(alter['subid']) ?? dbInt(row['SubID']);
        final flags = jsInt(alter['flags']) ?? dbInt(row['Flags']);
        final proxyName = alter.containsKey('proxy_name')
            ? (_limited(alter['proxy_name'], _maxProxyName) ?? "")
            : dbString(row['ProxyName']);
        final proxies = alter.containsKey('proxies')
            ? _proxiesJson(alter['proxies'])
            : (dbStringOrNull(row['Proxies']) ?? "[]");

        if (parent == alterID.toString()) {
          throw RequestError(ServerErrorCodes.error_bad_request);
        }
        if (alter.containsKey('parent')) {
          await _checkParent(ctx, auth.id, parent);
        }

        await ctx.pool.execute(
          "UPDATE `Alters` SET `Name` = :name, `Avatar` = :avatar, `Fields` = :fields, `SubID` = :subid, "
          "`ParentID` = :parent, `Flags` = :flags, `ProxyName` = :pname, `Proxies` = :proxies "
          "WHERE `User` = :user AND `ID` = :id;",
          {
            ...ids,
            "name": name,
            "avatar": avatar,
            "fields": fields,
            "subid": subid,
            "parent": parent,
            "flags": flags,
            "pname": proxyName,
            "proxies": proxies,
          },
        );
        ctx.sendData(null, reason: "Alter updated");
        return;
      }

    default:
      throw RequestError(ServerErrorCodes.error_method_not_allowed);
  }
}
