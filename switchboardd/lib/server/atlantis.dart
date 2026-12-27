import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:libac_dart/utils/Hashing.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/users.dart';

/// What the token of a request allows.
enum TokenAccess { read, write, admin }

/// Who is making a request, as Atlantis says. Accounts, passwords and tokens
/// all live there; this server only keeps the account's ID and its data.
class Identity {
  final UUID id;
  final String username;
  final TokenAccess access;

  /// True for a personal access token, false for somebody who signed in.
  final bool personal;

  Identity({
    required this.id,
    required this.username,
    required this.access,
    required this.personal,
  });

  /// May see and change other accounts' data.
  bool get isAdmin => access == TokenAccess.admin;
  bool get canWrite => access != TokenAccess.read;
}

/// The account is banned on this server.
class BannedException implements Exception {}

/// Atlantis could not be asked. The token may be perfectly fine.
class AtlantisUnavailable implements Exception {
  final Object cause;
  AtlantisUnavailable(this.cause);
  @override
  String toString() => "Atlantis can't be reached: $cause";
}

/// Reads an answer of `POST /auth/introspect`, or null if the token is no good.
Identity? identityFromIntrospection(Map<String, dynamic> js) {
  if (js['active'] != true) return null;
  final id = js['account_id'];
  final username = js['username'];
  if (id is! String || !UUID.validate(id) || username is! String) return null;

  final personal = js.containsKey('access');
  final TokenAccess access;
  if (personal) {
    // Anything unknown gets the least.
    access = switch (js['access']) {
      'admin' => TokenAccess.admin,
      'write' => TokenAccess.write,
      _ => TokenAccess.read,
    };
  } else {
    access = js['role'] == 'admin' ? TokenAccess.admin : TokenAccess.write;
  }
  return Identity(
    id: UUID.parse(id),
    username: username,
    access: access,
    personal: personal,
  );
}

/// Whether [token] looks like something Atlantis could have made, so that
/// nonsense isn't passed on. Machine tokens (`atl_`) are never accepted here.
bool looksLikeToken(String token) =>
    token.length <= 4096 &&
    (RegExp(r'^atp_[A-Za-z0-9_-]{20,}$').hasMatch(token) ||
        RegExp(r'^[\w-]+\.[\w-]+\.[\w-]+$').hasMatch(token));

typedef Introspect = Future<Map<String, dynamic>> Function(String token);

/// The accounts that were deleted, after what an earlier answer had as `next`.
typedef Deleted = Future<Map<String, dynamic>> Function(int after);

/// Asks Atlantis whose token a request came with, and remembers the answer for
/// a minute.
class Atlantis {
  /// How long an answer counts: a deleted token works that much longer.
  static const goodFor = Duration(seconds: 60);
  static const badFor = Duration(seconds: 10);
  static const _mostRemembered = 10000;

  final Introspect _introspect;
  final Deleted? _deleted;
  final DateTime Function() _now;

  /// Runs once for each fresh answer, before it is used.
  final Future<void> Function(Identity who) onSeen;

  final _answers = <String, ({DateTime until, Identity? who})>{};
  final _asking = <String, Future<Identity?>>{};

  Atlantis(
    this._introspect, {
    required this.onSeen,
    Deleted? deleted,
    DateTime Function()? now,
  }) : _deleted = deleted,
       _now = now ?? DateTime.now;

  factory Atlantis.http({
    required Uri url,
    required String serverToken,
    required String product,
    required Future<void> Function(Identity who) onSeen,
  }) {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..idleTimeout = const Duration(seconds: 30);
    Future<Map<String, dynamic>> post(
      String path,
      Map<String, Object> body,
    ) async {
      final request = await client.postUrl(url.resolve(path));
      request.followRedirects = false;
      request.headers
        ..contentType = ContentType.json
        ..set(HttpHeaders.authorizationHeader, "Bearer $serverToken");
      request.add(utf8.encode(json.encode({...body, "product": product})));
      final response = await request.close();
      final text = await utf8.decoder.bind(response).join();
      if (response.statusCode != 200) {
        throw HttpException("$path answered ${response.statusCode}");
      }
      return json.decode(text) as Map<String, dynamic>;
    }

    return Atlantis(
      (token) => post('/auth/introspect', {"token": token, "personal": true}),
      deleted: (after) => post('/auth/deleted', {"after": after}),
      onSeen: onSeen,
    );
  }

  int _deletedUntil = 0;

  /// Hands [erase] everyone who deleted their account since the last time, and
  /// the first time all of them, in case a backup brought somebody back. Those
  /// of the last minutes come twice, as a remembered token may still have let
  /// them write something. If anything fails, the same ones come again.
  Future<void> forEachDeleted(Future<void> Function(UUID account) erase) async {
    final deleted = _deleted;
    if (deleted == null) return;
    while (true) {
      final js = await deleted(_deletedUntil)
          .timeout(const Duration(seconds: 30));
      for (final id in js['deleted'] as List) {
        if (id is! String || !UUID.validate(id)) continue;
        _answers.removeWhere(
          (_, a) => a.who?.id.toString() == id.toLowerCase(),
        );
        await erase(UUID.parse(id));
      }
      _deletedUntil = js['next'] as int;
      if (js['more'] != true) return;
    }
  }

  Future<Identity?> identify(String token) {
    if (!looksLikeToken(token)) return Future.value(null);
    final key = Hashing.sha256Hash(token);
    final known = _answers[key];
    if (known != null) {
      if (known.until.isAfter(_now())) return Future.value(known.who);
      _answers.remove(key);
    }
    return _asking[key] ??= _ask(key, token).whenComplete(() {
      _asking.remove(key);
    });
  }

  Future<Identity?> _ask(String key, String token) async {
    final Identity? who;
    try {
      who = identityFromIntrospection(
        await _introspect(token).timeout(const Duration(seconds: 10)),
      );
    } catch (e) {
      throw AtlantisUnavailable(e);
    }
    if (who != null) await onSeen(who);
    if (_answers.length >= _mostRemembered) _answers.clear();
    _answers[key] = (
      until: _now().add(who == null ? badFor : goodFor),
      who: who,
    );
    return who;
  }
}

/// Makes sure the account exists here, and carries its present name.
///
/// Accounts imported into Atlantis kept their ID, so their data is found again.
Future<void> syncAccount(MySQLConnectionPool pool, Identity who) async {
  final id = who.id.toString();
  final res = await pool.execute(
    "SELECT `UserName`, `AccountLevel` FROM `users` WHERE `ID` = :id LIMIT 1;",
    {"id": id},
  );
  if (res.rows.isEmpty) {
    await pool.execute(
      "INSERT IGNORE INTO `users` (`ID`, `UserName`, `DisplayName`) VALUES (:id, NULL, :name);",
      {"id": id, "name": who.username},
    );
    await sanityCheckUserFields(pool, who.id);
  } else {
    final level =
        int.tryParse("${res.rows.first.colByName('AccountLevel')}") ?? 0;
    if (level & USER_LEVEL_BANNED == USER_LEVEL_BANNED) throw BannedException();
    final current = res.rows.first.colByName('UserName');
    if (current?.toString() == who.username) return;
  }
  // Somebody else may still have the name here: an old account that wasn't
  // imported into Atlantis. That one keeps it, and nothing is mixed up, since
  // everything goes by ID.
  await pool.execute(
    "UPDATE IGNORE `users` SET `UserName` = :name WHERE `ID` = :id;",
    {"id": id, "name": who.username},
  );
}
