import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/server/context.dart';

/// The most phones an account can have. The one not used for longest goes.
const int MAX_DEVICES = 20;

final _tokens = {
  "ios": RegExp(r'^[0-9a-f]{64,200}$'),
  "android": RegExp(r'^[A-Za-z0-9_:-]{20,512}$'),
};

/// /push: which notifications somebody wants, and what the app needs to know to
/// sign up a phone. None of that is secret.
Future<void> handlePush(RequestContext ctx) async {
  final user = ctx.requireLogin().id.toString();
  switch (ctx.method) {
    case "GET":
      final res = await ctx.pool.execute(
        "SELECT `Switchboard`, `System` FROM `PushSettings` WHERE `User` = :user;",
        {"user": user},
      );
      final row = res.rows.firstOrNull;
      ctx.sendData({
        "ios": ctx.state.push.apple != null,
        "android": ctx.state.push.google?.app,
        "switchboard": row == null || dbBool(row.colByName('Switchboard')),
        "system": row == null || dbBool(row.colByName('System')),
      });
    case "PUT":
      final switchboard = ctx.body['switchboard'], system = ctx.body['system'];
      if (switchboard is! bool || system is! bool) {
        throw RequestError(ServerErrorCodes.error_bad_request);
      }
      await ctx.pool.execute(
        "INSERT INTO `PushSettings` (`User`, `Switchboard`, `System`) VALUES (:user, :a, :b) "
        "ON DUPLICATE KEY UPDATE `Switchboard` = VALUES(`Switchboard`), `System` = VALUES(`System`);",
        {"user": user, "a": switchboard ? 1 : 0, "b": system ? 1 : 0},
      );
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
