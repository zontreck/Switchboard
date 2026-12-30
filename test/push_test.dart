import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/settings_categories/notifications.dart';
import 'package:switchboard/push.dart';

import 'support.dart';

class _NoStore implements SessionStore {
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String? refreshToken) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel("switchboard/push");
  final native = <MethodCall>[];
  late FakeServer server;
  late Object? phone;
  late bool allowed, saves;

  setUp(() {
    native.clear();
    phone = {"platform": "android", "token": "t1", "sandbox": false};
    allowed = saves = true;
    server = FakeServer(
      (c) => (
        200,
        {
          "success": c.method != "PUT" || saves,
          "reason": saves ? "" : "E9F00",
          "path": c.uri.path,
          "type": c.method,
          "id": "11111111-1111-4111-8111-111111111111",
          if (c.method == "GET")
            "data": {
              "ios": false,
              "android": {"project_id": "p", "sender_id": "42"},
              "alerts": false,
              "updates": true,
              "requests": true,
              "fronts": true,
              "share_fronts": false,
            },
        },
      ),
    );
    NetworkInterface.dio = server.dio;
    Atlantis.A = Atlantis(store: _NoStore());
    Push.A = Push();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          native.add(call);
          return switch (call.method) {
            "signUp" => phone,
            "allowed" => allowed,
            _ => null,
          };
        });
  });

  List<String> asked() => [
    for (final c in server.calls) "${c.method} ${c.uri.path}",
  ];

  Future<void> on(TargetPlatform platform, Future<void> Function() run) async {
    debugDefaultTargetPlatformOverride = platform;
    try {
      await run();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  test("a phone signs up, and is forgotten when signing out", () async {
    await on(TargetPlatform.android, () async {
      await Push.A.signUp();
      expect(native.single.arguments, {"project_id": "p", "sender_id": "42"});
      expect(server.calls.last.body, phone);
      expect(Push.A.signedUp, isTrue);
      await Push.A.leave();
      await Push.A.signOff();
      expect(asked(), [
        "GET /push",
        "POST /push/devices",
        "DELETE /push/devices",
      ]);
      expect(server.calls.last.body, {"token": "t1"});
      expect(native.last.method, "signOff");
    });
  });

  test("signing out isn't undone by a sign-up under way", () async {
    await on(TargetPlatform.android, () async {
      final up = Push.A.signUp();
      await Push.A.leave();
      await up;
      expect(Push.A.signedUp, isFalse);
      expect(asked(), isNot(contains("POST /push/devices")));
      await Future.wait([Push.A.signUp(), Push.A.signUp()]);
      expect(asked().where((c) => c.startsWith("POST")), hasLength(1));
    });
  });

  test("not without permission, a server that can, or a phone", () async {
    phone = null;
    await on(TargetPlatform.android, Push.A.signUp);
    expect(asked(), ["GET /push"]);
    await on(TargetPlatform.iOS, Push.A.signUp);
    expect(native, hasLength(1));
    server.calls.clear();
    await on(TargetPlatform.macOS, Push.A.signUp);
    expect(asked(), isEmpty);
  });

  testWidgets("the switches", (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    allowed = false;
    tester.view.physicalSize = const Size(1200, 4000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: NotificationSettings()));
    await tester.pumpAndSettle();
    expect(find.text("Not allowed"), findsOneWidget);
    bool isOn(String title) => tester
        .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, title))
        .value;
    expect((isOn("System alerts"), isOn("App updates")), (false, true));
    expect(isOn("Friend requests"), isTrue);
    expect(isOn("Friends' front changes"), isTrue);
    expect(isOn("Tell friends about yours"), isFalse);

    for (final (title, key) in [
      ("System alerts", "alerts"),
      ("Tell friends about yours", "share_fronts"),
    ]) {
      await tester.ensureVisible(find.text(title));
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(server.calls.last.body, {key: true});
      expect(isOn(title), isTrue);
    }

    saves = false;
    await tester.ensureVisible(find.text("App updates"));
    await tester.tap(find.text("App updates"));
    await tester.pumpAndSettle();
    expect(server.calls.last.body, {"updates": false});
    expect(isOn("App updates"), isTrue);
    expect(find.textContaining("E9F00"), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("a computer can change them, too", (tester) async {
    tester.view.physicalSize = const Size(1200, 4000);
    addTearDown(tester.view.reset);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await tester.pumpWidget(const MaterialApp(home: NotificationSettings()));
    await tester.pumpAndSettle();
    expect(find.textContaining("Notifications come to iPhones"), findsOne);
    expect(find.text("Friend requests"), findsOne);
    expect(native.where((c) => c.method == "signUp"), isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });
}
