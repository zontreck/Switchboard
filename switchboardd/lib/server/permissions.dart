import 'dart:convert';

import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/payloads.dart';
import 'package:switchboardd/server/context.dart';

/// What groups can allow or refuse. A field that somebody made has its ID as
/// its permission; the fields that everybody has are among these.
class Permission {
  /// That an alter exists. Without it, nothing else about them is shown.
  static const visible = "visible";
  static const name = "name";
  static const avatar = "avatar";
  static const banner = "banner";

  /// Behind their page.
  static const background = "background";

  /// Whether, and since when, they are fronting.
  static const front = "front";
  static const description = "description";
  static const color = "color";
  static const pronouns = "pronouns";

  /// How many alters there are.
  static const count = "count";

  /// What is behind the app.
  static const appBackground = "app_background";

  /// What they wrote about their whole system.
  static const bio = "bio";

  /// These aren't about a single alter.
  static const ofSystem = {count, appBackground, bio};

  static const ofAlters = {
    visible,
    name,
    avatar,
    banner,
    background,
    front,
    description,
    color,
    pronouns,
  };

  /// The permission for a field, or null if there is none.
  static String? ofField(ServerField field) => switch (field.fieldType) {
    ServerFieldType.Description => description,
    ServerFieldType.ColorSys => color,
    ServerFieldType.Pronouns => pronouns,
    final type when type.value() < 0 => null,
    _ => field.fieldID.toString(),
  };
}

/// True allows and false refuses. What isn't in it is left to the next group.
typedef Rules = Map<String, bool>;

enum GroupKind {
  custom,

  /// What new friends get.
  friends,

  /// Everybody who is signed in. It also counts for friends, after all others.
  everyone;

  static GroupKind of(int index) =>
      index >= 0 && index < values.length ? values[index] : custom;
}

const int maxPermissionGroups = 100;
const int maxGroupName = 100;

class PermissionGroup {
  final String id;
  final GroupKind kind;
  String name;

  /// For all alters.
  final Rules all;

  /// For single ones, by their ID. In the same group, these come before [all].
  final Map<String, Rules> alters;

  PermissionGroup({
    required this.id,
    required this.kind,
    required this.name,
    Rules? all,
    Map<String, Rules>? alters,
  }) : all = all ?? {},
       alters = alters ?? {};

  /// As everybody has them until they change something. Friends see who there
  /// is. What people made fields for can be anything, so those start hidden,
  /// and so does who is fronting.
  factory PermissionGroup.initial(UUID user, GroupKind kind) => PermissionGroup(
    id: UUID.v5(user, "permissions:${kind.name}").toString(),
    kind: kind,
    name: kind == GroupKind.friends ? "Friends" : "Everyone",
    all: {
      if (kind == GroupKind.friends)
        for (final p in const [
          Permission.visible,
          Permission.name,
          Permission.avatar,
          Permission.banner,
          Permission.background,
          Permission.description,
          Permission.color,
          Permission.pronouns,
          Permission.count,
          Permission.appBackground,
          Permission.bio,
        ])
          p: true,
    },
  );

  factory PermissionGroup.fromRow(Map<String, dynamic> row) {
    final rules = json.decode(dbString(row['Rules'], "{}")) as Map;
    Rules read(Object? js) => {
      for (final e in (js as Map? ?? const {}).entries)
        if (e.value is bool) "${e.key}": e.value as bool,
    };
    return PermissionGroup(
      id: dbString(row['ID']),
      kind: GroupKind.of(dbInt(row['Kind'])),
      name: dbString(row['Name']),
      all: read(rules['all']),
      alters: {
        for (final e in (rules['alters'] as Map? ?? const {}).entries)
          "${e.key}": read(e.value),
      },
    );
  }

  String get rules => json.encode({"all": all, "alters": alters});

  Map<String, dynamic> toJson() => {
    "id": id,
    "kind": kind.name,
    "name": name,
    "all": all,
    "alters": alters,
  };

  /// Whether it allows [permission] for [alter], or null if it doesn't say.
  bool? says(String permission, String? alter) =>
      alters[alter]?[permission] ?? all[permission];
}

/// Decides what somebody may see, by asking their groups in order. The first
/// one that says something is right, and without any, it is hidden.
class Viewer {
  final List<PermissionGroup> _groups;
  Viewer(this._groups);

  bool may(String permission, {String? alter}) =>
      _groups.map((g) => g.says(permission, alter)).nonNulls.firstOrNull ??
      false;

  bool sees(String alter) => may(Permission.visible, alter: alter);

  /// Whether [alter] itself was hidden, and not only all alters. Whoever is
  /// hidden like this isn't counted either, or the number would give them away.
  bool hides(String alter) {
    for (final g in _groups) {
      if (g.says(Permission.visible, alter) case final said?) {
        return !said && g.alters[alter]?[Permission.visible] != null;
      }
    }
    return false;
  }
}

Future<void> savePermissionGroup(
  MySQLConnection conn,
  UUID user,
  PermissionGroup group,
  int order,
) => conn.execute(
  "INSERT INTO `PermissionGroups` (`ID`, `User`, `Kind`, `Name`, `Rules`, `SortOrder`) "
  "VALUES (:id, :user, :kind, :name, :rules, :order) "
  // Never somebody else's, even if the ID were the same.
  "ON DUPLICATE KEY UPDATE `Name` = IF(`User` = VALUES(`User`), VALUES(`Name`), `Name`), "
  "`Rules` = IF(`User` = VALUES(`User`), VALUES(`Rules`), `Rules`);",
  {
    "id": group.id,
    "user": user.toString(),
    "kind": group.kind.index,
    "name": group.name,
    "rules": group.rules,
    "order": order,
  },
);

/// All groups of [user], first the two that everybody has. With [lock], nobody
/// else can change them until the transaction is over.
Future<List<PermissionGroup>> permissionGroups(
  MySQLConnection conn,
  UUID user, {
  bool lock = false,
}) async {
  Future<List<PermissionGroup>> read() async {
    final res = await conn.execute(
      "SELECT * FROM `PermissionGroups` WHERE `User` = :user "
      "ORDER BY `Kind` = 0, `Kind`, `SortOrder`, `ID`${lock ? " FOR UPDATE" : ""};",
      {"user": user.toString()},
    );
    return [for (final r in res.rows) PermissionGroup.fromRow(r.assoc())];
  }

  var groups = await read();
  final missing = {GroupKind.friends, GroupKind.everyone}
    ..removeAll([for (final g in groups) g.kind]);
  if (missing.isEmpty) return groups;
  for (final kind in missing) {
    final group = PermissionGroup.initial(user, kind);
    // Somebody else may be doing the same at the moment.
    await conn.execute(
      "INSERT IGNORE INTO `PermissionGroups` (`ID`, `User`, `Kind`, `Name`, `Rules`) "
      "VALUES (:id, :user, :kind, :name, :rules);",
      {
        "id": group.id,
        "user": user.toString(),
        "kind": kind.index,
        "name": group.name,
        "rules": group.rules,
      },
    );
  }
  return read();
}

/// The IDs in a column of them. Those of groups that are gone can be in it.
List<String> groupList(dynamic column) {
  final text = dbString(column);
  return text.isEmpty ? [] : [for (final g in json.decode(text) as List) "$g"];
}

/// The groups of [ids] in that order, and then Everyone.
List<PermissionGroup> ranked(List<PermissionGroup> all, Iterable<String> ids) {
  final byId = {
    for (final g in all)
      if (g.kind != GroupKind.everyone) g.id: g,
  };
  return [
    for (final id in ids) ?byId[id],
    for (final g in all)
      if (g.kind == GroupKind.everyone) g,
  ];
}

/// Reads rules from a request. [T] is `bool` for all there are, or `bool?` for
/// changes, where null takes one away.
Map<String, T> readRules<T>(
  dynamic js,
  bool Function(String permission) known,
) {
  if (js == null) return {};
  if (js is! Map) throw RequestError(ServerErrorCodes.error_bad_request);
  return {
    for (final e in js.entries)
      "${e.key}": known("${e.key}") && e.value is T
          ? e.value as T
          : throw RequestError(ServerErrorCodes.error_bad_request),
  };
}

String permissionGroupName(dynamic value) {
  final name = jsString(value)?.trim() ?? "";
  if (name.isEmpty || name.length > maxGroupName) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  return name;
}
