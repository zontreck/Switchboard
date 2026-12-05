import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/funcs.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/payloads.dart';
import 'package:switchboardd/server/context.dart';
import 'package:switchboardd/users.dart';

final RegExp _validUsername = RegExp(r'^[A-Za-z0-9_.\-]{3,64}$');

/// /user and /user/{username}
///
/// - GET  /user             the logged in user's profile
/// - GET  /user/{username}  a user's public profile
/// - PUT  /user/{username}  {auth}  register a new account
Future<void> handleUser(RequestContext ctx) async {
  String? username = ctx.pathArg == null
      ? null
      : Uri.decodeComponent(ctx.pathArg!);

  switch (ctx.method) {
    case "PUT":
      return _register(ctx, username);
    case "GET":
      {
        if (username == null || username.isEmpty) {
          username = ctx.requireLogin().username;
        }
        final user = await getServerUserByName(ctx.pool, username);
        if (user == null) throw RequestError(ServerErrorCodes.error_no_such_user);
        if (user.accountLevel & USER_LEVEL_BANNED == USER_LEVEL_BANNED) {
          throw RequestError(ServerErrorCodes.error_account_banned);
        }

        final isSelf = ctx.auth?.id == user.userID;
        final rootFolder = isSelf
            ? await getRootFolderID(ctx.pool, user.userID)
            : null;

        ctx.sendJson(
          ServerUserResponse(
            user: user.username,
            displayName: user.displayName,
            alterCount: await getTrackedAlterCount(ctx.pool, user.userID),
            accountLevel: user.accountLevel,
            id: user.userID,
            rootFolder: rootFolder ?? UUID.ZERO,
            fields: await getAllUserFields(ctx.pool, user.userID),
            Success: true,
            Path: ctx.path,
            Method: ctx.method,
            ID: ctx.rayID,
            Reason: "",
          ),
        );
        return;
      }
    default:
      throw RequestError(ServerErrorCodes.error_method_not_allowed);
  }
}

Future<void> _register(RequestContext ctx, String? username) async {
  if (username == null || username.isEmpty) {
    throw RequestError(ServerErrorCodes.error_user_creation_noname);
  }
  if (!_validUsername.hasMatch(username)) {
    throw RequestError(ServerErrorCodes.error_invalid_username);
  }
  final hashedPassword = jsString(ctx.body['auth']);
  if (hashedPassword == null ||
      hashedPassword.isEmpty ||
      hashedPassword.length > 255) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  if (await usernameExists(ctx.pool, username)) {
    throw RequestError(ServerErrorCodes.error_user_exists);
  }

  final salt = ServerSecurityHelpers.makePasswordSalt();
  final hash = ServerSecurityHelpers.makePasswordHash(hashedPassword, salt);
  final userID = UUID.v4();
  final rootFolderID = UUID.v4();

  try {
    await insertNewUser(ctx.pool, username, userID, hash, salt);
  } catch (_) {
    // Lost a race with another registration for the same name (UNIQUE key).
    throw RequestError(ServerErrorCodes.error_user_exists);
  }
  await sanityCheckUserFields(ctx.pool, userID);
  final now = TimeUtils.getUnixTimestamp();
  await createNewFolder(ctx.pool, userID, rootFolderID, "root", null, now, now);

  ctx.sendJson(
    ServerUserResponse(
      user: username,
      displayName: username,
      alterCount: 0,
      accountLevel: await getUserAccountLevel(ctx.pool, userID),
      id: userID,
      rootFolder: rootFolderID,
      fields: await getAllUserFields(ctx.pool, userID),
      Success: true,
      Path: ctx.path,
      Method: ctx.method,
      ID: ctx.rayID,
      Reason: "",
    ),
  );
}

/// ANY /wipe — deletes all of the logged in user's data, keeping the account.
Future<void> handleWipe(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  await wipeAccount(ctx.pool, auth.id);
  ctx.sendOk();
}

/// ANY /fields — the logged in user's field definitions.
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

/// ANY /alters[/{userID}]  query or body: skip, count
///
/// Only the logged in user's own alters may be listed (administrators may list
/// any account's).
Future<void> handleAlters(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  UUID userID = auth.id;
  final arg = ctx.pathArg;
  if (arg != null) {
    final requested = jsUUID(arg);
    if (requested == null) throw RequestError(ServerErrorCodes.error_bad_request);
    if (requested != auth.id &&
        !RequestContext.isAdminLevel(
          await getUserAccountLevel(ctx.pool, auth.id),
        )) {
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
  final done = !chunking || skip + alters.length >= total || count > alters.length;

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
