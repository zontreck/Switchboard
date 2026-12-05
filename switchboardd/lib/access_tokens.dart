import 'package:libac_dart/utils/Hashing.dart';
import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/payloads.dart';

/// Server-side helpers for the `AccessTokens` table.
///
/// Every token this server signs is registered here under its JWT `jti`. A
/// request is only authenticated when the token's signature is valid AND its
/// row exists, belongs to the same user, matches the token's hash, has not
/// expired, and has not been revoked.

/// Maximum length kept for a token's user-visible label.
const int ACCESS_TOKEN_LABEL_MAX = 255;

/// How often (seconds) a token's LastUsed column is refreshed, to avoid a write on every request.
const int ACCESS_TOKEN_TOUCH_INTERVAL = 60;

/// SHA-256 of the signed token. The raw token is never stored.
String hashAccessToken(String token) => Hashing.sha256Hash(token);

String _clampLabel(String label) {
  final trimmed = label.trim();
  return trimmed.length > ACCESS_TOKEN_LABEL_MAX
      ? trimmed.substring(0, ACCESS_TOKEN_LABEL_MAX)
      : trimmed;
}

ServerAccessToken _rowToToken(Map<String, dynamic> row) {
  return ServerAccessToken(
    id: dbUUID(row['ID']),
    user: dbUUID(row['User']),
    username: dbString(row['UserName']),
    scope: dbInt(row['Scope']),
    flags: dbInt(row['Flags']),
    issuedAt: dbInt(row['IssuedAt']),
    expires: dbInt(row['Expires']),
    lastUsed: dbInt(row['LastUsed']),
    label: dbString(row['Label']),
    revoked: dbBool(row['Revoked']),
    revokedAt: dbInt(row['RevokedAt']),
  );
}

const String _selectTokens =
    "SELECT t.`ID`, t.`User`, u.`UserName`, t.`Scope`, t.`Flags`, t.`IssuedAt`, t.`Expires`, t.`LastUsed`, t.`Label`, t.`Revoked`, t.`RevokedAt` "
    "FROM `AccessTokens` t LEFT JOIN `users` u ON u.`ID` = t.`User`";

/// Registers a freshly signed token so it can be validated, listed and revoked.
Future<void> registerAccessToken(
  MySQLConnectionPool pool, {
  required UUID tokenID,
  required UUID user,
  required String token,
  required int scope,
  required int flags,
  required int expiration,
  String label = "",
}) async {
  final now = TimeUtils.getUnixTimestamp();
  await pool.execute(
    "INSERT INTO `AccessTokens` (`User`, `ID`, `TokenHash`, `Scope`, `Flags`, `IssuedAt`, `Expires`, `LastUsed`, `Label`, `Revoked`, `RevokedAt`) "
    "VALUES (:user, :id, :hash, :scope, :flags, :issued, :exp, :used, :label, 0, 0);",
    {
      "user": user.toString(),
      "id": tokenID.toString(),
      "hash": hashAccessToken(token),
      "scope": scope,
      "flags": flags,
      "issued": now,
      "exp": expiration,
      "used": now,
      "label": _clampLabel(label),
    },
  );
}

/// Fetches a single token's public record, or null if it does not exist.
Future<ServerAccessToken?> getAccessToken(
  MySQLConnectionPool pool,
  UUID tokenID,
) async {
  final res = await pool.execute("$_selectTokens WHERE t.`ID` = :id LIMIT 1;", {
    "id": tokenID.toString(),
  });
  if (res.rows.isEmpty) return null;
  return _rowToToken(res.rows.first.assoc());
}

/// Lists every token issued to [user], newest first.
///
/// Expired tokens are omitted unless [includeExpired] is set; revoked tokens
/// are included unless [includeRevoked] is false, so the app can show them.
Future<List<ServerAccessToken>> listAccessTokensForUser(
  MySQLConnectionPool pool,
  UUID user, {
  bool includeRevoked = true,
  bool includeExpired = false,
}) async {
  final now = TimeUtils.getUnixTimestamp();
  final res = await pool.execute(
    "$_selectTokens WHERE t.`User` = :user"
    "${includeRevoked ? "" : " AND t.`Revoked` = 0"}"
    "${includeExpired ? "" : " AND t.`Expires` > :now"}"
    " ORDER BY t.`IssuedAt` DESC;",
    {"user": user.toString(), if (!includeExpired) "now": now},
  );
  return res.rows.map((r) => _rowToToken(r.assoc())).toList();
}

/// Lists tokens across all accounts, newest first. Intended for administrative
/// tooling and revocation processing.
Future<List<ServerAccessToken>> listAllAccessTokens(
  MySQLConnectionPool pool, {
  bool includeRevoked = true,
  bool includeExpired = false,
  int skip = 0,
  int count = 100,
}) async {
  final now = TimeUtils.getUnixTimestamp();
  final where = <String>[
    if (!includeRevoked) "t.`Revoked` = 0",
    if (!includeExpired) "t.`Expires` > :now",
  ];
  final res = await pool.execute(
    "$_selectTokens"
    "${where.isEmpty ? "" : " WHERE ${where.join(" AND ")}"}"
    " ORDER BY t.`IssuedAt` DESC LIMIT :count OFFSET :skip;",
    {
      if (!includeExpired) "now": now,
      "count": count.clamp(1, 500),
      "skip": skip < 0 ? 0 : skip,
    },
  );
  return res.rows.map((r) => _rowToToken(r.assoc())).toList();
}

/// Lists revoked tokens that have not yet expired. These are the tokens that
/// must still be actively refused, e.g. for building a deny-list.
Future<List<ServerAccessToken>> listRevokedAccessTokens(
  MySQLConnectionPool pool,
) async {
  final res = await pool.execute(
    "$_selectTokens WHERE t.`Revoked` = 1 AND t.`Expires` > :now ORDER BY t.`RevokedAt` DESC;",
    {"now": TimeUtils.getUnixTimestamp()},
  );
  return res.rows.map((r) => _rowToToken(r.assoc())).toList();
}

/// Returns true if the token is revoked, OR if it is unknown to the server.
///
/// Unknown tokens are treated as revoked so that a missing row can never be
/// mistaken for a valid session.
Future<bool> isAccessTokenRevoked(
  MySQLConnectionPool pool,
  UUID tokenID,
) async {
  final res = await pool.execute(
    "SELECT `Revoked` FROM `AccessTokens` WHERE `ID` = :id LIMIT 1;",
    {"id": tokenID.toString()},
  );
  if (res.rows.isEmpty) return true;
  return dbBool(res.rows.first.colByName("Revoked"));
}

/// Full validation of a presented token against its stored record.
///
/// Returns the record when the token is usable; null otherwise. Also refreshes
/// the token's LastUsed time (at most once per [ACCESS_TOKEN_TOUCH_INTERVAL]).
Future<ServerAccessToken?> validateAccessToken(
  MySQLConnectionPool pool, {
  required UUID tokenID,
  required UUID user,
  required String rawToken,
}) async {
  final res = await pool.execute(
    "SELECT `User`, `TokenHash`, `Expires`, `Revoked`, `LastUsed` FROM `AccessTokens` WHERE `ID` = :id LIMIT 1;",
    {"id": tokenID.toString()},
  );
  if (res.rows.isEmpty) return null;
  final row = res.rows.first.assoc();
  final now = TimeUtils.getUnixTimestamp();

  if (dbBool(row['Revoked'])) return null;
  if (dbInt(row['Expires']) <= now) return null;
  if (dbUUID(row['User']) != user) return null;
  if (!_constantTimeEquals(dbString(row['TokenHash']), hashAccessToken(rawToken))) {
    return null;
  }

  if (now - dbInt(row['LastUsed']) >= ACCESS_TOKEN_TOUCH_INTERVAL) {
    await pool.execute(
      "UPDATE `AccessTokens` SET `LastUsed` = :now WHERE `ID` = :id;",
      {"now": now, "id": tokenID.toString()},
    );
  }

  return getAccessToken(pool, tokenID);
}

/// Revokes one token. When [owner] is given, the token is only revoked if it
/// belongs to that user. Returns true if a token was revoked by this call.
Future<bool> revokeAccessToken(
  MySQLConnectionPool pool,
  UUID tokenID, {
  UUID? owner,
}) async {
  final res = await pool.execute(
    "UPDATE `AccessTokens` SET `Revoked` = 1, `RevokedAt` = :now "
    "WHERE `ID` = :id AND `Revoked` = 0${owner == null ? "" : " AND `User` = :user"};",
    {
      "now": TimeUtils.getUnixTimestamp(),
      "id": tokenID.toString(),
      if (owner != null) "user": owner.toString(),
    },
  );
  return res.affectedRows > BigInt.zero;
}

/// Revokes every token belonging to [user], optionally sparing [except]
/// (normally the token making the request). Returns how many were revoked.
Future<int> revokeAllAccessTokensForUser(
  MySQLConnectionPool pool,
  UUID user, {
  UUID? except,
}) async {
  final res = await pool.execute(
    "UPDATE `AccessTokens` SET `Revoked` = 1, `RevokedAt` = :now "
    "WHERE `User` = :user AND `Revoked` = 0${except == null ? "" : " AND `ID` != :except"};",
    {
      "now": TimeUtils.getUnixTimestamp(),
      "user": user.toString(),
      if (except != null) "except": except.toString(),
    },
  );
  return res.affectedRows.toInt();
}

/// Sets the user-visible label of a token the user owns. Returns true on success.
Future<bool> labelAccessToken(
  MySQLConnectionPool pool,
  UUID tokenID,
  UUID owner,
  String label,
) async {
  final res = await pool.execute(
    "UPDATE `AccessTokens` SET `Label` = :label WHERE `ID` = :id AND `User` = :user;",
    {
      "label": _clampLabel(label),
      "id": tokenID.toString(),
      "user": owner.toString(),
    },
  );
  return res.affectedRows > BigInt.zero;
}

/// Deletes tokens that have expired. Revoked tokens are kept until they expire
/// so they still show in the token list. Returns the number of rows removed.
Future<int> pruneExpiredAccessTokens(MySQLConnectionPool pool) async {
  final res = await pool.execute(
    "DELETE FROM `AccessTokens` WHERE `Expires` <= :now;",
    {"now": TimeUtils.getUnixTimestamp()},
  );
  return res.affectedRows.toInt();
}

bool _constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}
