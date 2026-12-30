import 'dart:convert';

import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/server/permissions.dart';
import 'package:switchboardd/users.dart';

/// Nobody needs to hear of a front from longer ago, in seconds.
const int FRONT_LIFETIME_SECONDS = 60 * 60;
const int REQUEST_LIFETIME_SECONDS = 60 * 60 * 24;

/// Whoever takes a request back and sends it again isn't announced each time.
const int REQUEST_PAUSE_SECONDS = 60 * 60 * 24;

/// What friends hear of each other.
enum News { request, front }

/// Notices of Atlantis have an ID, by which a newer one takes the place of the
/// same one on a phone. These are below zero, one for each kind and [about].
int newsId(News kind, String about) {
  final digits = about.replaceAll("-", "").substring(0, 7);
  return -(int.parse(digits, radix: 16) * News.values.length + kind.index + 1);
}

String shortened(String text, int most) {
  final runes = text.trim().runes;
  return runes.length <= most
      ? text.trim()
      : "${String.fromCharCodes(runes.take(most - 1))}…";
}

/// Takes back what wasn't sent yet to [to], or to everybody.
Future<void> dropNews(
  MySQLConnection conn,
  News kind, {
  required String about,
  String? to,
}) => conn.execute(
  "DELETE FROM `PushMessages` WHERE `NoticeID` = :id"
  "${to == null ? "" : " AND `Token` IN (SELECT `Token` FROM `PushDevices` WHERE `User` = :to)"};",
  {"id": newsId(kind, about), "to": ?to},
);

Future<void> _tell(
  MySQLConnection conn,
  News kind, {
  required String about,
  required String to,
  required String title,
  required String body,
  required int now,
  required int lifetime,
}) async {
  await dropNews(conn, kind, about: about, to: to);
  await conn.execute(
    "INSERT INTO `PushMessages` (`Token`, `NoticeID`, `Title`, `Body`, `Link`, `DueAt`, `Expires`) "
    "SELECT `Token`, :id, :title, :body, NULL, :now, :expires FROM `PushDevices` WHERE `User` = :to;",
    {
      "id": newsId(kind, about),
      "title": shortened(title, 200),
      "body": shortened(body, 400),
      "now": now,
      "expires": now + lifetime,
      "to": to,
    },
  );
}

/// Tells [to] that [from] wants to be their friend, if they want to know.
Future<void> tellRequest(
  MySQLConnection conn, {
  required UUID from,
  required String name,
  required UUID to,
}) async {
  final now = TimeUtils.getUnixTimestamp();
  final ids = {"from": from.toString(), "to": to.toString()};
  final told = await conn.execute(
    "SELECT `At` FROM `RequestNews` WHERE `Sender` = :from AND `Receiver` = :to;",
    ids,
  );
  final last = told.rows.firstOrNull;
  if (last != null &&
      dbInt(last.colByName('At')) > now - REQUEST_PAUSE_SECONDS) {
    return;
  }
  final wanted = await conn.execute(
    "SELECT `Requests` FROM `PushSettings` WHERE `User` = :to;",
    {"to": ids["to"]},
  );
  final row = wanted.rows.firstOrNull;
  if (row != null && !dbBool(row.colByName('Requests'))) return;
  await conn.execute(
    "REPLACE INTO `RequestNews` (`Sender`, `Receiver`, `At`) VALUES (:from, :to, :now);",
    {...ids, "now": now},
  );
  await _tell(
    conn,
    News.request,
    about: ids["from"]!,
    to: ids["to"]!,
    title: "Friend request",
    body: "$name wants to be your friend.",
    now: now,
    lifetime: REQUEST_LIFETIME_SECONDS,
  );
}

/// Tells friends whose front changed, once it was left alone for a while.
Future<void> tellFronts(MySQLConnectionPool pool, int now) async {
  final due = await pool.execute(
    "SELECT `User` FROM `FrontNews` WHERE `DueAt` <= :now ORDER BY `DueAt` LIMIT 500;",
    {"now": now},
  );
  for (final r in due.rows) {
    final user = dbString(r.colByName('User'));
    try {
      await pool.transactional((conn) => _tellFront(conn, user, now));
    } catch (e) {
      // It stays due. The others don't have to wait for it.
      print("[PUSH] A front wasn't announced: ${e.runtimeType}");
    }
  }
}

Future<void> _tellFront(MySQLConnection conn, String user, int now) async {
  final me = {"user": user};
  final res = await conn.execute(
    "SELECT * FROM `FrontNews` WHERE `User` = :user FOR UPDATE;",
    me,
  );
  final row = res.rows.firstOrNull?.assoc();
  if (row == null || row['DueAt'] == null || dbInt(row['DueAt']) > now) return;
  final fronts = await conn.execute(
    "SELECT `AlterID` FROM `Fronting` WHERE `User` = :user AND `EndTime` = 0 ORDER BY `StartTime` DESC;",
    me,
  );
  final after = {for (final f in fronts.rows) dbString(f.colByName('AlterID'))};
  final before = {
    for (final a in json.decode(dbString(row['Told'], "[]")) as List) "$a",
  };
  await conn.execute(
    "UPDATE `FrontNews` SET `Told` = :told, `DueAt` = NULL WHERE `User` = :user;",
    {
      ...me,
      "told": json.encode([...after]),
    },
  );
  // Such as from when this server couldn't send anything.
  if (dbInt(row['DueAt']) < now - FRONT_LIFETIME_SECONDS) return;
  if (before.length == after.length && before.containsAll(after)) return;

  // Both have to want it, for all friends and for this one.
  final friends = await conn.execute(
    "SELECT f.`Friend`, f.`Groups`, o.`UserName`, o.`DisplayName` FROM `Friends` f "
    "JOIN `users` o ON o.`ID` = f.`User` "
    "JOIN `PushSettings` mine ON mine.`User` = f.`User` AND mine.`ShareFronts` = 1 "
    "JOIN `Friends` b ON b.`User` = f.`Friend` AND b.`Friend` = f.`User` AND b.`HearFront` = 1 "
    "JOIN `users` u ON u.`ID` = f.`Friend` "
    "LEFT JOIN `PushSettings` s ON s.`User` = f.`Friend` "
    "WHERE f.`User` = :user AND f.`TellFront` = 1 AND COALESCE(s.`Fronts`, 1) = 1 "
    "AND (COALESCE(o.`AccountLevel`, 0) | COALESCE(u.`AccountLevel`, 0)) & $USER_LEVEL_BANNED = 0 "
    "AND EXISTS (SELECT 1 FROM `PushDevices` d WHERE d.`User` = f.`Friend`);",
    me,
  );
  if (friends.rows.isEmpty) return;

  final all = [...after, ...before.difference(after)];
  final values = {for (final (i, a) in all.indexed) "a$i": a};
  final known = await conn.execute(
    "SELECT `ID`, `Name` FROM `Alters` WHERE `User` = :user AND `ID` IN (${values.keys.map((k) => ":$k").join(", ")});",
    {...me, ...values},
  );
  // Whoever was deleted isn't in here. The rules that hid them are gone.
  final names = {
    for (final a in known.rows)
      dbString(a.colByName('ID')): dbString(a.colByName('Name')),
  };
  final groups = await permissionGroups(conn, UUID.parse(user));
  for (final f in friends.rows.map((r) => r.assoc())) {
    final viewer = Viewer(ranked(groups, groupList(f['Groups'])));
    List<String> seen(Iterable<String> alters) => [
      for (final a in alters)
        if (names.containsKey(a) &&
            viewer.sees(a) &&
            viewer.may(Permission.front, alter: a))
          a,
    ];
    final current = seen(after), then = seen(before);
    // What they may not see isn't hinted at either.
    if (current.length == then.length && current.toSet().containsAll(then))
      continue;
    String list(Iterable<String> alters) {
      final shown = [
        for (final a in alters)
          if (viewer.may(Permission.name, alter: a)) names[a]!,
      ];
      final nameless = alters.length - shown.length;
      const most = 5;
      final more = shown.length - most;
      return [
        ...shown.take(most),
        if (more > 0) "$more more",
        if (nameless == 1) "1 alter whose name is hidden",
        if (nameless > 1) "$nameless alters whose names are hidden",
      ].join(", ");
    }

    final name = dbString(f['UserName']).isEmpty
        ? f['DisplayName']
        : f['UserName'];
    await _tell(
      conn,
      News.front,
      about: user,
      to: dbString(f['Friend']),
      title: dbString(name),
      body: current.isEmpty
          ? "Not fronting any more: ${list(then)}"
          : "Fronting now: ${list(current)}",
      now: now,
      lifetime: FRONT_LIFETIME_SECONDS,
    );
  }
}
