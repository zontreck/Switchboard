import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboardd/background.dart';
import 'package:switchboardd/payloads.dart';

/// Something that permission groups can allow or refuse, by the name that the
/// server has for it. A field that somebody made goes by its ID.
class Permission {
  static const visible = "visible";
  static const name = "name";
  static const avatar = "avatar";
  static const front = "front";
  static const count = "count";

  final String id;
  final String label;
  final String? hint;
  const Permission(this.id, this.label, [this.hint]);

  static const _first = [
    Permission(
      visible,
      "See the alter",
      "Without this, nobody can tell that they exist",
    ),
    Permission(name, "Name"),
    Permission(avatar, "Avatar"),
    Permission("banner", "Banner"),
    Permission("background", "Background", "Behind their page"),
    Permission(front, "Fronting", "Whether they front, and since when"),
  ];

  static const alterCount = Permission(
    count,
    "Number of alters",
    "Only of those that you count",
  );

  static const bio = Permission(
    "bio",
    "Your bio",
    "What you wrote about your system",
  );

  static const appBackground = Permission(
    "app_background",
    "Your background",
    "The one of the app, behind your system",
  );

  /// These aren't about single alters.
  static const ofSystem = [alterCount, bio, appBackground];

  /// All there are for alters, with every field.
  static List<Permission> all(List<ServerField> fields) => [
    ..._first,
    for (final f in [
      ...fields,
    ]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)))
      if (_ofField(f) case final id?) Permission(id, f.fieldName),
  ];

  static String? _ofField(ServerField f) => switch (f.fieldType) {
    ServerFieldType.Description => "description",
    ServerFieldType.ColorSys => "color",
    ServerFieldType.Pronouns => "pronouns",
    final type when type.value() < 0 => null,
    _ => f.fieldID.toString(),
  };
}

/// True allows and false refuses. What isn't in it is left to the next group.
typedef Rules = Map<String, bool>;

enum AccessKind { friends, everyone, custom }

/// What some people may see.
class AccessGroup {
  final String id;
  final AccessKind kind;
  final String name;

  /// For all alters.
  final Rules all;

  /// For single ones, by their ID. These come before [all].
  final Map<String, Rules> alters;

  const AccessGroup({
    required this.id,
    this.kind = AccessKind.custom,
    required this.name,
    this.all = const {},
    this.alters = const {},
  });

  factory AccessGroup.fromJson(Map<String, dynamic> js) => AccessGroup(
    id: js['id'],
    kind: AccessKind.values.asNameMap()[js['kind']] ?? AccessKind.custom,
    name: js['name'],
    all: (js['all'] as Map).cast(),
    alters: {
      for (final e in (js['alters'] as Map).entries)
        "${e.key}": (e.value as Map).cast(),
    },
  );

  /// Whether [alter] is in it: whoever has this group sees them.
  bool shows(String alter) =>
      alters[alter]?[Permission.visible] ?? all[Permission.visible] ?? false;

  /// The rules to change for [alter] to be in it, or not to be.
  Map<String, bool?> putting(String alter, bool inside) {
    const visible = Permission.visible;
    final own = alters[alter] ?? const {};
    if (all[visible] == true) {
      // Everybody is in it, except for those who are kept out.
      return {visible: inside ? null : false};
    }
    if (inside) {
      return {
        visible: true,
        // Or there would be somebody without a name. The rest is as for others.
        for (final p in const [Permission.name, Permission.avatar])
          if ((own[p] ?? all[p]) == null) p: true,
      };
    }
    // What it allowed would still count where another group shows them. What it
    // refuses stays refused.
    return {
      visible: null,
      for (final e in own.entries)
        if (e.value) e.key: null,
    };
  }
}

/// A friend, or somebody who may become one.
class Person {
  final String id;
  final String name;

  /// Works for Astara Studios.
  final bool employee;

  /// The IDs of the groups that they have, the most important one first.
  final List<String> groups;

  /// Whether they are told when one's front changes, and whether one wants to be
  /// told of theirs. Null for whoever isn't a friend.
  final bool? tellFront, hearFront;
  const Person({
    required this.id,
    required this.name,
    this.employee = false,
    this.groups = const [],
    this.tellFront,
    this.hearFront,
  });

  factory Person.fromJson(Map<String, dynamic> js) => Person(
    id: js['id'],
    name: js['name'],
    employee: js['employee'] == true,
    groups: [for (final g in js['groups'] as List? ?? const []) "$g"],
    tellFront: js['tell_front'],
    hearFront: js['hear_front'],
  );
}

/// The lists that somebody can be in. The names are those of the server.
enum FriendList { friends, incoming, outgoing, imported }

class Friends {
  final Map<FriendList, List<Person>> _lists;
  const Friends(this._lists);

  factory Friends.fromJson(Map<String, dynamic> js) => Friends({
    for (final list in FriendList.values)
      list: [
        for (final p in js[list.name] as List? ?? const []) Person.fromJson(p),
      ],
  });

  List<Person> operator [](FriendList list) => _lists[list] ?? const [];
}

/// Somebody's system, as far as they show it.
class SharedSystem {
  final String id;
  final String name;

  /// Works for Astara Studios.
  final bool employee;

  /// How many alters they say there are, or null if they don't.
  final int? count;

  /// Behind their system, or null if they have none or don't show it.
  final Background? background;

  /// What they wrote about their system, or null if there is nothing or they
  /// don't show it.
  final String? bio;
  final SystemData system;

  /// The alters whose names aren't shown.
  final Set<String> nameless;

  SharedSystem({
    required this.id,
    required this.name,
    this.employee = false,
    this.count,
    this.background,
    this.bio,
    required this.system,
    this.nameless = const {},
  });

  static const hiddenName = "Name hidden";

  factory SharedSystem.fromPages(List<Map<String, dynamic>> pages) {
    final first = pages.first;
    final alters = [for (final p in pages) ...p['alters'] as List];
    return SharedSystem(
      id: first['id'],
      name: first['name'],
      employee: first['employee'] == true,
      count: first['count'],
      background: Background.read(first['background']),
      bio: first['bio'],
      nameless: {
        for (final a in alters)
          if (a['name'] == null) a['id'],
      },
      system: SystemData(
        employee: first['employee'] == true,
        fields: [
          for (final f in first['fields'] as List) ServerField.decode(f),
        ],
        fronting: {
          for (final a in alters)
            if (a['front'] case final int since)
              a['id']: Fronter(
                id: a['id'],
                front: Front(alterId: a['id'], start: since, end: 0),
              ),
        },
        alters: [
          for (final a in alters)
            Alter(
              id: UUID.parse(a['id']),
              user: UUID.parse(a['user']),
              name: a['name'] ?? hiddenName,
              avatarUrl: a['avatar_url'],
              bannerUrl: a['banner_url'],
              background: Background.read(a['background']),
              subid: 0,
              parent: UUID.ZERO,
              flags: 0,
              fields: ServerAlter.decodeFields(a['fields']),
              proxyName: "",
              proxies: [],
            ),
        ],
      ),
    );
  }
}
