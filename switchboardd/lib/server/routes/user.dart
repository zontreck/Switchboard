import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/payloads.dart';
import 'package:switchboardd/server/context.dart';
import 'package:switchboardd/server/routes/alter.dart';
import 'package:switchboardd/server/routes/friends.dart';
import 'package:switchboardd/server/routes/organize.dart';
import 'package:switchboardd/users.dart';

/// - GET  /user             the logged in user's profile
/// - GET  /user/{username}  a user's public profile
///
/// Accounts are made with Atlantis.
Future<void> handleUser(RequestContext ctx) async {
  ctx.requireMethod("GET");
  final arg = ctx.pathArg;
  final user = arg == null
      ? await getServerUser(ctx.pool, ctx.requireLogin().id)
      : await getServerUserByName(ctx.pool, Uri.decodeComponent(arg));
  if (user == null) throw RequestError(ServerErrorCodes.error_no_such_user);
  if (user.accountLevel & USER_LEVEL_BANNED == USER_LEVEL_BANNED) {
    throw RequestError(ServerErrorCodes.error_account_banned);
  }
  final self = ctx.auth?.id == user.userID ? ctx.auth : null;
  // Only friends know how many alters there are, unless it was allowed.
  final count = self != null
      ? user.alterCount
      : ctx.auth == null
      ? null
      : await alterCountFor(ctx.pool, user.userID, ctx.auth!.id);

  final marked = await ctx.pool.execute(
    "SELECT `Employee` FROM `users` WHERE `ID` = :id;",
    {"id": user.userID.toString()},
  );
  // One's own also has what nobody else is told here.
  final (counted, background, bio) = self == null
      ? (null, null, null)
      : await ctx.pool.withConnection(
          (conn) async => (
            (await getCountedAlters(conn, user.userID)).length,
            await getBackground(conn, user.userID),
            await getBio(conn, user.userID),
          ),
        );

  ctx.sendJson(
    ServerUserResponse(
      user: self?.username ?? user.username,
      displayName: user.displayName,
      alterCount: count ?? 0,
      countedAlters: counted,
      background: background,
      bio: bio,
      accountLevel:
          user.accountLevel | (self?.isAdmin ?? false ? USER_LEVEL_ADMIN : 0),
      employee: marked.rows.any((r) => dbInt(r.colByName('Employee')) != 0),
      id: user.userID,
      // What people made fields for is nobody else's business. See /shared.
      fields: self == null
          ? const []
          : await getAllUserFields(ctx.pool, user.userID),
      Success: true,
      Path: ctx.path,
      Method: ctx.method,
      ID: ctx.rayID,
      Reason: "",
    ),
  );
}

/// PUT /background {background}: what is behind the app, or null for the usual.
Future<void> handleBackground(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  ctx.requireMethod("PUT");
  if (!ctx.body.containsKey('background')) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  await ctx.pool.execute(
    "UPDATE `users` SET `Background` = :background WHERE `ID` = :user;",
    {
      "background": backgroundColumn(ctx.body['background']),
      "user": auth.id.toString(),
    },
  );
  ctx.sendOk();
}

/// Reads a bio from a request, as the column has it. Null for none.
String? bioColumn(dynamic js) {
  if (js == null) return null;
  if (js is! String) throw RequestError(ServerErrorCodes.error_bad_request);
  final bio = js.trim();
  if (bio.length > maxBio) {
    throw RequestError(ServerErrorCodes.error_payload_too_large);
  }
  return bio.isEmpty ? null : bio;
}

/// PUT /bio {bio}: what somebody writes about their system, or null for nothing.
Future<void> handleBio(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  ctx.requireMethod("PUT");
  if (!ctx.body.containsKey('bio')) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  await ctx.pool.execute(
    "UPDATE `users` SET `Bio` = :bio WHERE `ID` = :user;",
    {"bio": bioColumn(ctx.body['bio']), "user": auth.id.toString()},
  );
  ctx.sendOk();
}

/// DELETE /wipe: deletes all of the logged in user's data, keeping the account.
/// The app deletes their images, which are on the CDN.
Future<void> handleWipe(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  ctx.requireMethod("DELETE");
  await wipeAccount(ctx.pool, auth.id);
  await touchFront(ctx.pool, auth.id, quiet: true);
  ctx.sendOk();
}

/// GET /fields: the logged in user's field definitions.
Future<void> handleFields(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  ctx.sendJson(
    ServerFieldsResponse(
      fields: await getAllUserFields(ctx.pool, auth.id),
      Success: true,
      Path: ctx.path,
      Method: ctx.method,
      ID: ctx.rayID,
      Reason: "",
    ),
  );
}

/// GET /alters[/{userID}]?skip&count, and PUT /alters/order {ids}
///
/// Only the logged in user's own alters may be listed (administrators may list
/// any account's).
Future<void> handleAlters(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  UUID userID = auth.id;
  final arg = ctx.pathArg;
  if (ctx.method == "PUT" && arg == "order") return _reorder(ctx, auth.id);
  ctx.requireMethod("GET");
  if (arg != null) {
    final requested = jsUUID(arg);
    if (requested == null)
      throw RequestError(ServerErrorCodes.error_bad_request);
    if (requested != auth.id && !auth.isAdmin) {
      throw RequestError(ServerErrorCodes.error_access_denied);
    }
    userID = requested;
  }

  int skip =
      jsInt(ctx.body["skip"]) ?? int.tryParse(ctx.query["skip"] ?? "") ?? 0;
  int count =
      jsInt(ctx.body["count"]) ?? int.tryParse(ctx.query["count"] ?? "") ?? 0;
  if (skip < 0) skip = 0;
  if (count < 0) count = 0;
  if (count > 500) count = 500;
  final chunking = count > 0;

  final alters = await getAlters(
    ctx.pool,
    userID,
    skip: skip,
    count: count,
    chunking: chunking,
  );
  final total = await getAlterCount(ctx.pool, userID);
  // A page can have fewer than asked for and not be the last.
  final done = !chunking || alters.isEmpty || skip + alters.length >= total;

  ctx.sendJson(
    ServerAltersResponse(
      alters: alters,
      alterCount: alters.length,
      totalAlters: total,
      done: done,
      Success: true,
      Path: ctx.path,
      Method: ctx.method,
      ID: ctx.rayID,
      Reason: "",
    ),
  );
}

/// Puts the listed alters first, in the order given. Any others follow as they
/// were, so an alter that was just added elsewhere isn't lost track of.
Future<void> _reorder(RequestContext ctx, UUID user) async {
  await ctx.pool.transactional((conn) async {
    final listed = await ownAlters(conn, user, ctx.body['ids']);
    final res = await conn.execute(
      "SELECT `ID` FROM `Alters` WHERE `User` = :user ORDER BY `SortOrder`, `SubID`, `ID` FOR UPDATE;",
      {"user": user.toString()},
    );
    final order = <String>{
      ...listed,
      for (final r in res.rows) dbString(r.colByName('ID')),
    };
    for (final (i, id) in order.indexed) {
      await conn.execute(
        "UPDATE `Alters` SET `SortOrder` = :order WHERE `ID` = :id AND `User` = :user;",
        {"order": i, "id": id, "user": user.toString()},
      );
    }
  });
  ctx.sendOk();
}
