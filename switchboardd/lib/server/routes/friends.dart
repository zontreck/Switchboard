import 'dart:convert';

import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/background.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/payloads.dart';
import 'package:switchboardd/server/context.dart';
import 'package:switchboardd/server/news.dart';
import 'package:switchboardd/server/permissions.dart';
import 'package:switchboardd/server/routes/discord.dart' show imageUrl;
import 'package:switchboardd/server/routes/organize.dart' show ownAlters;
import 'package:switchboardd/users.dart';

const int maxFriends = 1000;

/// Requests that weren't answered yet.
const int maxRequests = 200;

/// Where a request is. Whoever sent it isn't told that it was declined, and
/// can't send it again.
class _Request {
  static const waiting = 0;
  static const declined = 1;

  /// Declined, and then taken back.
  static const gone = 2;
}

typedef _Account = ({UUID id, String name, bool employee});

String _nameOf(Map<String, dynamic> row) => dbString(
  dbString(row['UserName']).isEmpty ? row['DisplayName'] : row['UserName'],
);

Future<_Account> _account(
  MySQLConnection conn, {
  String? name,
  String? id,
}) async {
  if (id == null && (name == null || name.isEmpty || name.length > 255)) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  final res = await conn.execute(
    id != null
        // The file that an ID is from can be older than a move.
        ? "SELECT * FROM `users` WHERE `ID` = :v OR `ID` = "
              "(SELECT `NewID` FROM `MovedAccounts` WHERE `OldID` = :v) LIMIT 1;"
        : "SELECT * FROM `users` WHERE `UserName` = :v LIMIT 1;",
    {"v": id ?? name},
  );
  final row = res.rows.firstOrNull?.assoc();
  if (row == null || dbInt(row['AccountLevel']) & USER_LEVEL_BANNED != 0) {
    throw RequestError(ServerErrorCodes.error_no_such_user);
  }
  return (
    id: dbUUID(row['ID']),
    name: _nameOf(row),
    employee: dbInt(row['Employee']) != 0,
  );
}

/// /friends and /friends/{id}. See API.md.
Future<void> handleFriends(RequestContext ctx) async {
  final me = ctx.requireLogin().id;
  final arg = ctx.pathArg;
  if (arg == null) {
    return switch (ctx.method) {
      "GET" => _list(ctx, me),
      "POST" => _ask(ctx, me),
      _ => throw RequestError(ServerErrorCodes.error_method_not_allowed),
    };
  }
  final other = jsUUID(arg)?.toString();
  if (other == null) throw RequestError(ServerErrorCodes.error_bad_request);
  return switch (ctx.method) {
    "PATCH" => _assign(ctx, me, other),
    "DELETE" => _remove(ctx, me, other),
    _ => throw RequestError(ServerErrorCodes.error_method_not_allowed),
  };
}

Future<void> _list(RequestContext ctx, UUID me) async {
  final user = {"me": me.toString()};
  final (groups, friends, requests, imported) = await ctx.pool.withConnection((
    conn,
  ) async {
    return (
      await permissionGroups(conn, me),
      await conn.execute(
        "SELECT f.*, u.`UserName`, u.`DisplayName`, u.`Employee` FROM `Friends` f JOIN `users` u ON u.`ID` = f.`Friend` "
        "WHERE f.`User` = :me ORDER BY u.`UserName`;",
        user,
      ),
      await conn.execute(
        "SELECT r.*, u.`ID` AS `Other`, u.`UserName`, u.`DisplayName`, u.`Employee` FROM `FriendRequests` r "
        "JOIN `users` u ON u.`ID` = IF(r.`Sender` = :me, r.`Receiver`, r.`Sender`) "
        "WHERE (r.`Sender` = :me AND r.`State` <> ${_Request.gone}) "
        "OR (r.`Receiver` = :me AND r.`State` = ${_Request.waiting}) ORDER BY r.`SentAt` DESC;",
        user,
      ),
      await conn.execute(
        "SELECT * FROM `ImportedFriends` WHERE `User` = :me ORDER BY `Name`;",
        user,
      ),
    );
  });
  final known = {
    for (final g in groups)
      if (g.kind != GroupKind.everyone) g.id,
  };
  List<String> groupsOf(Map<String, dynamic> row) => [
    for (final g in groupList(row['Groups']))
      if (known.contains(g)) g,
  ];
  final asked = [for (final r in requests.rows) r.assoc()];
  List<Map<String, dynamic>> side(bool sent) => [
    for (final r in asked)
      if ((dbString(r['Sender']) == me.toString()) == sent)
        {
          "id": dbString(r['Other']),
          "name": _nameOf(r),
          "employee": dbInt(r['Employee']) != 0,
          "sent": dbInt(r['SentAt']),
        },
  ];
  ctx.sendData({
    "friends": [
      for (final r in friends.rows.map((r) => r.assoc()))
        {
          "id": dbString(r['Friend']),
          "name": _nameOf(r),
          "employee": dbInt(r['Employee']) != 0,
          "since": dbInt(r['Since']),
          "groups": groupsOf(r),
          "tell_front": dbBool(r['TellFront']),
          "hear_front": dbBool(r['HearFront']),
        },
    ],
    "incoming": side(false),
    "outgoing": side(true),
    "imported": [
      for (final r in imported.rows.map((r) => r.assoc()))
        {
          "id": dbString(r['Friend']),
          "name": dbString(r['Name']),
          "groups": groupsOf(r),
        },
    ],
  });
}

/// Asks somebody, by name or by the ID of somebody who asked or was imported.
/// If they asked already, this accepts.
Future<void> _ask(RequestContext ctx, UUID me) async {
  final id = ctx.body['id'] == null
      ? null
      : (jsUUID(ctx.body['id']) ??
                (throw RequestError(ServerErrorCodes.error_bad_request)))
            .toString();
  final name = jsString(ctx.body['name'])?.trim();
  final friends = await ctx.pool.transactional((conn) async {
    final other = await _account(conn, name: name, id: id);
    if (other.id == me) throw RequestError(ServerErrorCodes.error_bad_request);
    final mine = me.toString(), theirs = other.id.toString();
    final both = {"me": mine, "other": theirs};
    // Two people who ask each other at once take turns, always in this order.
    // What follows has to be read with a lock too, or it is as it was before.
    await conn.execute(
      "SELECT `ID` FROM `users` WHERE `ID` IN (:me, :other) ORDER BY `ID` FOR UPDATE;",
      both,
    );
    final already = await conn.execute(
      "SELECT 1 FROM `Friends` WHERE `User` = :me AND `Friend` = :other FOR UPDATE;",
      both,
    );
    if (already.rows.isNotEmpty) return true;

    final asked = await conn.execute(
      "SELECT 1 FROM `FriendRequests` WHERE `Sender` = :other AND `Receiver` = :me AND `State` <> ${_Request.gone} FOR UPDATE;",
      both,
    );
    if (asked.rows.isNotEmpty) {
      await _become(conn, me, other.id);
      await _become(conn, other.id, me);
      await conn.execute(
        "DELETE FROM `FriendRequests` WHERE (`Sender` = :me AND `Receiver` = :other) OR (`Sender` = :other AND `Receiver` = :me);",
        both,
      );
      await dropNews(conn, News.request, about: theirs, to: mine);
      await dropNews(conn, News.request, about: mine, to: theirs);
      return true;
    }

    final waiting = await conn.execute(
      "SELECT COUNT(*) AS c FROM `FriendRequests` WHERE `Sender` = :me AND `Receiver` <> :other AND `State` <> ${_Request.gone};",
      both,
    );
    if (dbInt(waiting.rows.first.colByName('c')) >= maxRequests) {
      throw RequestError(ServerErrorCodes.error_too_many);
    }
    // Whoever declined it, or didn't answer yet, isn't told again.
    final before = await conn.execute(
      "SELECT 1 FROM `FriendRequests` WHERE `Sender` = :me AND `Receiver` = :other;",
      both,
    );
    await conn.execute(
      "INSERT INTO `FriendRequests` (`Sender`, `Receiver`, `State`, `SentAt`) VALUES (:me, :other, ${_Request.waiting}, :now) "
      "ON DUPLICATE KEY UPDATE `State` = IF(`State` = ${_Request.gone}, ${_Request.declined}, `State`);",
      {...both, "now": TimeUtils.getUnixTimestamp()},
    );
    if (before.rows.isEmpty) {
      final own = await _account(conn, id: mine);
      await tellRequest(conn, from: me, name: own.name, to: other.id);
    }
    return false;
  });
  ctx.sendData({"state": friends ? "friends" : "sent"});
}

/// Makes [other] a friend of [user], with the groups from an import, or Friends.
Future<void> _become(MySQLConnection conn, UUID user, UUID other) async {
  final ids = {"user": user.toString(), "other": other.toString()};
  final count = await conn.execute(
    "SELECT COUNT(*) AS c FROM `Friends` WHERE `User` = :user;",
    {"user": user.toString()},
  );
  if (dbInt(count.rows.first.colByName('c')) >= maxFriends) {
    throw RequestError(ServerErrorCodes.error_too_many);
  }
  const theirs =
      "`User` = :user AND (`Friend` = :other OR `Friend` IN "
      "(SELECT `OldID` FROM `MovedAccounts` WHERE `NewID` = :other))";
  final imported = await conn.execute(
    "SELECT `Groups` FROM `ImportedFriends` WHERE $theirs LIMIT 1;",
    ids,
  );
  final groups = imported.rows.isNotEmpty
      ? groupList(imported.rows.first.colByName('Groups'))
      : [
          for (final g in await permissionGroups(conn, user, lock: true))
            if (g.kind == GroupKind.friends) g.id,
        ];
  await conn.execute(
    "INSERT IGNORE INTO `Friends` (`User`, `Friend`, `Groups`, `Since`) VALUES (:user, :other, :groups, :now);",
    {
      ...ids,
      "groups": json.encode(groups),
      "now": TimeUtils.getUnixTimestamp(),
    },
  );
  await conn.execute("DELETE FROM `ImportedFriends` WHERE $theirs;", ids);
}

/// Checks a list of one's own groups. Everyone isn't given to anybody.
List<String> _ownGroups(List<PermissionGroup> all, dynamic value) {
  final known = {
    for (final g in all)
      if (g.kind != GroupKind.everyone) g.id,
  };
  if (value is! List || value.toSet().length != value.length) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  if (!value.every(known.contains)) {
    throw RequestError(ServerErrorCodes.error_not_found);
  }
  return value.cast<String>().toList();
}

/// Which groups a friend has, the first one counting most, whether they are told
/// of one's front, and whether one hears of theirs. What isn't given stays.
Future<void> _assign(RequestContext ctx, UUID me, String other) async {
  final tell = ctx.body['tell_front'], hear = ctx.body['hear_front'];
  if (tell is! bool? ||
      hear is! bool? ||
      tell == null && hear == null && !ctx.body.containsKey('groups')) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  await ctx.pool.transactional((conn) async {
    final groups = ctx.body.containsKey('groups')
        ? _ownGroups(
            await permissionGroups(conn, me, lock: true),
            ctx.body['groups'],
          )
        : null;
    final ids = {"me": me.toString(), "other": other};
    final found = await conn.execute(
      "SELECT 1 FROM `Friends` WHERE `User` = :me AND `Friend` = :other FOR UPDATE;",
      ids,
    );
    if (found.rows.isEmpty)
      throw RequestError(ServerErrorCodes.error_not_found);
    await conn.execute(
      "UPDATE `Friends` SET `Groups` = COALESCE(:groups, `Groups`), `TellFront` = COALESCE(:tell, `TellFront`), "
      "`HearFront` = COALESCE(:hear, `HearFront`) WHERE `User` = :me AND `Friend` = :other;",
      {
        ...ids,
        "groups": groups == null ? null : json.encode(groups),
        "tell": tell == null ? null : (tell ? 1 : 0),
        "hear": hear == null ? null : (hear ? 1 : 0),
      },
    );
    // What they may see could be less now.
    if (groups != null || tell == false) {
      await dropNews(conn, News.front, about: ids["me"]!, to: other);
    }
    if (hear == false) {
      await dropNews(conn, News.front, about: other, to: ids["me"]!);
    }
  });
  ctx.sendOk();
}

Future<void> _remove(RequestContext ctx, UUID me, String other) async {
  final ids = {"me": me.toString(), "other": other};
  final statements = switch (ctx.body['from']) {
    // Neither sees anything of the other any more.
    "friends" => [
      "DELETE FROM `Friends` WHERE (`User` = :me AND `Friend` = :other) OR (`User` = :other AND `Friend` = :me);",
    ],
    "incoming" => [
      "UPDATE `FriendRequests` SET `State` = ${_Request.declined} WHERE `Sender` = :other AND `Receiver` = :me AND `State` = ${_Request.waiting};",
    ],
    "outgoing" => [
      "DELETE FROM `FriendRequests` WHERE `Sender` = :me AND `Receiver` = :other AND `State` = ${_Request.waiting};",
      "UPDATE `FriendRequests` SET `State` = ${_Request.gone} WHERE `Sender` = :me AND `Receiver` = :other;",
    ],
    "imported" => [
      "DELETE FROM `ImportedFriends` WHERE `User` = :me AND `Friend` = :other;",
    ],
    _ => throw RequestError(ServerErrorCodes.error_bad_request),
  };
  await ctx.pool.transactional((conn) async {
    for (final sql in statements) {
      await conn.execute(sql, ids);
    }
    final mine = ids["me"]!;
    switch (ctx.body['from']) {
      case "friends":
        await dropNews(conn, News.front, about: mine, to: other);
        await dropNews(conn, News.front, about: other, to: mine);
      case "incoming":
        await dropNews(conn, News.request, about: other, to: mine);
      case "outgoing":
        await dropNews(conn, News.request, about: mine, to: other);
    }
  });
  ctx.sendOk();
}

// ----------------------------------------------------------------- groups

/// /groups and /groups/{id}. See API.md.
Future<void> handleGroups(RequestContext ctx) async {
  final me = ctx.requireLogin().id;
  final arg = ctx.pathArg;
  if (arg == null) {
    if (ctx.method == "GET") {
      final groups = await ctx.pool.withConnection(
        (conn) => permissionGroups(conn, me),
      );
      return ctx.sendData([for (final g in groups) g.toJson()]);
    }
    ctx.requireMethod("POST");
    final id = UUID.v4().toString();
    final name = permissionGroupName(ctx.body['name']);
    await ctx.pool.transactional((conn) async {
      final groups = await permissionGroups(conn, me, lock: true);
      if (groups.length >= maxPermissionGroups) {
        throw RequestError(ServerErrorCodes.error_too_many);
      }
      final from = ctx.body['copy'];
      final copy = groups.where((g) => g.id == from).firstOrNull;
      if (from != null && copy == null) {
        throw RequestError(ServerErrorCodes.error_not_found);
      }
      await savePermissionGroup(
        conn,
        me,
        PermissionGroup(
          id: id,
          kind: GroupKind.custom,
          name: name,
          all: copy?.all,
          alters: copy?.alters,
        ),
        groups.length,
      );
    });
    return ctx.sendData({"id": id});
  }

  final PermissionGroup changed = await ctx.pool.transactional((conn) async {
    final groups = await permissionGroups(conn, me, lock: true);
    final group = groups.where((g) => g.id == arg).firstOrNull;
    if (group == null) throw RequestError(ServerErrorCodes.error_not_found);
    // Everybody has these two, by the same name.
    final custom = group.kind == GroupKind.custom;
    switch (ctx.method) {
      case "DELETE" when custom:
        await conn.execute(
          "DELETE FROM `PermissionGroups` WHERE `ID` = :id AND `User` = :user;",
          {"id": group.id, "user": me.toString()},
        );
      case "PATCH":
        if (ctx.body['name'] case final name?) {
          if (!custom) throw RequestError(ServerErrorCodes.error_bad_request);
          group.name = permissionGroupName(name);
        }
        await _change(conn, me, group, ctx.body);
        await savePermissionGroup(conn, me, group, 0);
      case "DELETE":
        throw RequestError(ServerErrorCodes.error_bad_request);
      default:
        throw RequestError(ServerErrorCodes.error_method_not_allowed);
    }
    // What friends may see could be less now.
    await dropNews(conn, News.front, about: me.toString());
    return group;
  });
  ctx.sendData(changed.toJson());
}

/// Takes over the rules in a request. Null takes one away, and what isn't in it
/// stays.
Future<void> _change(
  MySQLConnection conn,
  UUID me,
  PermissionGroup group,
  Map<String, dynamic> body,
) async {
  final res = await conn.execute(
    "SELECT `ID` FROM `Fields` WHERE `User` = :user AND `FieldType` >= 0;",
    {"user": me.toString()},
  );
  final fields = {for (final r in res.rows) dbString(r.colByName('ID'))};
  bool ofAlters(String p) =>
      Permission.ofAlters.contains(p) || fields.contains(p);
  void put(Rules rules, Map<String, bool?> changes) =>
      changes.forEach((p, value) {
        value == null ? rules.remove(p) : rules[p] = value;
      });

  put(
    group.all,
    readRules<bool?>(
      body['all'],
      (p) => Permission.ofSystem.contains(p) || ofAlters(p),
    ),
  );
  final alters = body['alters'] ?? const {};
  if (alters is! Map) throw RequestError(ServerErrorCodes.error_bad_request);
  await ownAlters(conn, me, [...alters.keys]);
  for (final MapEntry(key: alter, value: changes) in alters.entries) {
    if (changes == null) {
      group.alters.remove(alter);
      continue;
    }
    final rules = group.alters.putIfAbsent("$alter", () => {});
    put(rules, readRules<bool?>(changes, ofAlters));
    if (rules.isEmpty) group.alters.remove(alter);
  }
}

// ------------------------------------------------------------ what is shown

/// What [viewer] may see of [owner].
Future<Viewer> viewerOf(MySQLConnection conn, UUID owner, UUID viewer) async {
  final res = await conn.execute(
    "SELECT `Groups` FROM `Friends` WHERE `User` = :owner AND `Friend` = :viewer;",
    {"owner": owner.toString(), "viewer": viewer.toString()},
  );
  final row = res.rows.firstOrNull;
  return Viewer(
    ranked(
      await permissionGroups(conn, owner),
      row == null ? const [] : groupList(row.colByName('Groups')),
    ),
  );
}

/// How many alters [viewer] is told that there are, or null if they aren't.
int? countFor(Viewer viewer, Iterable<String> counted) =>
    viewer.may(Permission.count)
    ? counted.where((a) => !viewer.hides(a)).length
    : null;

Future<List<({String id, int size})>> _alterIDs(
  MySQLConnection conn,
  UUID owner,
) async {
  final res = await conn.execute(
    "SELECT `ID`, COALESCE(LENGTH(`Fields`), 0) AS `Size` FROM `Alters` "
    "WHERE `User` = :user ORDER BY `SortOrder`, `SubID`, `ID`;",
    {"user": owner.toString()},
  );
  return [
    for (final r in res.rows)
      (id: dbString(r.colByName('ID')), size: dbInt(r.colByName('Size'))),
  ];
}

/// For the public profile. Null if whoever asks may not know.
Future<int?> alterCountFor(
  MySQLConnectionPool pool,
  UUID owner,
  UUID viewer,
) async => await pool.withConnection<int?>(
  (conn) async => countFor(
    await viewerOf(conn, owner, viewer),
    await getCountedAlters(conn, owner),
  ),
);

/// GET /shared?user={name} or ?id={id}, &skip&count: the system of somebody, as
/// far as whoever asks may see it.
///
/// Nothing in the answer says what was left out, except that a name is missing.
/// With one's own ID and `groups`, it is what somebody with these would see.
Future<void> handleShared(RequestContext ctx) async {
  ctx.requireMethod("GET");
  final me = ctx.requireLogin().id;
  final id = ctx.query['id'];
  if (id != null && jsUUID(id) == null) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  final skip = (int.tryParse(ctx.query['skip'] ?? "") ?? 0).clamp(0, 1 << 30);
  final count = (int.tryParse(ctx.query['count'] ?? "") ?? 100).clamp(1, 500);

  final data = await ctx.pool.withConnection<Map<String, dynamic>>((
    conn,
  ) async {
    final owner = await _account(conn, name: ctx.query['user'], id: id);
    final Viewer viewer;
    if (owner.id == me) {
      final groups = await permissionGroups(conn, me);
      final chosen = [
        for (final g in (ctx.query['groups'] ?? "").split(","))
          if (g.isNotEmpty) g,
      ];
      viewer = Viewer(ranked(groups, _ownGroups(groups, chosen)));
    } else {
      viewer = await viewerOf(conn, owner.id, me);
    }
    return _shared(ctx, conn, owner, viewer, skip, count);
  });
  ctx.sendData(data);
}

Future<Map<String, dynamic>> _shared(
  RequestContext ctx,
  MySQLConnection conn,
  _Account owner,
  Viewer viewer,
  int skip,
  int count,
) async {
  final all = await _alterIDs(conn, owner.id);
  // Pages only count these, so that no gaps show.
  final visible = [
    for (final a in all)
      if (viewer.sees(a.id)) a,
  ];
  final page = <String>[];
  var size = 0;
  for (final a in visible.skip(skip).take(count)) {
    if (page.isNotEmpty && size + a.size > maxPageBytes) break;
    page.add(a.id);
    size += a.size;
  }

  // A field that isn't shown for anybody isn't mentioned.
  final fields = {
    for (final f in await getAllUserFields(ctx.pool, owner.id))
      if (Permission.ofField(f) case final permission?)
        if (visible.any((a) => viewer.may(permission, alter: a.id)))
          f.fieldID.toString(): (f, permission),
  };

  final rows = <String, Map<String, dynamic>>{};
  final fronts = <String, int>{};
  if (page.isNotEmpty) {
    final values = {for (final (i, a) in page.indexed) "a$i": a};
    final list = values.keys.map((k) => ":$k").join(", ");
    final res = await conn.execute(
      "SELECT * FROM `Alters` WHERE `ID` IN ($list);",
      values,
    );
    for (final r in res.rows.map((r) => r.assoc())) {
      rows[dbString(r['ID'])] = r;
    }
    final front = await conn.execute(
      "SELECT `AlterID`, `StartTime` FROM `Fronting` WHERE `User` = :user AND `EndTime` = 0;",
      {"user": owner.id.toString()},
    );
    for (final r in front.rows) {
      fronts[dbString(r.colByName('AlterID'))] = dbInt(
        r.colByName('StartTime'),
      );
    }
  }

  // Like the images of alters, with its full address.
  Map<String, dynamic>? background(Background? b) {
    if (b == null || b.type != BackgroundType.image) return b?.toJson();
    final url = imageUrl(ctx.state.cdnUrl, owner.id, b.image);
    return url == null ? null : b.withImage(url).toJson();
  }

  Map<String, dynamic> shown(ServerAlter alter) {
    final id = alter.id.toString();
    bool may(String p) => viewer.may(p, alter: id);
    String image(String permission, String reference) => may(permission)
        ? imageUrl(ctx.state.cdnUrl, alter.user, reference) ?? ""
        : "";
    return {
      "id": id,
      "user": alter.user.toString(),
      "name": may(Permission.name) ? alter.name : null,
      "avatar_url": image(Permission.avatar, alter.avatarUrl),
      "banner_url": image(Permission.banner, alter.bannerUrl),
      "background": may(Permission.background)
          ? background(alter.background)
          : null,
      "front": may(Permission.front) ? fronts[id] : null,
      "fields": [
        for (final f in alter.fields)
          if (fields[f.id.toString()] case (_, final permission)?)
            if (may(permission)) f.toJson(),
      ],
    };
  }

  return {
    "id": owner.id.toString(),
    "name": owner.name,
    "employee": owner.employee,
    "count": countFor(viewer, await getCountedAlters(conn, owner.id)),
    "background": viewer.may(Permission.appBackground)
        ? background(await getBackground(conn, owner.id))
        : null,
    "bio": viewer.may(Permission.bio) ? await getBio(conn, owner.id) : null,
    "fields": [for (final (f, _) in fields.values) f.encode()],
    "alters": [
      for (final a in page)
        if (rows[a] case final row?) shown(rowToServerAlter(row)),
    ],
    "next": skip + page.length < visible.length ? skip + page.length : null,
  };
}
