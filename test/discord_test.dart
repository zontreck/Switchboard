import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/settings_categories/discord.dart';
import 'package:switchboard/pages/settings_categories/system_tag.dart';

import 'support.dart';

void main() {
  late Map<String, dynamic> settings;
  late bool old;
  late FakeServer server;

  setUp(() {
    settings = {"tag": "", "tag_on": true, "show_pronouns": false};
    old = false;
    server = FakeServer((c) {
      Object? data;
      var reason = "";
      if (c.uri.path == "/discord") {
        data = [
          {"discord_id": "5", "discord_name": "ann", "proxy_mode": "tags"},
        ];
      } else if (old) {
        reason = "E1A04";
      } else {
        if (c.method == "PATCH") settings.addAll(c.body as Map<String, dynamic>);
        data = settings;
      }
      return (200, {"success": reason.isEmpty, "reason": reason, "data": data});
    });
    NetworkInterface.dio = server.dio;
    Atlantis.A = Atlantis(store: MemoryStore(null));
  });

  Future<void> open(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: page,
        routes: {"/settings/account/tag": (_) => const SystemTagPage()},
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets("the system tag is set, and turned off without losing it", (
    tester,
  ) async {
    settings["show_pronouns"] = true;
    await open(tester, const SystemTagPage());
    expect(find.text("Tara (She/they)"), findsOneWidget);

    await tester.enterText(find.byType(TextField), " tagtag tag tag 🦊 ");
    await tester.pump();
    expect(find.text("Tara (She/they) tagtag tag tag 🦊"), findsOneWidget);
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    expect(settings["tag"], "tagtag tag tag 🦊");

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect((settings["tag"], settings["tag_on"]), ("tagtag tag tag 🦊", false));
    expect(find.text("Tara (She/they)"), findsOneWidget);

    await tester.enterText(find.byType(TextField), "x" * 61);
    await tester.pump();
    expect(find.textContaining("too long"), findsOneWidget);
    final save = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(save.onPressed, isNull);
  });

  testWidgets("pronouns are turned on with the Discord settings", (
    tester,
  ) async {
    settings["tag"] = "🦊";
    await open(tester, const DiscordPage());
    expect(find.text("Tara 🦊"), findsOneWidget);
    await tester.tap(find.text("Show pronouns"));
    await tester.pumpAndSettle();
    expect(settings, {"tag": "🦊", "tag_on": true, "show_pronouns": true});
    expect(find.text("Tara (She/they) 🦊"), findsOneWidget);
    await tester.tap(find.text("System tag"));
    await tester.pumpAndSettle();
    expect(find.byType(SystemTagPage), findsOneWidget);
  });

  testWidgets("an older server has only the rest", (tester) async {
    old = true;
    await open(tester, const DiscordPage());
    expect(find.text("ann"), findsOneWidget);
    expect(find.text("Show pronouns"), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await open(tester, const SystemTagPage());
    expect(find.textContaining("doesn't have these settings"), findsOneWidget);
  });
}
