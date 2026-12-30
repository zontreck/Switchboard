import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:synchronized/synchronized.dart';

/// Where accounts are. Not a setting, as people type their password here.
const String ATLANTIS_URL = String.fromEnvironment(
  "ATLANTIS_URL",
  defaultValue: "https://atlantis.zontreck.com",
);

/// Where images are: Atlantis' sub-CDN for Switchboard.
const String CDN_URL = String.fromEnvironment(
  "CDN_URL",
  defaultValue: "https://cdn.systemswitchboard.com",
);

/// What Switchboard is called in Atlantis.
const String ATLANTIS_PRODUCT = "switchboard";

/// Pages of Atlantis to manage the account on, in a browser.
class AtlantisPages {
  static const String account = "$ATLANTIS_URL/account";
  static const String password = "$ATLANTIS_URL/account/password";
  static const String twoFactor = "$ATLANTIS_URL/account/two-factor";
  static const String delete = "$ATLANTIS_URL/account/delete";
}

/// Atlantis, or its CDN, said no. [message] is for people.
class AtlantisException implements Exception {
  final String code;
  final String message;
  final int status;
  AtlantisException(this.code, this.message, [this.status = 0]);

  bool get needsCode => code == "second_factor_required";

  /// Nobody could be asked: not the person's fault, and worth trying again.
  bool get isOffline => code == "offline";

  @override
  String toString() => message;
}

/// Keeps the refresh token between runs of the app.
abstract class SessionStore {
  Future<String?> read();
  Future<void> write(String? refreshToken);
}

/// In the keychain, or what the system has instead.
class SecureSessionStore implements SessionStore {
  static const _key = "atlantis_session";
  final _storage = const FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  @override
  Future<String?> read() async {
    try {
      final token = await _storage.read(key: _key);
      return token == null || token.isEmpty ? null : token;
    } catch (_) {
      // Unreadable, such as after restoring a backup: sign in again.
      return null;
    }
  }

  @override
  Future<void> write(String? refreshToken) async {
    if (refreshToken != null) {
      return _storage.write(key: _key, value: refreshToken);
    }
    try {
      await _storage.delete(key: _key);
    } catch (_) {
      // On a Mac, only the build that made it may delete it, such as one that
      // was signed in another way. Any may empty it.
      await _storage.write(key: _key, value: "");
    }
  }
}

/// A token somebody made for a script or a bot. The secret is only there right
/// after making it.
class PersonalToken {
  final String id;
  final String name;
  final String access;
  final DateTime? createdAt;
  final DateTime? lastUsedAt;
  final DateTime? expiresAt;

  PersonalToken.fromJson(Map<String, dynamic> js)
    : id = js['id'] as String,
      name = js['name'] as String? ?? "",
      access = js['access'] as String? ?? "read",
      createdAt = _date(js['created_at']),
      lastUsedAt = _date(js['last_used_at']),
      expiresAt = _date(js['expires_at']);

  static DateTime? _date(dynamic v) =>
      v is String ? DateTime.tryParse(v)?.toLocal() : null;
}

/// Who is signed in, and the tokens for it.
///
/// The access token lasts 15 minutes, and is renewed as needed. The refresh
/// token works once: whoever renews saves the new one before anything else.
class Atlantis {
  static Atlantis A = Atlantis();

  final Dio _dio;
  final SessionStore _store;
  final DateTime Function() _now;
  final Lock _renewing = Lock();

  String? _access;
  DateTime? _accessUntil;
  String? _refresh;

  /// Counts sign-ins and sign-outs, to know if an answer is about somebody else.
  int _session = 0;

  /// Whether they work for Astara Studios, as administrators of Atlantis mark
  /// it. False until [checkAccount] found out.
  final employee = ValueNotifier(false);
  bool get isEmployee => employee.value;

  /// The address of their profile picture, which is another one after every
  /// change. Null if they have none, or until [checkAccount] found out.
  final picture = ValueNotifier<String?>(null);

  /// Called when the session ended without the person asking for it.
  void Function() onSignedOut = () {};

  Atlantis({Dio? dio, SessionStore? store, DateTime Function()? now})
    : _dio = dio ?? Dio(),
      _store = store ?? SecureSessionStore(),
      _now = now ?? DateTime.now;

  bool get signedIn => _refresh != null;

  /// Picks up the session of last time. False if there is none.
  Future<bool> restore() async {
    _refresh ??= await _store.read();
    return signedIn;
  }

  /// Throws an [AtlantisException] that [AtlantisException.needsCode] if the
  /// account has two-factor codes.
  Future<void> signIn(String username, String password, {String? code}) async {
    await _take(
      await call(
        "POST",
        "/auth/login",
        body: {
          "username": username.trim(),
          "password": password,
          if (code != null && code.trim().isNotEmpty) "code": code.trim(),
        },
      ),
    );
    _session++;
    employee.value = false;
    picture.value = null;
  }

  /// Asks for [isEmployee] and [picture]. If nobody can be asked, they stay as
  /// they were known.
  Future<void> checkAccount() async {
    final session = _session;
    try {
      final js = await _signedIn("GET", "/auth/me");
      if (session != _session) return;
      _know(js['account']);
    } on AtlantisException catch (e) {
      print("More about the account isn't known: $e");
    }
  }

  void _know(Object? account) {
    if (account is! Map) return;
    employee.value = account['employee'] == true;
    picture.value = switch (account['picture']) {
      final String path => "$ATLANTIS_URL$path",
      _ => null,
    };
  }

  /// Where the profile picture of any account is. It answers that there is none
  /// if they have none.
  static String pictureOf(String account) =>
      "$ATLANTIS_URL/auth/accounts/$account/picture";

  /// Everybody can see it, also in other apps. Null takes it away.
  Future<void> setPicture(Uint8List? png) async {
    final session = _session;
    final js = await _signedIn(
      png == null ? "DELETE" : "PUT",
      "/auth/me/picture",
      body: png,
      contentType: png == null ? null : "image/png",
    );
    if (session == _session) _know(js['account']);
  }

  Future<void> register(String username, String email, String password) => call(
    "POST",
    "/auth/register",
    body: {
      "username": username.trim(),
      "email": email.trim(),
      "password": password,
    },
  );

  /// Forgets the session here. Atlantis is told too, but nobody has to wait for
  /// that, or have a connection.
  Future<void> signOut() async {
    final token = _refresh;
    await _forget();
    if (token != null) unawaited(_revoke(token));
  }

  Future<void> _revoke(String token) async {
    try {
      await call("POST", "/auth/logout", body: {"refresh_token": token});
    } catch (_) {
      // It is forgotten here, which is what matters to the person.
    }
  }

  /// A token that is good for now. [not] is one that was just refused.
  ///
  /// Null if nobody is signed in any more. Throws if Atlantis can't be reached,
  /// which doesn't end the session.
  Future<String?> accessToken({String? not}) =>
      _renewing.synchronized(() async {
        final until = _accessUntil;
        if (_access != null &&
            _access != not &&
            until != null &&
            until.isAfter(_now().add(const Duration(seconds: 30)))) {
          return _access;
        }
        if (!await restore()) return null;
        final used = _refresh;
        try {
          final tokens = await call(
            "POST",
            "/auth/refresh",
            body: {"refresh_token": used},
          );
          if (_refresh != used) {
            // Somebody signed out meanwhile, which this must not undo.
            unawaited(_revoke(tokens['refresh_token'] as String));
            return _access;
          }
          await _take(tokens);
        } on AtlantisException catch (e) {
          if (e.status != 401 && e.status != 403) rethrow;
          if (_refresh != used) return _access;
          await _forget();
          onSignedOut();
          return null;
        }
        return _access;
      });

  Future<void> _take(Map<String, dynamic> tokens) async {
    final refresh = tokens['refresh_token'] as String;
    _refresh = refresh;
    await _store.write(refresh);
    _access = tokens['access_token'] as String;
    _accessUntil = _expiry(_access!) ?? _now().add(const Duration(minutes: 10));
  }

  Future<void> _forget() async {
    _session++;
    employee.value = false;
    picture.value = null;
    _access = null;
    _accessUntil = null;
    _refresh = null;
    try {
      await _store.write(null);
    } catch (e) {
      // Atlantis is told that it is over, so what is left there is of no use.
      print("The session couldn't be removed from this device: $e");
    }
  }

  static DateTime? _expiry(String jwt) {
    try {
      final claims = json.decode(
        utf8.decode(base64Url.decode(base64Url.normalize(jwt.split(".")[1]))),
      );
      return DateTime.fromMillisecondsSinceEpoch((claims['exp'] as int) * 1000);
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------- access tokens

  Future<List<PersonalToken>> personalTokens() async {
    final js = await _signedIn(
      "GET",
      "/auth/me/tokens?product=$ATLANTIS_PRODUCT",
    );
    return [
      for (final t in js['tokens'] as List)
        PersonalToken.fromJson((t as Map).cast<String, dynamic>()),
    ];
  }

  /// Answers with the secret, which can't be seen again.
  Future<String> makePersonalToken(
    String name,
    String access, {
    DateTime? expiresAt,
  }) async {
    final js = await _signedIn(
      "POST",
      "/auth/me/tokens",
      body: {
        "name": name,
        "product": ATLANTIS_PRODUCT,
        "access": access,
        if (expiresAt != null)
          "expires_at": expiresAt.toUtc().toIso8601String(),
      },
    );
    return js['secret'] as String;
  }

  Future<void> deletePersonalToken(String id) =>
      _signedIn("DELETE", "/auth/me/tokens/$id");

  Future<Map<String, dynamic>> _signedIn(
    String method,
    String path, {
    Object? body,
    String? contentType,
  }) async {
    final token = await accessToken();
    if (token == null) {
      throw AtlantisException("signed_out", "Please sign in again.", 401);
    }
    return call(
      method,
      path,
      body: body,
      token: token,
      contentType: contentType,
    );
  }

  /// One request, to Atlantis or, with a whole address, to its CDN.
  Future<Map<String, dynamic>> call(
    String method,
    String path, {
    Object? body,
    String? token,
    String? contentType,
  }) async {
    final Response<dynamic> r;
    try {
      r = await _dio.request<dynamic>(
        path.startsWith("http") ? path : "$ATLANTIS_URL$path",
        data: body,
        options: Options(
          method: method,
          contentType:
              contentType ?? (body == null ? null : Headers.jsonContentType),
          headers: {if (token != null) "Authorization": "Bearer $token"},
          validateStatus: (_) => true,
          sendTimeout: const Duration(minutes: 2),
          receiveTimeout: const Duration(seconds: 30),
        ),
      );
    } on DioException {
      throw AtlantisException(
        "offline",
        "Atlantis can't be reached. Check your connection and try again.",
      );
    }
    final status = r.statusCode ?? 0;
    final js = r.data is Map
        ? (r.data as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    if (status >= 200 && status < 300) return js;
    final error = js['error'];
    if (error is Map) {
      throw AtlantisException(
        "${error['code']}",
        "${error['message']}",
        status,
      );
    }
    throw AtlantisException(
      status >= 500 ? "offline" : "http_$status",
      "Atlantis answered with an error ($status). Try again later.",
      status,
    );
  }
}
