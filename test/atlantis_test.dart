import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:switchboard/dart/atlantis.dart';

import 'support.dart';

void main() {
  final now = DateTime(2026, 12, 27, 12);
  late DateTime clock;
  late int made;

  /// Only the time in it matters to the app.
  String jwt(DateTime until) {
    String part(Object js) =>
        base64Url.encode(utf8.encode(json.encode(js))).replaceAll("=", "");
    return "${part({"alg": "none"})}.${part({"exp": until.millisecondsSinceEpoch ~/ 1000, "n": made})}.x";
  }

  Map<String, dynamic> tokens() {
    made++;
    return {
      "access_token": jwt(clock.add(const Duration(minutes: 15))),
      "refresh_token": "refresh-$made",
    };
  }

  setUp(() {
    clock = now;
    made = 0;
  });

  Atlantis make(FakeServer server, MemoryStore store) =>
      Atlantis(dio: server.dio, store: store, now: () => clock);

  test("signing in keeps the refresh token, and never the password", () async {
    final server = FakeServer((_) => (200, tokens()));
    final store = MemoryStore();
    await make(server, store).signIn(" river ", " secret ");
    expect(store.token, "refresh-1");
    expect(server.calls.single.uri.path, "/auth/login");
    // Spaces can be part of a password.
    expect(server.calls.single.body, {
      "username": "river",
      "password": " secret ",
    });
  });

  test("an account with two-factor codes asks for one", () async {
    final server = FakeServer(
      (c) => (c.body as Map).containsKey("code")
          ? (200, tokens())
          : (
              401,
              {
                "error": {"code": "second_factor_required", "message": "Code?"},
              },
            ),
    );
    final atlantis = make(server, MemoryStore());
    await expectLater(
      atlantis.signIn("river", "secret"),
      throwsA(isA<AtlantisException>().having((e) => e.needsCode, "", true)),
    );
    expect(atlantis.signedIn, false);
    await atlantis.signIn("river", "secret", code: " 123456 ");
    expect((server.calls.last.body as Map)["code"], "123456");
    expect(atlantis.signedIn, true);
  });

  test("a refresh token is used once, however many ask", () async {
    final server = FakeServer((_) => (200, tokens()));
    final store = MemoryStore("refresh-0");
    final atlantis = make(server, store);
    final all = await Future.wait([
      for (var i = 0; i < 5; i++) atlantis.accessToken(),
    ]);
    expect(all.toSet(), hasLength(1));
    expect(server.calls, hasLength(1));
    expect(store.token, "refresh-1");

    clock = now.add(const Duration(minutes: 20));
    await atlantis.accessToken();
    expect((server.calls.last.body as Map)["refresh_token"], "refresh-1");
  });

  test("a refused token is replaced before its time", () async {
    final server = FakeServer((_) => (200, tokens()));
    final atlantis = make(server, MemoryStore("refresh-0"));
    final first = await atlantis.accessToken();
    expect(await atlantis.accessToken(), first);
    expect(await atlantis.accessToken(not: first), isNot(first));
  });

  test("an ended session is forgotten", () async {
    final server = FakeServer(
      (_) => (
        401,
        {
          "error": {"code": "invalid_token", "message": "No."},
        },
      ),
    );
    final store = MemoryStore("refresh-0");
    var told = 0;
    final atlantis = make(server, store)..onSignedOut = () => told++;
    expect(await atlantis.accessToken(), null);
    expect((store.token, atlantis.signedIn, told), (null, false, 1));
  });

  test("a server that is down doesn't end the session", () async {
    final server = FakeServer((_) => (503, {}));
    final store = MemoryStore("refresh-0");
    final atlantis = make(server, store);
    await expectLater(
      atlantis.accessToken(),
      throwsA(isA<AtlantisException>().having((e) => e.isOffline, "", true)),
    );
    expect((store.token, atlantis.signedIn), ("refresh-0", true));
  });
}
