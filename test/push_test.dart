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
              "switchboard": true,
              "system": false,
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
    await tester.pumpWidget(const MaterialApp(home: NotificationSettings()));
    await tester.pumpAndSettle();
    expect(find.text("Not allowed"), findsOneWidget);
    bool isOn(String title) => tester
        .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, title))
        .value;
    expect((isOn("Switchboard"), isOn("System-wide")), (true, false));

    await tester.tap(find.text("System-wide"));
    await tester.pumpAndSettle();
    expect(server.calls.last.body, {"switchboard": true, "system": true});
    expect(isOn("System-wide"), isTrue);

    saves = false;
    await tester.tap(find.text("Switchboard"));
    await tester.pumpAndSettle();
    expect(isOn("Switchboard"), isTrue);
    expect(find.text("Not saved (E9F00)."), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });
}
