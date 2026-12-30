import 'dart:convert';
import 'dart:typed_data';

import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboardd/background.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/server/context.dart';

/// Upper bound for the encoded per-alter field blob. The column could hold
/// 16 MiB.
const int MAX_ALTER_FIELDS_BYTES = 1024 * 1024;

/// Most alters one account can have an order for, or import.
const int maxAlters = 20000;

const int maxAlterName = 255;
const int maxProxyName = 64;
const int _maxRef = 64;

/// What the column can hold.
const int _maxProxies = 0xFFFF;

/// An image: the name of one on the CDN, or an https address.
const int _maxImage = 1024;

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
    "banner_url": dbString(row['Banner']),
    "background": storedBackground(row['Background'])?.toJson(),
    "order": dbInt(row['SortOrder']),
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

String encodeProxies(dynamic value) {
  if (value == null) return "[]";
  if (value is! List) throw RequestError(ServerErrorCodes.error_bad_request);
  final proxies = json.encode(value.map((e) => e.toString()).toList());
  if (utf8.encode(proxies).length > _maxProxies) {
    throw RequestError(ServerErrorCodes.error_payload_too_large);
  }
  return proxies;
}

String? limitedText(dynamic value, int max, {bool nullable = true}) {
  if (value == null) {
    if (nullable) return null;
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  if (value is! String || value.length > max) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  return value;
}

/// Nothing, the name of an image on the CDN, or an https address. Anything else
/// is refused, as other people's apps and the Discord bot will load it.
String imageReference(dynamic value) {
  final image = limitedText(value, _maxImage) ?? "";
  if (image.isEmpty || RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$').hasMatch(image)) {
    return image;
  }
  final uri = Uri.tryParse(image);
  if (uri == null || uri.scheme != "https" || uri.host.isEmpty) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  return image;
}

/// Reads a [Background] from a request, as the column has it. Null for none.
String? backgroundColumn(dynamic js) {
  if (js == null) return null;
  final background = Background.read(js);
  if (background == null) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  imageReference(background.image);
  return json.encode(background);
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
  if (res.rows.isEmpty)
    throw RequestError(ServerErrorCodes.error_access_denied);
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
    final name = limitedText(alter['name'], maxAlterName, nullable: false)!;
    final avatar = imageReference(alter['avatar']);
    final banner = imageReference(alter['banner']);
    final background = backgroundColumn(alter['background']);
    final parent = limitedText(alter['parent'], _maxRef);
    final subid = jsInt(alter['subid']) ?? 0;
    final fields = _decodeFields(alter['fields']);
    final proxyName = limitedText(alter['proxy_name'], maxProxyName) ?? "";
    final proxies = encodeProxies(alter['proxies']);
    await _checkParent(ctx, auth.id, parent);

    await ctx.pool.execute(
      "INSERT INTO `Alters` (`User`, `ID`, `Name`, `Avatar`, `Banner`, `Background`, `Fields`, `SubID`, `ParentID`, `Flags`, `ProxyName`, `Proxies`, `SortOrder`) "
      "SELECT :user, :id, :name, :avatar, :banner, :background, :fields, :subid, :parent, 0, :pname, :proxies, COALESCE(MAX(`SortOrder`) + 1, 0) "
      "FROM `Alters` WHERE `User` = :user;",
      {
        "user": auth.id.toString(),
        "id": alterID.toString(),
        "name": name,
        "avatar": avatar,
        "banner": banner,
        "background": background,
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
      "banner_url": banner,
      "background": storedBackground(background)?.toJson(),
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
  if (dbUUID(row['User']) != auth.id &&
      !(auth.isAdmin && ctx.method == "GET")) {
    throw RequestError(ServerErrorCodes.error_access_denied);
  }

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
      await touchFront(ctx.pool, auth.id);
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
            ? limitedText(alter['name'], maxAlterName, nullable: false)
            : dbString(row['Name']);
        final avatar = alter.containsKey('avatar')
            ? imageReference(alter['avatar'])
            : dbStringOrNull(row['Avatar']);
        final banner = alter.containsKey('banner')
            ? imageReference(alter['banner'])
            : dbString(row['Banner']);
        final background = alter.containsKey('background')
            ? backgroundColumn(alter['background'])
            : dbStringOrNull(row['Background']);
        final parent = alter.containsKey('parent')
            ? limitedText(alter['parent'], _maxRef)
            : dbStringOrNull(row['ParentID']);
        final subid = jsInt(alter['subid']) ?? dbInt(row['SubID']);
        final flags = jsInt(alter['flags']) ?? dbInt(row['Flags']);
        final proxyName = alter.containsKey('proxy_name')
            ? (limitedText(alter['proxy_name'], maxProxyName) ?? "")
            : dbString(row['ProxyName']);
        final proxies = alter.containsKey('proxies')
            ? encodeProxies(alter['proxies'])
            : (dbStringOrNull(row['Proxies']) ?? "[]");

        if (parent == alterID.toString()) {
          throw RequestError(ServerErrorCodes.error_bad_request);
        }
        if (alter.containsKey('parent')) {
          await _checkParent(ctx, auth.id, parent);
        }

        await ctx.pool.execute(
          "UPDATE `Alters` SET `Name` = :name, `Avatar` = :avatar, `Banner` = :banner, `Background` = :background, `Fields` = :fields, `SubID` = :subid, "
          "`ParentID` = :parent, `Flags` = :flags, `ProxyName` = :pname, `Proxies` = :proxies "
          "WHERE `User` = :user AND `ID` = :id;",
          {
            ...ids,
            "name": name,
            "avatar": avatar,
            "banner": banner,
            "background": background,
            "fields": fields,
            "subid": subid,
            "parent": parent,
            "flags": flags,
            "pname": proxyName,
            "proxies": proxies,
          },
        );
        await touchFront(ctx.pool, auth.id);
        ctx.sendData(null, reason: "Alter updated");
        return;
      }

    default:
      throw RequestError(ServerErrorCodes.error_method_not_allowed);
  }
}
