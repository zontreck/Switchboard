import 'dart:convert';
import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http2/transport.dart';
import 'package:switchboardd/server/push.dart';
import 'package:test/test.dart';

String openssl(List<String> args, {String? input}) {
  final dir = Directory.systemTemp.createTempSync("sb-push");
  try {
    if (input != null) File("${dir.path}/in").writeAsStringSync(input);
    final r = Process.runSync("openssl", args, workingDirectory: dir.path);
    if (r.exitCode != 0) throw StateError("openssl: ${r.stderr}");
    return r.stdout as String;
  } finally {
    dir.deleteSync(recursive: true);
  }
}

PushMessage message(String token) => PushMessage(
  token: token,
  notice: 7,
  title: "Maintenance",
  body: "Tonight “late”",
  link: "https://example.com",
  expires: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
);

void main() {
  final ec = openssl([
    "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256", //
  ]);
  final rsa = openssl([
    "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", //
  ]);
  String public(String key) =>
      openssl(["pkey", "-in", "in", "-pubout"], input: key);
  String b64(String s) => base64.encode(utf8.encode(s));

  Map<String, String> env(String tokenUri) => {
    "APNS_KEY": b64(ec),
    "APNS_KEY_ID": "KEY1234567",
    "APNS_TEAM_ID": "",
    "FCM_ACCOUNT": b64(
      json.encode({
        "client_email": "push@example.com",
        "project_id": "proj",
        "token_uri": tokenUri,
        "private_key": rsa,
      }),
    ),
    "FCM_APP": b64(
      json.encode({
        "project_info": {"project_id": "proj", "project_number": "42"},
        "client": [
          for (final name in ["bugvault", "switchboard"])
            {
              "client_info": {
                "mobilesdk_app_id": "1:42:android:$name",
                "android_client_info": {"package_name": "com.zontreck.$name"},
              },
              "api_key": [
                {"current_key": "public-$name"},
              ],
            },
        ],
      }),
    ),
  };

  test("settings", () {
    final c = PushConfig.fromEnvironment(env("https://x.test/token"));
    expect(c.senders().keys, ["ios", "android"]);
    expect(c.google!.app, {
      "project_id": "proj",
      "sender_id": "42",
      "app_id": "1:42:android:switchboard",
      "api_key": "public-switchboard",
    });
    expect(PushConfig.fromEnvironment({}).enabled, isFalse);
    expect(
      PushConfig.fromEnvironment({
        "APNS_KEY": b64("nonsense"),
        "APNS_KEY_ID": "K",
      }).enabled,
      isFalse,
    );
  });

  test("Apple", () async {
    final seen = <(Map<String, String>, dynamic)>[];
    int connections = 0;
    final server = await ServerSocket.bind("127.0.0.1", 0);
    server.listen((socket) {
      connections++;
      ServerTransportConnection.viaSocket(socket).incomingStreams.listen((
        s,
      ) async {
        final headers = <String, String>{};
        final body = <int>[];
        await for (final m in s.incomingMessages) {
          if (m is HeadersStreamMessage) {
            for (final h in m.headers) {
              headers[ascii.decode(h.name)] = ascii.decode(h.value);
            }
          } else if (m is DataStreamMessage) {
            body.addAll(m.bytes);
          }
        }
        seen.add((headers, json.decode(utf8.decode(body))));
        final (status, reason) = switch (headers[":path"]!.split("/").last) {
          "good" => (200, null),
          "removed" => (410, "Unregistered"),
          "bad" => (400, "BadDeviceToken"),
          "key" => (403, "InvalidProviderToken"),
          _ => (400, "PayloadEmpty"),
        };
        s.sendHeaders([
          Header.ascii(":status", "$status"),
        ], endStream: reason == null);
        if (reason != null) {
          s.sendData(
            utf8.encode(json.encode({"reason": reason})),
            endStream: true,
          );
        }
      });
    });
    addTearDown(server.close);
    final push = ApplePush(
      PushConfig.fromEnvironment(env("https://x.test")).apple!,
      server: Uri.parse("http://127.0.0.1:${server.port}"),
    );
    for (final (token, result) in [
      ("good", PushResult.sent),
      ("removed", PushResult.gone),
      ("bad", PushResult.gone),
      ("key", PushResult.later),
      ("odd", PushResult.refused),
    ]) {
      expect(await push.send(message(token)), result, reason: token);
    }
    expect(connections, 1);
    final (headers, body) = seen.first;
    expect(headers["apns-topic"], "com.zontreck.switchboard");
    expect(headers["apns-collapse-id"], "notice-7");
    expect(body['aps']['alert']['body'], "Tonight “late”");
    expect(body['link'], "https://example.com");
    final jwt = JWT.verify(
      headers["authorization"]!.substring(7),
      ECPublicKey(public(ec)),
    );
    expect(jwt.header!['kid'], "KEY1234567");
    expect(jwt.payload['iss'], "74RFEKP7R5");

    await push.rest();
    expect(await push.send(message("good")), PushResult.sent);
    expect(connections, 2);
    await push.rest();
    await server.close();
    expect(await push.send(message("good")), PushResult.later);
  });

  test("Google", () async {
    int signIns = 0;
    dynamic last;
    final server = await HttpServer.bind("127.0.0.1", 0);
    server.listen((r) async {
      final body = await utf8.decoder.bind(r).join();
      if (r.uri.path == "/token") {
        signIns++;
        final jwt = JWT.verify(
          Uri.splitQueryString(body)['assertion']!,
          RSAPublicKey(public(rsa)),
        );
        expect(jwt.payload['iss'], "push@example.com");
        r.response.write(
          json.encode({"access_token": "acc", "expires_in": 3600}),
        );
        return r.response.close();
      }
      expect(r.uri.path, "/v1/projects/proj/messages:send");
      expect(r.headers.value("authorization"), "Bearer acc");
      last = json.decode(body)['message'];
      final (status, code) = switch (last['token']) {
        "good" => (200, ""),
        "removed" => (404, "UNREGISTERED"),
        "busy" => (503, "UNAVAILABLE"),
        _ => (400, "INVALID_ARGUMENT"),
      };
      r.response.statusCode = status;
      r.response.write(
        json.encode({
          "error": {
            "status": "X",
            "details": [
              {"@type": "other"},
              {"errorCode": code},
            ],
          },
        }),
      );
      return r.response.close();
    });
    addTearDown(() => server.close(force: true));
    final url = "http://127.0.0.1:${server.port}";
    final push = GooglePush(
      PushConfig.fromEnvironment(env("$url/token")).google!,
      server: Uri.parse(url),
    );
    for (final (token, result) in [
      ("removed", PushResult.gone),
      ("busy", PushResult.later),
      ("odd", PushResult.refused),
      ("good", PushResult.sent),
    ]) {
      expect(await push.send(message(token)), result, reason: token);
    }
    expect(signIns, 1);
    expect(last['data'], {
      "title": "Maintenance",
      "body": "Tonight “late”",
      "notice": "7",
      "about": "notices",
      "link": "https://example.com",
    });
    expect(last['android']['priority'], "HIGH");
  });

  test("the addresses of the feeds", () async {
    final asked = <String>[];
    final server = await HttpServer.bind("127.0.0.1", 0);
    server.listen((r) {
      asked.add("${r.uri}");
      r.response.write('{"notices": [{"id": 1}]}');
      r.response.close();
    });
    addTearDown(() => server.close(force: true));
    final feeds = noticeFeeds(
      Uri.parse("http://127.0.0.1:${server.port}"),
      "switchboard",
    );
    for (final f in feeds.values) {
      expect(await f(5), hasLength(1));
    }
    expect(asked, [
      "/notices/all?limit=100&after=5",
      "/notices?product=switchboard&limit=100&after=5",
    ]);
  });
}
