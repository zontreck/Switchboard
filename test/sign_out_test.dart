import 'dart:async';

import 'package:dio/dio.dart' show ResponseBody;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/pages/settings_categories/account.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/theme.dart';

import 'support.dart';

/// Holds back the answers to one path until told otherwise.
class SlowServer extends FakeServer {
  final String path;
  final go = Completer<void>();
  SlowServer(this.path, super.answer);

  @override
  Future<ResponseBody> fetch(options, requestStream, cancelFuture) async {
    if (options.uri.path == path) await go.future;
    return super.fetch(options, requestStream, cancelFuture);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel("plugins.it_nomads.com/flutter_secure_storage");
  late Map<String, String> keychain;
  late bool mayDelete;
  const tokens = {"access_token": "a", "refresh_token": "new"};

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    keychain = {"atlantis_session": "old"};
    mayDelete = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final key = call.arguments["key"] as String;
          switch (call.method) {
            case "read":
              return keychain[key];
            case "write":
              keychain[key] = call.arguments["value"];
            case "delete":
              // As a Mac answers a build that didn't make it.
              if (!mayDelete) throw PlatformException(code: "-25244");
              keychain.remove(key);
          }
          return null;
        });
  });

  test("the session is gone, whether it may be deleted or not", () async {
    for (mayDelete in [true, false]) {
      keychain = {"atlantis_session": "old"};
      final server = FakeServer((_) => (200, tokens));
      final atlantis = Atlantis(dio: server.dio);
      expect(await atlantis.restore(), isTrue);
      await atlantis.signOut();
      expect(atlantis.signedIn, isFalse);
      expect(keychain.values, isNot(contains("old")));
      // As the login page does, which would sign in again.
      expect(await Atlantis(dio: server.dio).restore(), isFalse);
      await pumpEventQueue();
      expect(server.calls.single.uri.path, "/auth/logout");
    }
  });

  test("a renewal under way doesn't undo it", () async {
    final server = SlowServer("/auth/refresh", (_) => (200, tokens));
    final atlantis = Atlantis(dio: server.dio, store: MemoryStore("old"));
    final renewal = atlantis.accessToken();
    await pumpEventQueue();
    await atlantis.signOut();
    server.go.complete();
    expect(await renewal, isNull);
    expect(await atlantis.restore(), isFalse);
    await pumpEventQueue();
    expect([
      for (final c in server.calls)
        if (c.uri.path == "/auth/logout") c.body["refresh_token"],
    ], containsAll(["old", "new"]));
  });

  testWidgets("the button shows the login page, without waiting", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = SlowServer("/auth/logout", (_) => (200, tokens));
    Atlantis.A = Atlantis(dio: server.dio);
    await Atlantis.A.restore();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: getApplicationTheme(),
        localizationsDelegates: widgetPackages,
        routes: {"/login": (_) => const Text("Login page")},
        home: const AccountSettings(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text("Sign out"));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, "Sign out"));
    await tester.pumpAndSettle();
    expect(find.text("Login page"), findsOneWidget);
    expect(MemoryState.A.currentUser.ID.toString(), UUID.ZERO.toString());
    server.go.complete();
    // Lets that answer arrive, and the time limit of the request pass.
    await tester.pump(const Duration(minutes: 3));
  });
}
