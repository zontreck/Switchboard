import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:switchboardd/access_tokens.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/funcs.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/payloads.dart';
import 'package:switchboardd/server/context.dart';
import 'package:switchboardd/tokens.dart';
import 'package:switchboardd/users.dart';

/// Signs a token for [token] and registers it, returning the signed JWT.
Future<String> issueToken(
  RequestContext ctx,
  ServerAuthToken token, {
  String label = "",
}) async {
  final expiry = TokenScopeHelper.getDurationForScope(token.scope);
  final signed = token.signJWT(
    token.encodeJWT(),
    ctx.state.privateKey,
    expiration: expiry,
  );
  await registerAccessToken(
    ctx.pool,
    tokenID: token.tokenID,
    user: token.id,
    token: signed,
    scope: token.scope,
    flags: token.flags,
    expiration: TimeUtils.getUnixTimestamp() + expiry.inSeconds,
    label: label,
  );
  return signed;
}

/// A default label for a new session: the client's `label`, else its User-Agent.
String _sessionLabel(RequestContext ctx) {
  return jsString(ctx.body['label']) ??
      ctx.request.headers.value("user-agent") ??
      "";
}

/// POST /auth/login  {username, auth, label?}
Future<void> handleLogin(RequestContext ctx) async {
  final username = jsString(ctx.body['username']);
  final hashedPwd = jsString(ctx.body['auth']);
  if (username == null || hashedPwd == null) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }

  final user = await getServerUserByName(ctx.pool, username);
  if (user == null) {
    throw RequestError(ServerErrorCodes.error_no_such_user);
  }
  if (!user.authenticate(hashedPwd)) {
    throw RequestError(ServerErrorCodes.error_authentication_failed);
  }
  if (user.accountLevel & USER_LEVEL_BANNED == USER_LEVEL_BANNED) {
    throw RequestError(ServerErrorCodes.error_account_banned);
  }

  final token = ServerAuthToken(
    username: user.username,
    level: user.accountLevel,
    id: user.userID,
    scope: TOKEN_SCOPE_LOGIN,
    flags: TOKEN_FLAGS_NONE,
  );
  final jwt = await issueToken(ctx, token, label: _sessionLabel(ctx));

  ctx.request.response.headers.add("Authentication", jwt);
  ctx.sendJson(
    ServerAuthenticationResponse(
      username: user.username,
      token: jwt,
      Success: true,
      Path: ctx.path,
      Method: ctx.method,
      ID: ctx.rayID,
      Reason: "",
    ),
  );
}

/// ANY /auth/check
Future<void> handleAuthCheck(RequestContext ctx) async {
  if (!ctx.loggedIn) throw RequestError(ServerErrorCodes.error_auth_check);
  ctx.sendOk();
}

/// POST /auth/password {auth}
///
/// Changing the password revokes every other session of the account.
Future<void> handlePassword(RequestContext ctx) async {
  final auth = ctx.requireUnrestricted();
  final hashedPassword = jsString(ctx.body["auth"]);
  if (hashedPassword == null || hashedPassword.isEmpty) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }

  final salt = ServerSecurityHelpers.makePasswordSalt();
  final hash = ServerSecurityHelpers.makePasswordHash(hashedPassword, salt);
  await updateUserPassword(ctx.pool, auth.id, hash, salt);
  await revokeAllAccessTokensForUser(ctx.pool, auth.id, except: auth.tokenID);

  ctx.sendOk();
}

/// ANY /auth/refresh
///
/// Issues a replacement token and revokes the presented one (rotation).
Future<void> handleRefresh(RequestContext ctx) async {
  final auth = ctx.auth;
  if (auth == null) throw RequestError(ServerErrorCodes.error_refresh_failure);

  // Re-read the account so level changes and bans take effect on refresh.
  final user = await getServerUser(ctx.pool, auth.id);
  if (user == null) throw RequestError(ServerErrorCodes.error_refresh_failure);
  if (user.accountLevel & USER_LEVEL_BANNED == USER_LEVEL_BANNED) {
    await revokeAllAccessTokensForUser(ctx.pool, auth.id);
    throw RequestError(ServerErrorCodes.error_account_banned);
  }

  final previous = await getAccessToken(ctx.pool, auth.tokenID);
  final next = ServerAuthToken(
    username: user.username,
    level: user.accountLevel,
    id: user.userID,
    scope: auth.scope,
    flags: auth.flags,
  );
  final jwt = await issueToken(ctx, next, label: previous?.label ?? "");
  await revokeAccessToken(ctx.pool, auth.tokenID);

  ctx.sendJson(
    ServerAuthenticationResponse(
      username: user.username,
      token: jwt,
      Success: true,
      Path: ctx.path,
      Method: ctx.method,
      ID: ctx.rayID,
      Reason: "",
    ),
  );
}

/// ANY /auth/logout — revokes the presented token.
Future<void> handleLogout(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  await revokeAccessToken(ctx.pool, auth.tokenID, owner: auth.id);
  ctx.sendOk();
}

bool _flag(String? v, bool fallback) {
  if (v == null) return fallback;
  return v == "1" || v.toLowerCase() == "true";
}

/// /auth/tokens and /auth/tokens/{id}
///
/// - GET    /auth/tokens                    list own tokens
///   query: revoked=true|false (default true), expired=true|false (default false)
/// - GET    /auth/tokens?all=true           [admin] list all tokens; skip, count
/// - GET    /auth/tokens?user={uuid}        [admin] list one account's tokens
/// - GET    /auth/tokens/{id}               get one own token (admins: any)
/// - DELETE /auth/tokens/{id}               revoke one own token (admins: any)
/// - DELETE /auth/tokens                    revoke all own tokens except the current one;
///   query keepCurrent=false to revoke the current token too
/// - PATCH  /auth/tokens/{id} {label}       rename one own token
Future<void> handleTokens(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  // segments: ["auth", "tokens", id?]
  final idArg = ctx.segments.length > 2 ? ctx.segments[2] : null;
  final tokenID = idArg == null ? null : jsUUID(idArg);
  if (idArg != null && tokenID == null) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }

  Future<bool> isAdmin() async =>
      RequestContext.isAdminLevel(await getUserAccountLevel(ctx.pool, auth.id));

  void reply(List<ServerAccessToken> tokens) {
    for (final t in tokens) {
      t.current = t.id == auth.tokenID;
    }
    ctx.sendJson(
      ServerAccessTokensResponse(
        tokens: tokens,
        Success: true,
        Path: ctx.path,
        Method: ctx.method,
        ID: ctx.rayID,
        Reason: "",
      ),
    );
  }

  /// Loads a token the caller may manage, or throws.
  Future<ServerAccessToken> loadManaged(bool allowAdmin) async {
    final token = await getAccessToken(ctx.pool, tokenID!);
    if (token == null) throw RequestError(ServerErrorCodes.error_no_such_token);
    if (token.user != auth.id && !(allowAdmin && await isAdmin())) {
      // Do not reveal that another account's token exists.
      throw RequestError(ServerErrorCodes.error_no_such_token);
    }
    return token;
  }

  switch (ctx.method) {
    case "GET":
      {
        final includeRevoked = _flag(ctx.query['revoked'], true);
        final includeExpired = _flag(ctx.query['expired'], false);

        if (tokenID != null) {
          reply([await loadManaged(true)]);
          return;
        }

        final otherUser = ctx.query['user'];
        final wantAll = _flag(ctx.query['all'], false);
        if (wantAll || (otherUser != null && otherUser != auth.id.toString())) {
          if (!await isAdmin()) {
            throw RequestError(ServerErrorCodes.error_insufficient_privileges);
          }
          if (wantAll) {
            reply(
              await listAllAccessTokens(
                ctx.pool,
                includeRevoked: includeRevoked,
                includeExpired: includeExpired,
                skip: int.tryParse(ctx.query['skip'] ?? "") ?? 0,
                count: int.tryParse(ctx.query['count'] ?? "") ?? 100,
              ),
            );
            return;
          }
          final uid = jsUUID(otherUser);
          if (uid == null) throw RequestError(ServerErrorCodes.error_bad_request);
          reply(
            await listAccessTokensForUser(
              ctx.pool,
              uid,
              includeRevoked: includeRevoked,
              includeExpired: includeExpired,
            ),
          );
          return;
        }

        reply(
          await listAccessTokensForUser(
            ctx.pool,
            auth.id,
            includeRevoked: includeRevoked,
            includeExpired: includeExpired,
          ),
        );
        return;
      }
    case "DELETE":
      {
        if (tokenID != null) {
          final token = await loadManaged(true);
          await revokeAccessToken(ctx.pool, token.id);
          ctx.sendOk();
          return;
        }
        final keepCurrent = _flag(ctx.query['keepCurrent'], true);
        final count = await revokeAllAccessTokensForUser(
          ctx.pool,
          auth.id,
          except: keepCurrent ? auth.tokenID : null,
        );
        ctx.sendData({"revoked": count});
        return;
      }
    case "PATCH":
      {
        if (tokenID == null) throw RequestError(ServerErrorCodes.error_bad_request);
        final label = jsString(ctx.body['label']);
        if (label == null) throw RequestError(ServerErrorCodes.error_bad_request);
        await loadManaged(false);
        await labelAccessToken(ctx.pool, tokenID, auth.id, label);
        reply([(await getAccessToken(ctx.pool, tokenID))!]);
        return;
      }
    default:
      throw RequestError(ServerErrorCodes.error_method_not_allowed);
  }
}
