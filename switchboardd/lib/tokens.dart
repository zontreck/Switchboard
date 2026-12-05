import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboardd/users.dart';

/// The issuer value placed in, and required of, every token this server signs.
const String TOKEN_ISSUER = "https://systemswitchboard.com";

class TokenScopeHelper {
  static Duration getDurationForScope(int scope) {
    switch (scope) {
      case TOKEN_SCOPE_LOGIN:
        {
          return Duration(days: 7);
        }
      default:
        {
          return Duration(seconds: 1); // No scope gets immediate expiration
        }
    }
  }
}

class ServerAuthToken {
  String username;
  UUID id;
  int level;
  int scope;
  int flags;

  /// The unique ID of this token, stored as the JWT `jti` claim.
  ///
  /// This is the primary key of the token's row in the `AccessTokens` table,
  /// and is what is used to look up whether a token has been revoked.
  UUID tokenID;

  ServerAuthToken({
    required this.username,
    required this.level,
    required this.id,
    required this.scope,
    required this.flags,
    UUID? tokenID,
  }) : tokenID = tokenID ?? UUID.v4() {
    if (level & USER_LEVEL_APP_STORE == USER_LEVEL_APP_STORE ||
        level & USER_LEVEL_TESTER == USER_LEVEL_TESTER) {
      flags |= TOKEN_FLAGS_RESTRICTED; // Ensure that the login session is appropriately restricted at the token level.
    }
  }

  /// Produces a copy of this token with a freshly generated token ID.
  ///
  /// Used when rotating a token on refresh: the replacement carries the same
  /// identity, scope and flags, but is tracked (and revocable) separately.
  ServerAuthToken rotate() {
    return ServerAuthToken(
      username: username,
      level: level,
      id: id,
      scope: scope,
      flags: flags,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      "username": username,
      "level": level,
      "type": getTokenType(),
      "id": id.toString(),
      "scope": scope,
      "flags": flags,
    };
  }

  void decode(Map<String, dynamic> js) {
    username = js['username'];
    level = js['level'] as int;
    id = UUID.parse(js['id']);
    scope = js['scope'];
    flags = js['flags'];
  }

  String getTokenType() {
    return "Switchboard Login Token";
  }

  JWT encodeJWT() {
    return JWT(
      toJson(),
      issuer: TOKEN_ISSUER,
      subject: getTokenType(),
      jwtId: tokenID.toString(),
    );
  }

  String signJWT(
    JWT jwt,
    String rsaKey, {
    Duration expiration = const Duration(days: 1),
  }) {
    return jwt.sign(
      RSAPrivateKey(rsaKey),
      algorithm: JWTAlgorithm.RS256,
      expiresIn: expiration,
    );
  }

  ServerAuthToken.fromJs(Map<String, dynamic> js)
    : username = "",
      level = 0,
      id = UUID.ZERO,
      scope = 0,
      flags = 0,
      tokenID = UUID.ZERO {
    decode(js);
  }

  /// Performs verification of the authentication token's signature, issuer and expiry.
  ///
  /// This does NOT check whether the token has been revoked: that requires a
  /// database lookup, see `validateAccessToken` in `access_tokens.dart`.
  ///
  /// On Success, returns a authentication token, but on failure, returns null.
  /// Tokens without a `jti` claim (issued before token tracking existed) are rejected,
  /// because they cannot be revoked.
  static ServerAuthToken? performVerification(
    String authToken,
    RSAPublicKey publicKey,
    Function() onExpired,
  ) {
    try {
      JWT token = JWT.verify(authToken, publicKey, issuer: TOKEN_ISSUER);
      if (token.payload is! Map<String, dynamic>) return null;
      final jti = token.jwtId;
      if (jti == null || !UUID.validate(jti)) return null;

      final parsed = ServerAuthToken.fromJs(
        token.payload as Map<String, dynamic>,
      );
      parsed.tokenID = UUID.parse(jti);
      return parsed;
    } on JWTExpiredException {
      // The token has expired
      onExpired();
      return null;
    } on JWTException {
      return null;
    } catch (_) {
      // Malformed payload (missing/mistyped claims).
      return null;
    }
  }
}

/// No token scope, no privileges.
const int TOKEN_SCOPE_NONE = 0;

/// Token is to be used for account login, and all user-actions that come with it.
const int TOKEN_SCOPE_LOGIN = 1;

/// No flags. This is common for account logins.
const int TOKEN_FLAGS_NONE = 0;

/// A special token flag that should be issued if the user account level includes a restriction like App Store or Tester, which would prevent changing the password.
const int TOKEN_FLAGS_RESTRICTED = 1;
