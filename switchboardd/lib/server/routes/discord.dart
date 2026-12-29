import 'dart:math';

import 'package:libac_dart/utils/Hashing.dart';
import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/payloads.dart';
import 'package:switchboardd/server/atlantis.dart';
import 'package:switchboardd/server/context.dart';

const int LINK_CODE_SECONDS = 10 * 60;
const int _maxAttempts = 5;
const Set<String> _proxyModes = {"off", "tags", "front", "sticky"};

final RegExp _snowflake = RegExp(r'^[0-9]{1,20}$');

/// Without characters that are easily confused.
const String _alphabet = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";

String _code(int length) {
  final rnd = Random.secure();
  return List.generate(
    length,
    (_) => _alphabet[rnd.nextInt(_alphabet.length)],
  ).join();
}

String _hashCode(String code) =>
    Hashing.sha256Hash(code.trim().toUpperCase().replaceAll('-', ''));

/// How often each account tried a link code lately, so they can't be guessed.
final Map<String, List<int>> _tries = {};

void _limitTries(String user) {
  final since = TimeUtils.getUnixTimestamp() - LINK_CODE_SECONDS;
  _tries.removeWhere((_, times) => times.every((t) => t < since));
  final mine = _tries.putIfAbsent(user, () => [])..removeWhere((t) => t < since);
  if (mine.length >= 10) throw RequestError(ServerErrorCodes.error_too_many);
  mine.add(TimeUtils.getUnixTimestamp());
}

String _id(dynamic value) {
  if (value is! String || !_snowflake.hasMatch(value)) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  return value;
}

/// /discord and what is below it. See API.md.
Future<void> handleDiscord(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  final segments = ctx.segments;
  final what = segments.length > 1 ? segments[1] : "";
  final arg = segments.length > 2 ? segments[2] : null;

  switch ((ctx.method, what, arg)) {
    case ("GET", "", null):
      return _list(ctx, auth);
    case ("PATCH", "", null):
      return _setMode(ctx, auth);
    case ("DELETE", "", null):
      return _unlink(ctx, auth);
    case ("POST", "confirm", null):
      return _confirm(ctx, auth);
  }

  // The rest is the bot's.
  ctx.requireAdmin();
  switch ((ctx.method, what, arg)) {
    case ("POST", "link", null):
      return _startLink(ctx);
    case ("PUT", "link", null):
      return _finishLink(ctx);
    case ("GET", "users", final String id):
      return _user(ctx, _id(id));
    case ("GET", "alters", final String id):
      return _alters(ctx, _id(id));
    case ("GET", "fronting", null):
      return _frontChanges(ctx);
    case ("POST", "messages", null):
      return _saveMessage(ctx);
    case ("GET", "messages", final String id):
      return _message(ctx, _id(id));
    case ("DELETE", "messages", final String id):
      await ctx.pool.execute(
        "DELETE FROM `DiscordMessages` WHERE `MessageID` = :id;",
        {"id": _id(id)},
      );
      return ctx.sendOk();
  }
  throw RequestError(ServerErrorCodes.error_method_not_allowed);
}

// ---------------------------------------------------------------- linking

Future<void> _startLink(RequestContext ctx) async {
  final discord = _id(ctx.body['discord_id']);
  final name = jsString(ctx.body['discord_name'])?.trim() ?? "";
  if (name.isEmpty || name.length > 64) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  final code = _code(8);
  final expires = TimeUtils.getUnixTimestamp() + LINK_CODE_SECONDS;
  // A new code replaces the one before.
  await ctx.pool.execute(
    "REPLACE INTO `DiscordPending` (`DiscordID`, `DiscordName`, `CodeHash`, `Expires`) VALUES (:id, :name, :hash, :exp);",
    {"id": discord, "name": name, "hash": _hashCode(code), "exp": expires},
  );
  ctx.sendData({"code": code, "expires": expires});
}

Future<void> _confirm(RequestContext ctx, Identity auth) async {
  final code = jsString(ctx.body['code']);
  if (code == null) throw RequestError(ServerErrorCodes.error_bad_request);
  _limitTries(auth.id.toString());
  final confirmation = _code(6);
  final res = await ctx.pool.execute(
    "SELECT `DiscordID`, `DiscordName` FROM `DiscordPending` "
    "WHERE `CodeHash` = :hash AND `Expires` > :now AND (`User` IS NULL OR `User` = :user) LIMIT 1;",
    {
      "hash": _hashCode(code),
      "now": TimeUtils.getUnixTimestamp(),
      "user": auth.id.toString(),
    },
  );
  if (res.rows.isEmpty) throw RequestError(ServerErrorCodes.error_bad_code);
  final row = res.rows.first.assoc();
  final taken = await ctx.pool.execute(
    "UPDATE `DiscordPending` SET `User` = :user, `ConfirmHash` = :hash, `Attempts` = 0 "
    "WHERE `DiscordID` = :id AND (`User` IS NULL OR `User` = :user);",
    {
      "user": auth.id.toString(),
      "hash": _hashCode(confirmation),
      "id": dbString(row['DiscordID']),
    },
  );
  if (taken.affectedRows == BigInt.zero) {
    throw RequestError(ServerErrorCodes.error_bad_code);
  }
  ctx.sendData({
    "confirmation": confirmation,
    "discord_name": dbString(row['DiscordName']),
  });
}

Future<void> _finishLink(RequestContext ctx) async {
  final discord = _id(ctx.body['discord_id']);
  final confirmation = jsString(ctx.body['confirmation']);
  if (confirmation == null) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  final now = TimeUtils.getUnixTimestamp();
  final user = await ctx.pool.transactional((conn) async {
    final res = await conn.execute(
      "SELECT * FROM `DiscordPending` WHERE `DiscordID` = :id AND `Expires` > :now AND `User` IS NOT NULL FOR UPDATE;",
      {"id": discord, "now": now},
    );
    if (res.rows.isEmpty) return null;
    final row = res.rows.first.assoc();
    if (dbString(row['ConfirmHash']) != _hashCode(confirmation)) {
      // Counts even though the link fails, so this must not roll back.
      if (dbInt(row['Attempts']) + 1 >= _maxAttempts) {
        await conn.execute(
          "DELETE FROM `DiscordPending` WHERE `DiscordID` = :id;",
          {"id": discord},
        );
      } else {
        await conn.execute(
          "UPDATE `DiscordPending` SET `Attempts` = `Attempts` + 1 WHERE `DiscordID` = :id;",
          {"id": discord},
        );
      }
      return null;
    }
    final user = dbString(row['User']);
    await conn.execute(
      "REPLACE INTO `DiscordLinks` (`DiscordID`, `User`, `DiscordName`, `LinkedAt`) VALUES (:id, :user, :name, :now);",
      {
        "id": discord,
        "user": user,
        "name": dbString(row['DiscordName']),
        "now": now,
      },
    );
    await conn.execute(
      "DELETE FROM `DiscordPending` WHERE `DiscordID` = :id;",
      {"id": discord},
    );
    return user;
  });
  if (user == null) throw RequestError(ServerErrorCodes.error_bad_code);
  final account = await getServerUser(ctx.pool, UUID.parse(user));
  ctx.sendData({
    "user": user,
    "username": account == null
        ? ""
        : account.username.isEmpty
        ? account.displayName
        : account.username,
  });
}

Future<void> _list(RequestContext ctx, Identity auth) async {
  final res = await ctx.pool.execute(
    "SELECT * FROM `DiscordLinks` WHERE `User` = :user ORDER BY `LinkedAt`;",
    {"user": auth.id.toString()},
  );
  ctx.sendData([
    for (final r in res.rows.map((r) => r.assoc()))
      {
        "discord_id": dbString(r['DiscordID']),
        "discord_name": dbString(r['DiscordName']),
        "linked_at": dbInt(r['LinkedAt']),
        "proxy_mode": dbString(r['ProxyMode']),
      },
  ]);
}

/// The link of [discord], if it exists and this person may manage it.
Future<Map<String, dynamic>> _managed(
  RequestContext ctx,
  Identity auth,
  String discord,
) async {
  final link = await _link(ctx, discord);
  if (dbUUID(link['User']) != auth.id && !auth.isAdmin) {
    throw RequestError(ServerErrorCodes.error_not_found);
  }
  return link;
}

Future<Map<String, dynamic>> _link(RequestContext ctx, String discord) async {
  final res = await ctx.pool.execute(
    "SELECT l.*, u.`UserName`, u.`DisplayName` FROM `DiscordLinks` l "
    "JOIN `users` u ON u.`ID` = l.`User` WHERE l.`DiscordID` = :id LIMIT 1;",
    {"id": discord},
  );
  if (res.rows.isEmpty) throw RequestError(ServerErrorCodes.error_not_found);
  return res.rows.first.assoc();
}

Future<void> _setMode(RequestContext ctx, Identity auth) async {
  final discord = _id(ctx.body['discord_id']);
  final mode = ctx.body['proxy_mode'];
  if (!_proxyModes.contains(mode)) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  await _managed(ctx, auth, discord);
  await ctx.pool.execute(
    "UPDATE `DiscordLinks` SET `ProxyMode` = :mode WHERE `DiscordID` = :id;",
    {"mode": mode, "id": discord},
  );
  ctx.sendOk();
}

Future<void> _unlink(RequestContext ctx, Identity auth) async {
  final discord = _id(ctx.body['discord_id']);
  await _managed(ctx, auth, discord);
  await ctx.pool.transactional((conn) async {
    for (final table in const ["DiscordLinks", "DiscordPending", "DiscordMessages"]) {
      await conn.execute("DELETE FROM `$table` WHERE `DiscordID` = :id;", {
        "id": discord,
      });
    }
  });
  ctx.sendOk();
}

// ---------------------------------------------------------------- what the bot shows

/// Which of the user's fields are the description, color and pronouns.
Future<Map<ServerFieldType, String>> _systemFields(
  RequestContext ctx,
  UUID user,
) async => {
  for (final f in await getAllUserFields(ctx.pool, user))
    if (f.fieldType.value() < 0) f.fieldType: f.fieldID.toString(),
};

/// An alter as the bot shows it.
Map<String, dynamic> alterCard(
  ServerAlter alter,
  Map<ServerFieldType, String> fields,
  String cdnUrl, {
  bool bio = true,
  int? start,
}) {
  dynamic value(ServerFieldType type) {
    final id = fields[type];
    for (final f in alter.fields) {
      if (f.id.toString() == id) return f.data["data"];
    }
    return null;
  }

  String? color;
  final argb = value(ServerFieldType.ColorSys);
  if (argb is List && argb.length == 4 && argb.every((v) => v is num)) {
    final hex = argb
        .map((v) => (v as num).round().clamp(0, 255).toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
    if (hex != "00000000") color = hex;
  }
  String text(ServerFieldType type) {
    final v = value(type);
    return v is String ? v : "";
  }

  return {
    "id": alter.id.toString(),
    "name": alter.name,
    "proxy_name": alter.proxyName,
    "proxies": alter.proxies,
    "pronouns": text(ServerFieldType.Pronouns),
    "color": color,
    "avatar": imageUrl(cdnUrl, alter.user, alter.avatarUrl),
    "banner": imageUrl(cdnUrl, alter.user, alter.bannerUrl),
    if (bio) "bio": text(ServerFieldType.Description),
    "start": start,
  };
}

final RegExp _imageName = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');

/// The address of an image that an alter refers to, or null for none.
String? imageUrl(String cdnUrl, UUID owner, String image) {
  if (image.isEmpty || image == UUID.ZERO.toString()) return null;
  final uri = Uri.tryParse(image);
  if (uri != null && uri.scheme == "https" && uri.host.isNotEmpty) return image;
  if (!_imageName.hasMatch(image)) return null;
  return "$cdnUrl/files/images/${owner.toString()}/$image";
}

Future<void> _user(RequestContext ctx, String discord) async {
  final link = await _link(ctx, discord);
  final user = dbUUID(link['User']);
  final fields = await _systemFields(ctx, user);
  final res = await ctx.pool.execute(
    "SELECT a.*, f.`StartTime` FROM `Fronting` f JOIN `Alters` a ON a.`ID` = f.`AlterID` "
    "WHERE f.`User` = :user AND f.`EndTime` = 0 ORDER BY f.`StartTime` DESC, f.`ID`;",
    {"user": user.toString()},
  );
  ctx.sendData({
    "user": user.toString(),
    "username": dbString(link['UserName'] ?? link['DisplayName']),
    "proxy_mode": dbString(link['ProxyMode']),
    "last": link['LastAlter'],
    "fronting": [
      for (final r in res.rows.map((r) => r.assoc()))
        alterCard(
          rowToServerAlter(r),
          fields,
          ctx.state.cdnUrl,
          start: dbInt(r['StartTime']),
        ),
    ],
  });
}

Future<void> _alters(RequestContext ctx, String discord) async {
  final user = dbUUID((await _link(ctx, discord))['User']);
  final fields = await _systemFields(ctx, user);
  ctx.sendData([
    for (final a in await getAlters(ctx.pool, user))
      alterCard(a, fields, ctx.state.cdnUrl, bio: false),
  ]);
}

Future<void> _frontChanges(RequestContext ctx) async {
  final since = int.tryParse(ctx.query['since'] ?? "");
  if (since == null) throw RequestError(ServerErrorCodes.error_bad_request);
  // A second of overlap, as times are whole seconds.
  final now = TimeUtils.getUnixTimestamp() - 1;
  final res = await ctx.pool.execute(
    "SELECT `DiscordID` FROM `DiscordLinks` l JOIN `users` u ON u.`ID` = l.`User` "
    "WHERE u.`FrontChanged` >= :since;",
    {"since": since},
  );
  ctx.sendData({
    "now": now,
    "changed": [for (final r in res.rows) dbString(r.colByName('DiscordID'))],
  });
}

// ---------------------------------------------------------------- messages

Future<void> _saveMessage(RequestContext ctx) async {
  final discord = _id(ctx.body['discord_id']);
  final alter = jsUUID(ctx.body['alter']);
  final guild = ctx.body['guild_id'];
  final user = dbString((await _link(ctx, discord))['User']);
  if (alter == null) throw RequestError(ServerErrorCodes.error_bad_request);
  final own = await ctx.pool.execute(
    "SELECT 1 FROM `Alters` WHERE `ID` = :id AND `User` = :user LIMIT 1;",
    {"id": alter.toString(), "user": user},
  );
  if (own.rows.isEmpty) throw RequestError(ServerErrorCodes.error_not_found);
  await ctx.pool.execute(
    "REPLACE INTO `DiscordMessages` (`MessageID`, `ChannelID`, `GuildID`, `DiscordID`, `AlterID`, `SentAt`) "
    "VALUES (:id, :channel, :guild, :discord, :alter, :now);",
    {
      "id": _id(ctx.body['message_id']),
      "channel": _id(ctx.body['channel_id']),
      "guild": guild == null ? null : _id(guild),
      "discord": discord,
      "alter": alter.toString(),
      "now": TimeUtils.getUnixTimestamp(),
    },
  );
  // For the sticky mode. Unlike the message, this isn't forgotten after 90 days.
  await ctx.pool.execute(
    "UPDATE `DiscordLinks` SET `LastAlter` = :alter WHERE `DiscordID` = :discord;",
    {"alter": alter.toString(), "discord": discord},
  );
  ctx.sendOk();
}

Future<void> _message(RequestContext ctx, String id) async {
  final res = await ctx.pool.execute(
    "SELECT a.*, m.`DiscordID`, m.`ChannelID` FROM `DiscordMessages` m "
    "JOIN `Alters` a ON a.`ID` = m.`AlterID` WHERE m.`MessageID` = :id LIMIT 1;",
    {"id": id},
  );
  if (res.rows.isEmpty) throw RequestError(ServerErrorCodes.error_not_found);
  final row = res.rows.first.assoc();
  final alter = rowToServerAlter(row);
  ctx.sendData({
    "discord_id": dbString(row['DiscordID']),
    "channel_id": dbString(row['ChannelID']),
    "alter": alterCard(
      alter,
      await _systemFields(ctx, alter.user),
      ctx.state.cdnUrl,
    ),
  });
}
