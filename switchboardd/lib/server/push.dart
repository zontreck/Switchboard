import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http2/transport.dart';
import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/server/news.dart';
import 'package:switchboardd/users.dart';

const String _appId = "com.zontreck.switchboard";
const Duration _patience = Duration(seconds: 15);

/// Nobody needs to hear of something older than that, in seconds.
const int NOTICE_LIFETIME_SECONDS = 60 * 60 * 24;

/// One notification for one phone.
class PushMessage {
  final String token;

  /// Of a build that runs from Xcode, which Apple has other servers for.
  final bool sandbox;
  final int notice;
  final String title;
  final String body;
  final String? link;

  /// When it is no longer worth showing, in seconds.
  final int expires;

  PushMessage({
    required this.token,
    this.sandbox = false,
    required this.notice,
    required this.title,
    required this.body,
    this.link,
    required this.expires,
  });
}

enum PushResult {
  sent,

  /// The app was removed, or the phone has another token now.
  gone,

  /// Not taken, and wouldn't be the next time either.
  refused,

  /// Not taken now, or the key is wrong, which somebody may put right.
  later,
}

/// Hands notifications to Apple or Google.
abstract class PushSender {
  Future<PushResult> send(PushMessage message);

  /// Ends the connections once there is nothing more to send for now.
  Future<void> rest() async {}
}

/// What this server may send notifications with.
class PushConfig {
  final ApplePushKey? apple;
  final GooglePushKey? google;

  const PushConfig({this.apple, this.google});

  static const none = PushConfig();

  /// A setting that can't be used turns off that platform, not the server.
  factory PushConfig.fromEnvironment(Map<String, String> env) {
    T? read<T>(String names, List<String> needed, T Function() make) {
      if (needed.any((n) => (env[n] ?? "").isEmpty)) return null;
      try {
        return make();
      } catch (_) {
        // The error could have the key in it.
        print("[ERR] $names can't be used. See README.md.");
        return null;
      }
    }

    String file(String name) =>
        utf8.decode(base64.decode(env[name]!.replaceAll(RegExp(r'\s'), "")));
    final team = env['APNS_TEAM_ID'] ?? "";
    return PushConfig(
      apple: read(
        "APNS_KEY or APNS_KEY_ID",
        ["APNS_KEY", "APNS_KEY_ID"],
        () => ApplePushKey(
          pem: file("APNS_KEY"),
          keyId: env["APNS_KEY_ID"]!,
          teamId: team.isEmpty ? "74RFEKP7R5" : team,
        ),
      ),
      google: read(
        "FCM_ACCOUNT or FCM_APP",
        ["FCM_ACCOUNT", "FCM_APP"],
        () => GooglePushKey(
          account: json.decode(file("FCM_ACCOUNT")),
          app: json.decode(file("FCM_APP")),
        ),
      ),
    );
  }

  bool get enabled => apple != null || google != null;

  Map<String, PushSender> senders() => {
    if (apple case final key?) "ios": ApplePush(key),
    if (google case final key?) "android": GooglePush(key),
  };
}

class ApplePushKey {
  final String keyId;
  final String teamId;
  final ECPrivateKey _key;

  ApplePushKey({required String pem, required this.keyId, required this.teamId})
    : _key = ECPrivateKey(pem) {
    sign(); // Better to find out now.
  }

  String sign() => JWT(
    {"iss": teamId},
    header: {"kid": keyId},
  ).sign(_key, algorithm: JWTAlgorithm.ES256);
}

class GooglePushKey {
  final String email;
  final String project;
  final Uri tokenUri;
  final RSAPrivateKey _key;

  /// What the Android app signs up with.
  final Map<String, String> app;

  /// [account] is the private key's file of a service account, and [app] is
  /// google-services.json.
  GooglePushKey({
    required Map<String, dynamic> account,
    required Map<String, dynamic> app,
  }) : email = account['client_email'],
       project = account['project_id'],
       tokenUri = Uri.parse(account['token_uri']),
       _key = RSAPrivateKey(account['private_key']),
       app = _app(app) {
    sign();
  }

  static Map<String, String> _app(Map<String, dynamic> js) {
    final client = (js['client'] as List).firstWhere(
      (c) => c['client_info']['android_client_info']?['package_name'] == _appId,
    );
    return {
      "project_id": js['project_info']['project_id'],
      "sender_id": js['project_info']['project_number'],
      "app_id": client['client_info']['mobilesdk_app_id'],
      "api_key": client['api_key'][0]['current_key'],
    };
  }

  String sign() =>
      JWT({
        "iss": email,
        "scope": "https://www.googleapis.com/auth/firebase.messaging",
        "aud": "$tokenUri",
      }).sign(
        _key,
        algorithm: JWTAlgorithm.RS256,
        expiresIn: const Duration(hours: 1),
      );
}

/// Never logs a token, nor what was in the notification.
void _complain(String who, int status, String reason) =>
    print("[WARN] $who did not take a notification: $status $reason");

bool _tryAgain(int status) =>
    const {401, 403, 429}.contains(status) || status >= 500;

/// Apple only speaks HTTP/2, which dart:io doesn't.
class ApplePush implements PushSender {
  final ApplePushKey _key;

  /// Tests have a server of their own.
  final Uri? _server;

  final _open = <Uri, ClientTransportConnection>{};
  String _jwt = "";
  DateTime _made = DateTime(0);

  ApplePush(this._key, {this._server});

  Future<ClientTransportConnection> _connect(Uri server) async {
    final open = _open[server];
    if (open != null && open.isOpen) return open;
    final Socket socket;
    if (server.isScheme("https")) {
      final secure = await SecureSocket.connect(
        server.host,
        server.port,
        supportedProtocols: ["h2"],
        timeout: _patience,
      );
      socket = secure;
      if (secure.selectedProtocol != "h2") {
        secure.destroy();
        throw const SocketException("no HTTP/2");
      }
    } else {
      socket = await Socket.connect(
        server.host,
        server.port,
        timeout: _patience,
      );
    }
    return _open[server] = ClientTransportConnection.viaSocket(socket);
  }

  @override
  Future<PushResult> send(PushMessage m) async {
    final server =
        _server ??
        Uri.https("api.${m.sandbox ? "sandbox." : ""}push.apple.com");
    // Apple takes one for an hour, and doesn't want a new one each time.
    if (DateTime.now().difference(_made) > const Duration(minutes: 40)) {
      _jwt = _key.sign();
      _made = DateTime.now();
    }
    final int status;
    final String reason;
    try {
      (status, reason) = await _post(server, m).timeout(_patience * 2);
    } catch (e) {
      print("[WARN] Apple can't be reached: ${e.runtimeType}");
      unawaited(_open.remove(server)?.terminate().catchError((_) {}));
      return PushResult.later;
    }
    if (status == 200) return PushResult.sent;
    if (status == 410 ||
        const {"BadDeviceToken", "DeviceTokenNotForTopic"}.contains(reason)) {
      return PushResult.gone;
    }
    _complain("Apple", status, reason);
    return _tryAgain(status) ? PushResult.later : PushResult.refused;
  }

  Future<(int, String)> _post(Uri server, PushMessage m) async {
    final stream = (await _connect(server)).makeRequest([
      Header.ascii(":method", "POST"),
      Header.ascii(":scheme", server.scheme),
      Header.ascii(":authority", server.authority),
      Header.ascii(":path", "/3/device/${m.token}"),
      Header.ascii("authorization", "bearer $_jwt"),
      Header.ascii("apns-topic", _appId),
      Header.ascii("apns-push-type", "alert"),
      Header.ascii("apns-expiration", "${m.expires}"),
      // Sent twice, such as when an answer got lost, it still shows once.
      Header.ascii("apns-collapse-id", "notice-${m.notice}"),
    ]);
    stream.sendData(
      utf8.encode(
        json.encode({
          "aps": {
            "alert": {"title": m.title, if (m.body.isNotEmpty) "body": m.body},
            "sound": "default",
            "thread-id": m.notice < 0 ? "friends" : "notices",
          },
          "notice": m.notice,
          "link": ?m.link,
        }),
      ),
      endStream: true,
    );
    int status = 0;
    final answer = BytesBuilder();
    await for (final part in stream.incomingMessages) {
      if (part is HeadersStreamMessage) {
        for (final h in part.headers) {
          if (ascii.decode(h.name) == ":status") {
            status = int.parse(ascii.decode(h.value));
          }
        }
      } else if (part is DataStreamMessage) {
        answer.add(part.bytes);
      }
    }
    if (status == 0) throw const HttpException("no answer");
    return (status, _reason(answer.takeBytes()));
  }

  static String _reason(List<int> answer) {
    try {
      return "${json.decode(utf8.decode(answer))['reason']}";
    } catch (_) {
      return "";
    }
  }

  @override
  Future<void> rest() async {
    final open = _open.values.toList();
    _open.clear();
    for (final c in open) {
      await c.finish().timeout(_patience).catchError((_) => c.terminate());
    }
  }
}

class GooglePush implements PushSender {
  final GooglePushKey _key;
  final Uri _server;
  final _client = HttpClient()..connectionTimeout = _patience;
  String _access = "";
  DateTime _until = DateTime(0);

  GooglePush(this._key, {Uri? server})
    : _server = server ?? Uri.https("fcm.googleapis.com");

  Future<(int, dynamic)> _post(
    Uri to,
    String type,
    String body, {
    String? access,
  }) async {
    final request = await _client.postUrl(to);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.contentTypeHeader, type);
    if (access != null) {
      request.headers.set(HttpHeaders.authorizationHeader, "Bearer $access");
    }
    request.add(utf8.encode(body));
    final response = await request.close();
    final text = await utf8.decoder.bind(response).join();
    dynamic js;
    try {
      js = json.decode(text);
    } catch (_) {
      // An error page.
    }
    return (response.statusCode, js);
  }

  Future<void> _signIn() async {
    if (DateTime.now().isBefore(_until)) return;
    final (status, js) = await _post(
      _key.tokenUri,
      "application/x-www-form-urlencoded",
      Uri(
        queryParameters: {
          "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
          "assertion": _key.sign(),
        },
      ).query,
    );
    if (status != 200) {
      throw HttpException("the service account wasn't accepted ($status)");
    }
    _access = js['access_token'];
    _until = DateTime.now().add(
      Duration(seconds: (js['expires_in'] as int) - 300),
    );
  }

  @override
  Future<PushResult> send(PushMessage m) async {
    final int status;
    final dynamic js;
    try {
      (status, js) = await () async {
        await _signIn();
        return _post(
          _server.resolve("/v1/projects/${_key.project}/messages:send"),
          "application/json",
          // The app shows it itself, so that it looks the same open or not.
          json.encode({
            "message": {
              "token": m.token,
              "data": {
                "title": m.title,
                "body": m.body,
                "notice": "${m.notice}",
                "about": m.notice < 0 ? "friends" : "notices",
                "link": ?m.link,
              },
              "android": {
                "priority": "HIGH",
                "ttl": "${max(0, m.expires - TimeUtils.getUnixTimestamp())}s",
              },
            },
          }),
          access: _access,
        );
      }().timeout(_patience * 2);
    } catch (e) {
      print(
        "[WARN] Google can't be reached: "
        "${e is HttpException ? e.message : e.runtimeType}",
      );
      return PushResult.later;
    }
    if (status == 200) return PushResult.sent;
    final error = js is Map ? js['error'] : null;
    var reason = "";
    if (error is Map) {
      reason = "${error['status'] ?? ""}";
      for (final d in error['details'] as List? ?? []) {
        if (d is Map && d['errorCode'] != null) reason = "${d['errorCode']}";
      }
    }
    if (const {"UNREGISTERED", "SENDER_ID_MISMATCH"}.contains(reason)) {
      return PushResult.gone;
    }
    if (status == 401) _until = DateTime(0);
    _complain("Google", status, reason);
    return _tryAgain(status) ? PushResult.later : PushResult.refused;
  }

  @override
  Future<void> rest() async {}
}

/// Answers the notices after an ID, or all current ones, the newest first.
typedef NoticeFeed = Future<List<dynamic>> Function(int after);

/// What Astara Studios sends to everybody or about any published product, and
/// what it sends about [product], also while that isn't published.
Map<String, NoticeFeed> noticeFeeds(Uri atlantis, String product) {
  final client = HttpClient()..connectionTimeout = _patience;
  NoticeFeed feed(String path, Map<String, String> query) => (after) async {
    final uri = atlantis
        .resolve(path)
        .replace(
          queryParameters: {...query, "limit": "100", "after": "$after"},
        );
    final response = await (await client.getUrl(uri)).close();
    final text = await utf8.decoder.bind(response).join();
    if (response.statusCode != 200) {
      throw HttpException("$path answered ${response.statusCode}");
    }
    return json.decode(text)['notices'] as List;
  };
  return {
    "all": feed("/notices/all", {}),
    "switchboard": feed("/notices", {"product": product}),
  };
}

/// Passes on what is announced in Atlantis to everybody's phones, and to friends
/// what they want to hear of each other.
class PushService {
  final MySQLConnectionPool pool;
  final Map<String, NoticeFeed> feeds;
  final String product;
  final Map<String, PushSender> senders;
  final int Function() _now;

  PushService({
    required this.pool,
    required this.feeds,
    required this.product,
    required this.senders,
    int Function()? now,
  }) : _now = now ?? TimeUtils.getUnixTimestamp;

  /// Looks for notices now and every five minutes, and sends what is due.
  Timer start() {
    bool busy = false;
    int round = 0;
    Future<void> run() async {
      if (busy) return;
      busy = true;
      try {
        if (round++ % 10 == 0) await checkNotices();
        await tellFronts(pool, _now());
        await sendDue();
      } catch (e) {
        print("[PUSH] Trying again later: $e");
      } finally {
        busy = false;
      }
    }

    run();
    return Timer.periodic(const Duration(seconds: 30), (_) => run());
  }

  Future<void> checkNotices() async {
    for (final MapEntry(:key, :value) in feeds.entries) {
      try {
        await _checkFeed(key, value);
      } catch (e) {
        // The other one may be fine.
        print("[PUSH] The notices of \"$key\" didn't arrive: $e");
      }
    }
  }

  Future<void> _checkFeed(String name, NoticeFeed feed) async {
    final res = await pool.execute(
      "SELECT `LastNotice` FROM `PushFeeds` WHERE `Feed` = :feed;",
      {"feed": name},
    );
    final last = res.rows.isEmpty
        ? null
        : dbInt(res.rows.first.colByName('LastNotice'));
    final notices = [
      for (final n in await feed(last ?? 0).timeout(_patience * 2))
        if (n is Map && n['id'] is int && n['title'] is String) n,
    ];
    if (last != null && notices.isEmpty) return;
    await pool.transactional((conn) async {
      // The first time, only find out where to go on from. Those are old.
      if (last != null) {
        for (final n in notices.reversed) {
          await _queue(conn, n);
        }
      }
      await conn.execute(
        "INSERT INTO `PushFeeds` (`Feed`, `LastNotice`) VALUES (:feed, :last) "
        "ON DUPLICATE KEY UPDATE `LastNotice` = VALUES(`LastNotice`);",
        {
          "feed": name,
          "last": notices.fold(last ?? 0, (a, n) => max(a, n['id'] as int)),
        },
      );
    });
  }

  static int? _seconds(dynamic date) {
    final at = date is String ? DateTime.tryParse(date) : null;
    return at == null ? null : at.millisecondsSinceEpoch ~/ 1000;
  }

  /// App stores don't want links to places where people can give money, and all
  /// phones have the app from one.
  static bool _mayLinkTo(String link) {
    final uri = Uri.tryParse(link);
    return uri != null &&
        uri.isScheme("https") &&
        !const [
          "patreon.com",
          "ko-fi.com",
        ].any((host) => uri.host == host || uri.host.endsWith(".$host"));
  }

  /// To every phone whose owner wants to hear of it, but only once.
  Future<void> _queue(MySQLConnection conn, Map notice) async {
    final first = await conn.execute(
      "INSERT IGNORE INTO `PushNotices` (`NoticeID`) VALUES (:id);",
      {"id": notice['id']},
    );
    if (first.affectedRows.toInt() == 0) return;

    final now = _now();
    final expires = min(
      (_seconds(notice['sent_at']) ?? now) + NOTICE_LIFETIME_SECONDS,
      _seconds(notice['expires_at']) ?? now + NOTICE_LIFETIME_SECONDS,
    );
    if (expires <= now) return;

    final own = notice['product'] == product;
    final about = own ? null : notice['product_name'];
    final link = notice['link'];
    await conn.execute(
      "INSERT INTO `PushMessages` (`Token`, `NoticeID`, `Title`, `Body`, `Link`, `DueAt`, `Expires`) "
      "SELECT d.`Token`, :id, :title, :body, :link, :now, :expires FROM `PushDevices` d "
      "JOIN `users` u ON u.`ID` = d.`User` LEFT JOIN `PushSettings` s ON s.`User` = d.`User` "
      "WHERE COALESCE(u.`AccountLevel`, 0) & $USER_LEVEL_BANNED = 0 "
      "AND COALESCE(s.`${notice['kind'] == "update" ? "Switchboard" : "System"}`, 1) = 1;",
      {
        "id": notice['id'],
        "title": shortened(
          "${about is String ? "$about: " : ""}${notice['title']}",
          200,
        ),
        // All of it has to fit in Apple's 4 KB.
        "body": shortened(notice['body'] is String ? notice['body'] : "", 400),
        "link": link is String && _mayLinkTo(link) ? link : null,
        "now": now,
        "expires": expires,
      },
    );
  }

  Future<void> sendDue() async {
    await pool.execute("DELETE FROM `PushMessages` WHERE `Expires` <= :now;", {
      "now": _now(),
    });
    await Future.wait([
      for (final MapEntry(:key, :value) in senders.entries) _send(key, value),
    ]);
  }

  /// One after the other, as Apple wants at first, and stops at the first that
  /// has to wait: whatever is wrong is most likely wrong for all of them.
  Future<void> _send(String platform, PushSender sender) async {
    try {
      while (true) {
        final res = await pool.execute(
          "SELECT m.*, d.`Sandbox` FROM `PushMessages` m JOIN `PushDevices` d ON d.`Token` = m.`Token` "
          "WHERE d.`Platform` = :platform AND m.`DueAt` <= :now AND m.`Expires` > :now ORDER BY m.`ID` LIMIT 100;",
          {"platform": platform, "now": _now()},
        );
        if (res.rows.isEmpty) return;
        for (final row in res.rows) {
          final id = {"id": dbInt(row.colByName('ID'))};
          final token = dbString(row.colByName('Token'));
          final result = await sender.send(
            PushMessage(
              token: token,
              sandbox: dbBool(row.colByName('Sandbox')),
              notice: dbInt(row.colByName('NoticeID')),
              title: dbString(row.colByName('Title')),
              body: dbString(row.colByName('Body')),
              link: dbStringOrNull(row.colByName('Link')),
              expires: dbInt(row.colByName('Expires')),
            ),
          );
          switch (result) {
            case PushResult.sent || PushResult.refused:
              await pool.execute(
                "DELETE FROM `PushMessages` WHERE `ID` = :id;",
                id,
              );
            case PushResult.gone:
              await pool.execute(
                "DELETE FROM `PushDevices` WHERE `Token` = :token;",
                {"token": token},
              );
            case PushResult.later:
              final wait = 30 << min(6, dbInt(row.colByName('Attempts')));
              await pool.execute(
                "UPDATE `PushMessages` SET `Attempts` = `Attempts` + 1, `DueAt` = :due WHERE `ID` = :id;",
                {...id, "due": _now() + wait},
              );
              return;
          }
        }
      }
    } finally {
      await sender.rest();
    }
  }
}
