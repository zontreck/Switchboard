import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/friends.dart';
import 'package:switchboard/pages/permissions.dart';
import 'package:switchboard/pages/person.dart';
import 'package:switchboard/pages/settings_categories/account.dart';
import 'package:switchboard/pages/settings_categories/bio.dart';
import 'package:switchboard/pages/settings_categories/notifications.dart';
import 'package:switchboard/pages/shared_system.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/network.dart';

import 'support.dart';

String id(int n) => "00000000-0000-4000-8000-${"$n".padLeft(12, "0")}";

void main() {
  final me = id(1), gil = id(2), hug = id(3), ida = id(4), jo = id(5);
  final one = id(11), two = id(12), role = id(21);
  late Map<String, List<Map<String, dynamic>>> friends;
  late List<Map<String, dynamic>> groups;
  late FakeServer server;
  late bool old;

  /// The friend shows nothing.
  var empty = false;
  String? bio;

  Map<String, dynamic> alter(String id, String? name) => {
    "id": id,
    "user": me,
    "name": name,
    "avatar_url": "",
    "banner_url": "",
  };
  final fields = [
    {"id": id(20), "name": "Description", "type": -1, "order": 0},
    {"id": role, "name": "Role", "type": 0, "order": 1},
  ];

  setUp(() {
    old = empty = false;
    bio = null;
    friends = {
      "friends": [
        {
          "id": gil,
          "name": "gil",
          "since": 1,
          "groups": [id(31), id(33)],
          "tell_front": true,
          "hear_front": false,
        },
      ],
      "incoming": [
        {"id": hug, "name": "hug", "sent": 1},
      ],
      "outgoing": [],
      "imported": [
        {
          "id": ida,
          "name": "ida",
          "groups": [id(33)],
        },
      ],
    };
    groups = [
      for (final (i, kind, name) in [
        (31, "friends", "Friends"),
        (32, "everyone", "Everyone"),
        (33, "custom", "Close"),
      ])
        {
          "id": id(i),
          "kind": kind,
          "name": name,
          "all": <String, dynamic>{if (i == 31) "visible": true},
          "alters": <String, dynamic>{},
        },
    ];
    server = FakeServer((c) {
      if (old) return (400, "Invalid Request");
      final path = c.uri.path;
      final body = c.body is Map ? c.body as Map : const {};
      Object? data;
      var reason = "";
      if (path == "/friends" && c.method == "GET") {
        data = friends;
      } else if (path == "/push") {
        data = {"ios": true, "fronts": true, "share_fronts": false};
      } else if (path == "/friends") {
        data = {"state": body["id"] == hug ? "friends" : "sent"};
      } else if (path.startsWith("/friends/")) {
        if (c.method == "DELETE" && body["from"] == "friends") {
          friends["friends"]!.removeWhere((f) => path.endsWith(f["id"]));
        }
        for (final key in ["tell_front", "hear_front"]) {
          if (body.containsKey(key)) friends["friends"]![0][key] = body[key];
        }
        if (body["groups"] case final List now) {
          friends["friends"]![0]["groups"] = now;
        }
      } else if (path == "/user") {
        data = {
          "id": me,
          "user": "me",
          "level": 0,
          "alter_count": 5,
          "counted_alters": 3,
          "bio": ?bio,
          "fields": [],
        };
      } else if (path == "/user/jo") {
        data = {
          "id": jo,
          "user": "jo",
          "level": 0,
          "alter_count": 0,
          "fields": [],
        };
      } else if (path.startsWith("/user/")) {
        reason = "E1A00";
      } else if (path == "/groups") {
        data = groups;
      } else if (path.startsWith("/groups/")) {
        final group = groups.firstWhere((g) => path.endsWith(g["id"]));
        void put(Map<String, dynamic> rules, Map changes) => changes.forEach(
          (k, v) => v == null ? rules.remove(k) : rules["$k"] = v,
        );
        put(group["all"], body["all"] as Map? ?? const {});
        (body["alters"] as Map? ?? const {}).forEach((alter, changes) {
          final alters = group["alters"] as Map<String, dynamic>;
          if (changes == null) {
            alters.remove(alter);
          } else {
            put(alters["$alter"] ??= <String, dynamic>{}, changes);
          }
        });
        data = group;
      } else if (path == "/fields") {
        data = fields;
      } else if (path == "/alters") {
        data = {
          "alters": [
            for (final (id, name) in [(one, "One"), (two, "Two")])
              {
                ...alter(id, name),
                "fields": base64.encode(utf8.encode('{"A":[]}')),
                "subid": 0,
                "parent": null,
                "flags": 0,
              },
          ],
          "count": 2,
          "total": 2,
          "done": true,
        };
      } else if (path == "/shared") {
        final second = c.uri.queryParameters["skip"] == "1";
        data = {
          "id": gil,
          "name": "gil",
          "count": 7,
          "fields": fields,
          "bio": empty ? null : "We are **five**",
          "alters": [
            if (!empty)
              {
                ...second ? alter(two, null) : alter(one, "One"),
                "front": second ? null : 100,
                "fields": [
                  {
                    "id": role,
                    "value": {"type": 0, "data": "host"},
                  },
                ],
              },
          ],
          "next": second || empty ? null : 1,
        };
      }
      return (
        200,
        {
          "success": reason.isEmpty,
          "reason": reason,
          "data": data,
          "id": "",
          "path": path,
          "type": c.method,
        },
      );
    });
    NetworkInterface.dio = server.dio;
    NetworkCaches.registry.clear();
    Atlantis.A = Atlantis(store: MemoryStore(null));
    MemoryState.A.currentUser.ID = UUID.parse(me);
  });

  Future<void> open(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(1200, 6000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(localizationsDelegates: widgetPackages, home: page),
    );
    await tester.pumpAndSettle();
  }

  Finder inRow(String text, Finder what) =>
      find.descendant(of: find.widgetWithText(ListTile, text), matching: what);
  Call last(String method) => server.calls.lastWhere((c) => c.method == method);

  testWidgets("requests are answered and sent, with pictures", (tester) async {
    await open(tester, const FriendsPage());
    expect(find.text("Friends Found In Import Data"), findsOneWidget);
    expect(find.text("Friends, Close"), findsOneWidget);
    final pictures = [
      for (final p in tester.widgetList<PersonImage>(find.byType(PersonImage)))
        p.address,
    ];
    expect(pictures, [
      for (final p in [hug, gil, ida]) Atlantis.pictureOf(p),
    ]);

    await tester.tap(inRow("hug", find.text("Accept")));
    await tester.pumpAndSettle();
    expect(last("POST").body, {"id": hug});
    await tester.tap(inRow("ida", find.text("Send request")));
    await tester.pumpAndSettle();
    expect(last("POST").body, {"id": ida});
    await tester.tap(inRow("ida", find.byTooltip("Remove")));
    await tester.pumpAndSettle();
    expect(last("DELETE").body, {"from": "imported"});
  });

  testWidgets("employees have a seal, and nobody else", (tester) async {
    friends["friends"]!.add({
      "id": jo,
      "name": "jo",
      "employee": true,
      "since": 1,
      "groups": [],
    });
    friends["incoming"]![0]["employee"] = true;
    await open(tester, const FriendsPage());
    final seal = find.byTooltip("Astara employee");
    expect(seal, findsNWidgets(2));
    for (final (name, employee) in [
      ("gil", false),
      ("jo", true),
      ("hug", true),
    ]) {
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.textContaining(RegExp("^$name")),
            matching: find.byType(ListTile),
          ),
          matching: seal,
        ),
        employee ? findsOneWidget : findsNothing,
        reason: name,
      );
    }
  });

  testWidgets("somebody is looked up before they are asked", (tester) async {
    await open(tester, const FriendsPage());
    await tester.enterText(find.byType(TextField), "nobody");
    await tester.pump();
    await tester.tap(find.text("Search"));
    await tester.pumpAndSettle();
    expect(find.textContaining("Nobody on Switchboard"), findsOneWidget);
    expect(find.text("None of your friends are called that."), findsOneWidget);

    await tester.enterText(find.byType(TextField), "jo");
    await tester.pump();
    await tester.tap(find.text("Search"));
    await tester.pumpAndSettle();
    expect(inRow("jo", find.byType(PersonImage)), findsOneWidget);
    await tester.tap(inRow("jo", find.text("Send request")));
    await tester.pumpAndSettle();
    expect(last("POST").body, {"name": "jo"});
  });

  testWidgets("a friend's system shows all pages, and only what it may", (
    tester,
  ) async {
    await open(tester, const FriendsPage());
    await tester.tap(find.text("gil"));
    await tester.pumpAndSettle();
    expect(find.byType(PersonImage), findsWidgets);
    expect(find.text("gil"), findsOneWidget);
    expect(find.text("7 alters"), findsOneWidget);
    expect(find.textContaining("five", findRichText: true), findsOneWidget);
    // Only who may be seen fronting. The other one could be, too.
    await tester.tap(find.text("Who's fronting"));
    await tester.pumpAndSettle();
    expect(find.textContaining("aren't listed"), findsOneWidget);
    expect(find.text("One"), findsOneWidget);
    expect(find.text("Name hidden"), findsNothing);
    expect(find.textContaining("Fronting for"), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text("View alters"));
    await tester.pumpAndSettle();
    expect(find.text("Name hidden"), findsOneWidget);
    expect(find.textContaining("Fronting for"), findsOneWidget);
    double y(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(y("Fronting"), lessThan(y("One")));
    expect(y("One"), lessThan(y("Other alters")));
    expect(y("Other alters"), lessThan(y("Name hidden")));
    await tester.tap(find.text("Name hidden"));
    await tester.pumpAndSettle();
    expect(find.text("host"), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("each friend can be turned on and off, both ways", (
    tester,
  ) async {
    bool isOn(String title) => tester
        .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, title))
        .value;
    Future<void> check() async {
      expect(isOn("Tell me about their front"), isFalse);
      expect(isOn("Tell them about mine"), isTrue);
      // Only the second one is turned off for everybody.
      expect(find.textContaining("Turned off for all friends"), findsOneWidget);
      expect(find.text("If gil shares it with you"), findsOneWidget);
      await tester.tap(find.text("Tell me about their front"));
      await tester.pumpAndSettle();
      expect(last("PATCH").uri.path, "/friends/$gil");
      expect(last("PATCH").body, {"hear_front": true});
      await tester.tap(find.text("Tell them about mine"));
      await tester.pumpAndSettle();
      expect(last("PATCH").body, {"tell_front": false});
      expect(isOn("Tell me about their front"), isTrue);
      expect(isOn("Tell them about mine"), isFalse);
    }

    await open(tester, const FriendsPage());
    await tester.tap(find.text("gil"));
    await tester.pumpAndSettle();
    await check();
    // It is still so when the profile is opened again.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text("gil"));
    await tester.pumpAndSettle();
    expect(isOn("Tell me about their front"), isTrue);
    expect(isOn("Tell them about mine"), isFalse);
    friends["friends"]![0].addAll({"tell_front": true, "hear_front": false});
    await tester.pumpWidget(const SizedBox());
    server.calls.clear();
    await open(tester, const FrontNewsPage());
    expect(server.calls.map((c) => c.uri.path), ["/push", "/friends"]);
    await check();
    // The preview of one's own profile has none.
    await open(tester, SharedSystemPage(person: ownPerson, groups: const []));
    expect(find.text("Tell them about mine"), findsNothing);
  });

  testWidgets("a profile without a bio, or anybody in it", (tester) async {
    empty = true;
    await open(tester, const FriendsPage());
    await tester.tap(find.text("gil"));
    await tester.pumpAndSettle();
    expect(find.text("About"), findsNothing);
    expect(find.text("Nobody that you can see"), findsOneWidget);
    expect(find.text("gil doesn't show you any"), findsOneWidget);
    await tester.tap(find.text("Who's fronting"));
    await tester.pumpAndSettle();
    expect(find.text("Nobody that you can see is fronting."), findsOneWidget);
  });

  testWidgets("a bio is written, and asks before it is lost", (tester) async {
    bio = "Old";
    await open(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => const BioPage()),
          ),
          child: const Text("Go"),
        ),
      ),
    );
    await tester.tap(find.text("Go"));
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    final save = find.widgetWithText(FilledButton, "Save");
    bool can() => tester.widget<FilledButton>(save).onPressed != null;
    expect(tester.widget<TextField>(field).controller!.text, "Old");
    expect(can(), isFalse);
    await tester.enterText(field, "a" * 10001);
    await tester.pumpAndSettle();
    expect(find.text("This is too long"), findsOneWidget);
    expect(can(), isFalse);
    await tester.enterText(field, " We are **five** ");
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text("Leave without saving?"), findsOneWidget);
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
      (last("PUT").uri.path, last("PUT").body["bio"]),
      ("/bio", "We are **five**"),
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text("Go"), findsOneWidget);
  });

  testWidgets("swiping right removes a friend, once it is confirmed", (
    tester,
  ) async {
    await open(tester, const FriendsPage());
    Future<void> swipe(double by) async {
      await tester.drag(find.text("gil"), Offset(by, 0));
      await tester.pumpAndSettle();
    }

    Iterable<Call> removed() => server.calls.where((c) => c.method == "DELETE");

    await swipe(-900);
    expect(find.text("Remove gil?"), findsNothing);

    await swipe(900);
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();
    expect(removed(), isEmpty);
    expect(find.text("gil"), findsOneWidget);

    await swipe(900);
    await tester.tap(find.widgetWithText(FilledButton, "Remove"));
    await tester.pumpAndSettle();
    expect(removed().single.uri.path, "/friends/$gil");
    expect(removed().single.body, {"from": "friends"});
    expect(find.text("gil"), findsNothing);
  });

  testWidgets("a friend's groups can be added and taken away", (tester) async {
    await open(tester, const FriendsPage());
    await tester.tap(inRow("gil", find.byTooltip("What they can see")));
    await tester.pumpAndSettle();
    await tester.tap(inRow("Friends", find.byTooltip("Take away")));
    await tester.pumpAndSettle();
    expect(friends["friends"]![0]["groups"], [id(33)]);
    await tester.tap(find.text("Friends"));
    await tester.pumpAndSettle();
    expect(friends["friends"]![0]["groups"], [id(33), id(31)]);

    final handle = inRow("Friends", find.byIcon(Icons.drag_handle));
    await tester.timedDrag(
      handle,
      const Offset(0, -120),
      const Duration(milliseconds: 500),
    );
    await tester.pumpAndSettle();
    expect(friends["friends"]![0]["groups"], [id(31), id(33)]);
  });

  testWidgets("every field can be allowed, also for a single alter", (
    tester,
  ) async {
    await open(tester, AccessGroupPage(id: id(33)));
    tester.view.physicalSize = const Size(1200, 7200);
    await tester.pump();
    await tester.tap(inRow("Role", find.byIcon(Icons.check)));
    await tester.pumpAndSettle();
    await tester.tap(inRow("Name", find.byIcon(Icons.close)));
    await tester.pumpAndSettle();
    expect(groups[2]["all"], {role: true, "name": false});
    await tester.tap(inRow("Role", find.byIcon(Icons.remove)));
    await tester.pumpAndSettle();
    expect(groups[2]["all"], {"name": false});

    await tester.tap(find.text("Choose an alter"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Two"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Only the avatar, without a name"));
    await tester.pumpAndSettle();
    final rules = groups[2]["alters"][two] as Map;
    expect(
      [
        for (final e in rules.entries)
          if (e.value) e.key,
      ],
      ["visible", "avatar"],
    );
    expect(rules[role], false);
    await tester.tap(find.text("Hidden completely"));
    await tester.pumpAndSettle();
    expect(groups[2]["alters"], {
      two: {"visible": false},
    });
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(inRow("Two", find.text("Hidden completely")), findsOneWidget);
  });

  testWidgets("the account page says how many alters there are", (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await open(tester, const AccountSettings());
    expect(find.text("5 alters"), findsOneWidget);
    expect(find.textContaining("see 3"), findsOneWidget);
    expect(find.text("Add a profile picture"), findsOneWidget);
  });

  testWidgets("an older server says so", (tester) async {
    old = true;
    await open(tester, const FriendsPage());
    expect(find.textContaining("older than the app"), findsOneWidget);
  });

  test("the picture is that of the Atlantis account", () async {
    Object? picture;
    final atlantis = Atlantis(
      store: MemoryStore("r"),
      dio: FakeServer((c) {
        if (c.uri.path == "/auth/refresh") {
          return (200, {"access_token": "a.b.c", "refresh_token": "r"});
        }
        if (c.uri.path == "/auth/me/picture") {
          picture = c.method == "PUT" ? "/auth/accounts/x/picture?v=1" : null;
        }
        return (
          200,
          {
            "account": {"picture": picture},
          },
        );
      }).dio,
    );
    await atlantis.setPicture(utf8.encode("x"));
    expect(atlantis.picture.value, "$ATLANTIS_URL/auth/accounts/x/picture?v=1");
    await atlantis.setPicture(null);
    expect(atlantis.picture.value, null);
  });

  test("the lowest folder decides who is counted", () {
    AlterGroup folder(String id, String? parent, bool? counted) => AlterGroup(
      kind: GroupKind.folder,
      id: id,
      name: id,
      parent: parent,
      counted: counted,
    );
    final all = Organization(
      folders: [
        folder("top", null, false),
        folder("on", "top", true),
        folder("open", "top", null),
        AlterGroup(kind: GroupKind.tag, id: "out", name: "t", counted: false),
      ],
    );
    expect(
      [
        for (final ids in [
          <String>{},
          {"top"},
          {"on"},
          {"open"},
          {"top", "on"},
          {"on", "open"},
          {"on", "out"},
        ])
          all.leavesOut(ids),
      ],
      [false, true, false, true, false, true, true],
    );
  });
}
