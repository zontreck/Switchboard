import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/server/context.dart';
import 'package:switchboardd/server/news.dart';

/// The most phones an account can have. The one not used for longest goes.
const int MAX_DEVICES = 20;

final _tokens = {
  "ios": RegExp(r'^[0-9a-f]{64,200}$'),
  "android": RegExp(r'^[A-Za-z0-9_:-]{20,512}$'),
};

/// What can be turned on and off, and its column in `PushSettings`.
const _settings = {
  "updates": "Switchboard",
  "alerts": "System",
  "requests": "Requests",
  "fronts": "Fronts",
  "share_fronts": "ShareFronts",
};

/// How apps before 0.4.3 call the first two.
const _before = {"switchboard": "updates", "system": "alerts"};

/// /push: which notifications somebody wants, and what the app needs to know to
/// sign up a phone. None of that is secret.
Future<void> handlePush(RequestContext ctx) async {
  final user = ctx.requireLogin().id.toString();
  switch (ctx.method) {
    case "GET":
      final res = await ctx.pool.execute(
        "SELECT * FROM `PushSettings` WHERE `User` = :user;",
        {"user": user},
      );
      final row = res.rows.firstOrNull?.assoc();
      final wanted = {
        for (final MapEntry(:key, :value) in _settings.entries)
          // Somebody's own front is only announced if they said so.
          key: row == null ? key != "share_fronts" : dbBool(row[value]),
      };
      ctx.sendData({
        "ios": ctx.state.push.apple != null,
        "android": ctx.state.push.google?.app,
        ...wanted,
        for (final MapEntry(:key, :value) in _before.entries)
          key: wanted[value],
      });
    case "PUT":
      final changes = {
        for (final MapEntry(:key, :value) in ctx.body.entries)
          _settings[_before[key] ?? key]: value,
      };
      if (changes.isEmpty ||
          changes.containsKey(null) ||
          changes.values.any((v) => v is! bool)) {
        throw RequestError(ServerErrorCodes.error_bad_request);
      }
      await ctx.pool.transactional((conn) async {
        await conn.execute(
          "INSERT IGNORE INTO `PushSettings` (`User`) VALUES (:user);",
          {"user": user},
        );
        await conn.execute(
          "UPDATE `PushSettings` SET ${changes.keys.map((c) => "`$c` = :$c").join(", ")} WHERE `User` = :user;",
          {
            "user": user,
            for (final MapEntry(:key, :value) in changes.entries)
              key!: value == true ? 1 : 0,
          },
        );
        if (changes["ShareFronts"] == false) {
          await dropNews(conn, News.front, about: user);
        }
      });
      ctx.sendOk();
    default:
      throw RequestError(ServerErrorCodes.error_method_not_allowed);
  }
}

/// /push/devices: the phones of whoever is signed in to the app.
Future<void> handlePushDevices(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  // Scripts and bots have no phone.
  if (auth.personal) {
    throw RequestError(ServerErrorCodes.error_insufficient_privileges);
  }
  final user = auth.id.toString();
  final token = ctx.body['token'];
  if (token is! String) throw RequestError(ServerErrorCodes.error_bad_request);

  switch (ctx.method) {
    case "POST":
      final platform = ctx.body['platform'];
      final sandbox = ctx.body['sandbox'] ?? false;
      if (_tokens[platform]?.hasMatch(token) != true || sandbox is! bool) {
        throw RequestError(ServerErrorCodes.error_bad_request);
      }
      // A phone is one person's at a time: whoever signed in last.
      await ctx.pool.execute(
        "INSERT INTO `PushDevices` (`Token`, `User`, `Platform`, `Sandbox`, `SeenAt`) "
        "VALUES (:token, :user, :platform, :sandbox, :now) "
        "ON DUPLICATE KEY UPDATE `User` = VALUES(`User`), `Platform` = VALUES(`Platform`), "
        "`Sandbox` = VALUES(`Sandbox`), `SeenAt` = VALUES(`SeenAt`);",
        {
          "token": token,
          "user": user,
          "platform": platform,
          "sandbox": sandbox ? 1 : 0,
          "now": TimeUtils.getUnixTimestamp(),
        },
      );
      await ctx.pool.execute(
        "DELETE FROM `PushDevices` WHERE `User` = :user AND `Token` NOT IN ("
        "SELECT `Token` FROM (SELECT `Token` FROM `PushDevices` WHERE `User` = :user "
        "ORDER BY `SeenAt` DESC, `Token` = :token DESC LIMIT $MAX_DEVICES) AS `newest`);",
        {"user": user, "token": token},
      );
      ctx.sendOk();
    case "DELETE":
      await ctx.pool.execute(
        "DELETE FROM `PushDevices` WHERE `Token` = :token AND `User` = :user;",
        {"token": token, "user": user},
      );
      ctx.sendOk();
    default:
      throw RequestError(ServerErrorCodes.error_method_not_allowed);
  }
}
