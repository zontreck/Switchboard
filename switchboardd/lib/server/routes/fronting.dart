import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/server/context.dart';

Map<String, dynamic> _frontRow(Map<String, dynamic> row) => {
  "id": dbString(row['ID']),
  "alter": dbString(row['AlterID']),
  "start": dbInt(row['StartTime']),
  "end": dbInt(row['EndTime']),
};

Future<UUID> _ownedAlter(RequestContext ctx, UUID user, dynamic value) async {
  final alter = jsUUID(value);
  if (alter == null) throw RequestError(ServerErrorCodes.error_bad_request);
  final res = await ctx.pool.execute(
    "SELECT 1 FROM `Alters` WHERE `ID` = :id AND `User` = :user LIMIT 1;",
    {"id": alter.toString(), "user": user.toString()},
  );
  if (res.rows.isEmpty) throw RequestError(ServerErrorCodes.error_access_denied);
  return alter;
}

/// /fronting
///
/// - GET    /fronting?history=true|false   front history, or current fronters
///          &user={id}                    somebody else's, for administrators
/// - POST   /fronting {alter}              put an alter in front
/// - PUT    /fronting {alter, start, end}  insert a history entry
/// - DELETE /fronting {id}                 delete a history entry
/// - PATCH  /fronting {id: alterID}        take an alter out of front
/// - PATCH  /fronting {front, start, end?} correct when a front was. Only one that
///                                       is over has an end
Future<void> handleFronting(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  final user = auth.id.toString();
  // Legacy behaviour: an empty list is sent as null.
  dynamic orNull(List<dynamic> l) => l.isEmpty ? null : l;

  switch (ctx.method) {
    case "GET":
      {
        final history = ctx.query['history'] == "true";
        final whose = ctx.query['user'];
        if (whose != null && whose != user) ctx.requireAdmin();
        final res = await ctx.pool.execute(
          history
              ? "SELECT * FROM `Fronting` WHERE `User` = :user ORDER BY `StartTime` DESC;"
              : "SELECT * FROM `Fronting` WHERE `User` = :user AND `EndTime` = 0 ORDER BY `StartTime` DESC;",
          {"user": whose ?? user},
        );
        final data = res.rows.map((r) => _frontRow(r.assoc())).toList();
        ctx.sendData(orNull(data), reason: history ? "history" : "fronters");
        return;
      }

    case "POST":
      {
        final alter = await _ownedAlter(ctx, auth.id, ctx.body['alter']);
        final existing = await ctx.pool.execute(
          "SELECT 1 FROM `Fronting` WHERE `User` = :user AND `EndTime` = 0 AND `AlterID` = :alter LIMIT 1;",
          {"user": user, "alter": alter.toString()},
        );
        if (existing.rows.isNotEmpty) throw RequestError("already fronting");

        final id = UUID.v4();
        final start = TimeUtils.getUnixTimestamp();
        await ctx.pool.execute(
          "INSERT INTO `Fronting` (`ID`, `User`, `AlterID`, `StartTime`, `EndTime`) VALUES (:id, :user, :alter, :start, 0);",
          {"id": id.toString(), "user": user, "alter": alter.toString(), "start": start},
        );
        await touchFront(ctx.pool, auth.id);
        ctx.sendData({
          "id": id.toString(),
          "alter": alter.toString(),
          "start": start,
        }, reason: "front status set");
        return;
      }

    case "PUT":
      {
        final alter = await _ownedAlter(ctx, auth.id, ctx.body['alter']);
        final start = jsInt(ctx.body['start']);
        final end = jsInt(ctx.body['end']) ?? 0;
        if (start == null || start < 0 || end < 0 || (end != 0 && end < start)) {
          throw RequestError(ServerErrorCodes.error_bad_request);
        }
        final id = UUID.v4();
        await ctx.pool.execute(
          "INSERT INTO `Fronting` (`ID`, `User`, `AlterID`, `StartTime`, `EndTime`) VALUES (:id, :user, :alter, :start, :end);",
          {
            "id": id.toString(),
            "user": user,
            "alter": alter.toString(),
            "start": start,
            "end": end,
          },
        );
        await touchFront(ctx.pool, auth.id);
        ctx.sendData({
          "id": id.toString(),
          "alter": alter.toString(),
          "start": start,
          "end": end,
        }, reason: "front history object inserted");
        return;
      }

    case "DELETE":
      {
        final id = jsUUID(ctx.body['id']);
        if (id == null) throw RequestError("0x01650-No Front Object");
        final res = await ctx.pool.execute(
          "DELETE FROM `Fronting` WHERE `User` = :user AND `ID` = :id;",
          {"user": user, "id": id.toString()},
        );
        if (res.affectedRows == BigInt.zero) {
          throw RequestError("0x01650-No Front Object");
        }
        await touchFront(ctx.pool, auth.id);
        ctx.sendData(null, reason: "deleted");
        return;
      }

    case "PATCH" when ctx.body.containsKey('front'):
      {
        final id = jsUUID(ctx.body['front']);
        final start = jsInt(ctx.body['start']);
        final changesEnd = ctx.body.containsKey('end');
        final newEnd = jsInt(ctx.body['end']);
        // Phones may be a little ahead.
        final latest = TimeUtils.getUnixTimestamp() + 300;
        if (id == null ||
            start == null ||
            start <= 0 ||
            start > latest ||
            changesEnd && (newEnd == null || newEnd <= 0 || newEnd > latest)) {
          throw RequestError(ServerErrorCodes.error_bad_request);
        }
        final front = {"user": user, "id": id.toString()};
        final res = await ctx.pool.execute(
          "SELECT `EndTime` FROM `Fronting` WHERE `User` = :user AND `ID` = :id;",
          front,
        );
        if (res.rows.isEmpty) {
          throw RequestError(ServerErrorCodes.error_not_found);
        }
        final oldEnd = dbInt(res.rows.first.colByName('EndTime'));
        final end = newEnd ?? oldEnd;
        if (oldEnd == 0 && changesEnd || end != 0 && end < start) {
          throw RequestError(ServerErrorCodes.error_bad_request);
        }
        await ctx.pool.execute(
          "UPDATE `Fronting` SET `StartTime` = :start, `EndTime` = :end WHERE `User` = :user AND `ID` = :id AND `EndTime` = :old;",
          {...front, "start": start, "end": end, "old": oldEnd},
        );
        await touchFront(ctx.pool, auth.id);
        ctx.sendData(null, reason: "corrected");
        return;
      }

    case "PATCH":
      {
        final alter = jsUUID(ctx.body['id']);
        if (alter == null) throw RequestError("0x01677-No Front Object");
        final res = await ctx.pool.execute(
          "SELECT * FROM `Fronting` WHERE `User` = :user AND `AlterID` = :alter AND `EndTime` = 0 ORDER BY `StartTime` DESC LIMIT 1;",
          {"user": user, "alter": alter.toString()},
        );
        if (res.rows.isEmpty) throw RequestError("0x01677-No Front Object");
        final row = res.rows.first.assoc();
        final end = TimeUtils.getUnixTimestamp();
        await ctx.pool.execute(
          "UPDATE `Fronting` SET `EndTime` = :end WHERE `ID` = :id AND `User` = :user;",
          {"end": end, "id": dbString(row['ID']), "user": user},
        );
        await touchFront(ctx.pool, auth.id);
        ctx.sendData({
          "id": dbString(row['ID']),
          "end": end,
          "alter": alter.toString(),
          "start": dbInt(row['StartTime']),
        }, reason: "removed from front");
        return;
      }

    default:
      throw RequestError("0x01541-Unknown RequestType");
  }
}

/// /feedback — authenticated placeholder, matching the legacy API which only
/// checked the session. The Feedback tables exist but the feature has no
/// behaviour defined yet.
Future<void> handleFeedback(RequestContext ctx) async {
  if (!ctx.loggedIn) throw RequestError("not logged in");
  ctx.sendData(<dynamic>[]);
}
