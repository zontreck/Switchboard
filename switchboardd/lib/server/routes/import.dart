import 'dart:convert';

import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/payloads.dart';
import 'package:switchboardd/server/context.dart';
import 'package:switchboardd/server/routes/alter.dart';
import 'package:switchboardd/server/permissions.dart';
import 'package:switchboardd/server/routes/discord.dart';
import 'package:switchboardd/server/routes/friends.dart' show maxFriends;
import 'package:switchboardd/server/routes/organize.dart';
import 'package:switchboardd/server/routes/user.dart';

/// The newest version of the export format that this server knows.
const int EXPORT_VERSION = 1;

const int _maxFields = 1000;

/// What the columns can hold.
const int _maxInt = 0x7FFFFFFF;

Never _bad() => throw RequestError(ServerErrorCodes.error_bad_request);

String _id(dynamic value) => (jsUUID(value) ?? _bad()).toString();

int _int(dynamic value, {int min = -_maxInt - 1}) {
  if (value == null && min <= 0) return 0;
  if (value is! int || value < min || value > _maxInt) _bad();
  return value;
}

List<Map<String, dynamic>> _list(dynamic value, int max) {
  if (value == null) return const [];
  if (value is! List) _bad();
  if (value.length > max) throw RequestError(ServerErrorCodes.error_too_many);
  return [for (final e in value) e is Map<String, dynamic> ? e : _bad()];
}

/// Refuses two things with the same ID.
void _unique(Iterable<String> ids) {
  final seen = <String>{};
  if (!ids.every(seen.add)) _bad();
}

class _Field {
  final String id, name;
  final int type, order;
  _Field(Map<String, dynamic> js)
    : id = _id(js['id']),
      name = limitedText(js['name'], 255, nullable: false)!,
      type = _int(js['type']),
      order = _int(js['order']) {
    if (name.isEmpty) _bad();
  }
}

class _Alter {
  final String id, name, avatar, banner, proxyName, proxies;
  final String? parent, background;
  final int subid, flags;

  /// By the ID of the field.
  final Map<String, Map<String, dynamic>> fields;

  _Alter(Map<String, dynamic> js)
    : id = _id(js['id']),
      name = limitedText(js['name'], maxAlterName, nullable: false)!,
      avatar = imageReference(js['avatar']),
      banner = imageReference(js['banner']),
      background = backgroundColumn(js['background']),
      proxyName = limitedText(js['proxy_name'], maxProxyName) ?? "",
      proxies = encodeProxies(js['proxies']),
      parent = js['parent'] == null ? null : _id(js['parent']),
      subid = _int(js['subid']),
      flags = _int(js['flags']),
      fields = switch (js['fields']) {
        null => const {},
        final Map<String, dynamic> fields => {
          for (final MapEntry(:key, :value) in fields.entries)
            _id(key): value is Map<String, dynamic> ? value : _bad(),
        },
        _ => _bad(),
      };
}

class _Front {
  final String alter;
  final int start, end;
  _Front(Map<String, dynamic> js)
    : alter = _id(js['alter']),
      start = _int(js['start'], min: 0),
      end = _int(js['end'], min: 0) {
    if (end != 0 && end < start) _bad();
  }
}

class _Group {
  final String id, name, color, desc;
  final String? parent;
  final bool? counted;
  final List<String> alters;
  _Group(Map<String, dynamic> js)
    : id = _id(js['id']),
      name = groupName(js['name']),
      color = groupColor(js['color']),
      desc = groupDescription(js['desc']),
      parent = js['parent'] == null ? null : _id(js['parent']),
      counted = groupCounted(js['counted']),
      alters = switch (js['alters']) {
        null => const [],
        final List l when l.length <= maxAlters => [for (final a in l) _id(a)],
        _ => _bad(),
      } {
    _unique(alters);
  }
}

/// A permission group. Alters and fields in it go by their IDs in the file.
class _Rights {
  final String id, name;
  final GroupKind kind;
  final Rules all;
  final Map<String, Rules> alters;
  _Rights(Map<String, dynamic> js)
    : id = _id(js['id']),
      kind = GroupKind.values.asNameMap()[js['kind']] ?? _bad(),
      name = permissionGroupName(js['name']),
      all = readRules<bool>(
        js['all'],
        (p) => Permission.ofSystem.contains(p) || _known(p),
      ),
      alters = switch (js['alters']) {
        null => const {},
        final Map<String, dynamic> alters when alters.length <= maxAlters => {
          for (final MapEntry(:key, :value) in alters.entries)
            _id(key): readRules<bool>(value, _known),
        },
        _ => _bad(),
      };

  static bool _known(String p) =>
      Permission.ofAlters.contains(p) || jsUUID(p) != null;
}

/// Only who they are and which groups they had: nobody becomes a friend by this.
class _Friend {
  final String id, name;
  final List<String> groups;
  _Friend(Map<String, dynamic> js)
    : id = _id(js['id']),
      name = limitedText(js['name'], 255, nullable: false)!,
      groups = switch (js['groups']) {
        null => const [],
        final List l when l.length <= maxPermissionGroups => [
          for (final g in l) _id(g),
        ],
        _ => _bad(),
      } {
    _unique(groups);
  }
}

/// An export, checked in full before anything is changed.
class _Export {
  final List<_Field> fields;
  final List<_Alter> alters;
  final List<_Front> fronting;
  final List<_Group> folders;

  /// Older files have them apart. They become folders.
  final List<_Group> tags;

  /// Behind the app.
  final String? background;

  /// About the whole system.
  final String? bio;

  /// Null in files from before these were in them.
  final DiscordSettings? discord;

  /// The same.
  final List<_Rights>? rights;
  final List<_Friend> friends;

  _Export(Map<String, dynamic> js)
    : fields = [for (final f in _list(js['fields'], _maxFields)) _Field(f)],
      alters = [for (final a in _list(js['alters'], maxAlters)) _Alter(a)],
      fronting = [for (final f in _list(js['fronting'], 1 << 20)) _Front(f)],
      folders = _tree([
        for (final f in _list(js['folders'], maxGroups)) _Group(f),
      ]),
      tags = [for (final t in _list(js['tags'], maxGroups)) _Group(t)],
      background = backgroundColumn(js['background']),
      bio = bioColumn(js['bio']),
      discord = switch (js['discord']) {
        null => null,
        final Map<String, dynamic> settings => DiscordSettings.fromJson(
          settings,
        ),
        _ => _bad(),
      },
      rights = js['groups'] == null
          ? null
          : [
              for (final g in _list(js['groups'], maxPermissionGroups))
                _Rights(g),
            ],
      friends = [
        // Those who were imported before can be in it too.
        for (final f in _list(js['friends'], 2 * maxFriends)) _Friend(f),
      ] {
    if (js['format'] != "switchboard" || js['version'] is! int) _bad();
    if (js['version'] > EXPORT_VERSION || js['version'] < 1) _bad();
    _unique([for (final f in fields) f.id]);
    _unique([for (final a in alters) a.id]);
    _unique([for (final f in folders) f.id]);
    _unique([for (final t in tags) t.id]);
    if (tags.any((t) => t.parent != null)) _bad();
    _unique([for (final f in friends) f.id]);
    _unique([for (final g in rights ?? const <_Rights>[]) g.id]);
    _unique([
      for (final g in rights ?? const <_Rights>[])
        if (g.kind != GroupKind.custom) g.kind.name,
    ]);
  }

  /// The folders, each after the one it is in.
  static List<_Group> _tree(List<_Group> folders) {
    final ids = {for (final f in folders) f.id};
    final below = <String?, List<_Group>>{};
    for (final f in folders) {
      if (f.parent != null && !ids.contains(f.parent)) _bad();
      below.putIfAbsent(f.parent, () => []).add(f);
    }
    final sorted = [...?below[null]];
    for (var i = 0; i < sorted.length; i++) {
      sorted.addAll(below[sorted[i].id] ?? const []);
      if (sorted.length > folders.length) _bad();
    }
    if (sorted.length != folders.length) {
      throw RequestError(ServerErrorCodes.error_folder_cycle);
    }
    return sorted;
  }
}

/// Writes an [_Export] into an account, within one transaction.
class _Importer {
  final MySQLConnection conn;
  final UUID user;
  final bool replace;
  final _Export data;
  final Map<String, dynamic> _user;

  _Importer(this.conn, this.user, this.replace, this.data)
    : _user = {"user": user.toString()};

  /// The IDs of what somebody has, which never includes anybody else's.
  Future<Set<String>> _ids(String table, String owner) async {
    final res = await conn.execute(
      "SELECT `ID` FROM `$table` WHERE `$owner` = :user;",
      _user,
    );
    return {for (final r in res.rows) dbString(r.colByName('ID'))};
  }

  Future<int> _next(String table, String owner) async {
    final res = await conn.execute(
      "SELECT COALESCE(MAX(`SortOrder`) + 1, 0) AS n FROM `$table` WHERE `$owner` = :user;",
      _user,
    );
    return dbInt(res.rows.first.colByName('n'));
  }

  /// Where something of the file goes: its own ID if that was this person's
  /// already, or else one made from it. The same file always gives the same
  /// ones, so what is there from it already is found again, and nobody can
  /// take the ID of what belongs to somebody else.
  Map<String, String> _places(
    String kind,
    Iterable<String> ids,
    Set<String> own,
  ) {
    final at = {
      for (final id in ids)
        id: own.contains(id) ? id : UUID.v5(user, "$kind:$id").toString(),
    };
    _unique(at.values);
    return at;
  }

  Future<void> _insert(
    String table,
    List<String> columns,
    List<List<dynamic>> rows, {
    int atOnce = 200,
  }) async {
    for (var from = 0; from < rows.length; from += atOnce) {
      final some = rows.skip(from).take(atOnce);
      final values = <String, dynamic>{};
      final sets = [
        for (final (r, row) in some.indexed)
          "(${[for (final (c, value) in row.indexed) () {
              values["v${r}x$c"] = value;
              return ":v${r}x$c";
            }()].join(", ")})",
      ];
      // Tables and columns are from this file, never from the request.
      await conn.execute(
        "INSERT INTO `$table` (${columns.map((c) => '`$c`').join(', ')}) "
        "VALUES ${sets.join(', ')};",
        values,
      );
    }
  }

  /// How many of each kind were added.
  Future<Map<String, int>> run() async {
    // Two imports, or an import and other changes to the account, take turns.
    await conn.execute(
      "SELECT `ID` FROM `users` WHERE `ID` = :user FOR UPDATE;",
      _user,
    );
    var alters = await _ids("Alters", "User");
    var fields = await _ids("Fields", "User");
    var folders = await _ids("Folders", "UserID");
    final alterAt = _places("alter", [
      for (final a in data.alters) a.id,
    ], alters);
    final fieldAt = _places("field", [
      for (final f in data.fields) f.id,
    ], fields);
    final folderAt = _places("folder", [
      for (final f in data.folders) f.id,
    ], folders);
    final tagAt = _places("tag", [for (final t in data.tags) t.id], folders);
    _unique([...folderAt.values, ...tagAt.values]);

    if (replace) {
      for (final sql in const [
        "DELETE FROM `Fronting` WHERE `User` = :user;",
        "DELETE FROM `Alters` WHERE `User` = :user;",
        "DELETE FROM `Fields` WHERE `User` = :user AND `FieldType` >= 0;",
        "DELETE FROM `Folders` WHERE `UserID` = :user;",
      ]) {
        await conn.execute(sql, _user);
      }
      alters = {};
      fields = await _ids("Fields", "User");
      folders = {};
    }

    final newFields = await _fields(fields, fieldAt);
    final newAlters = await _alters(alters, alterAt, fieldAt);
    final newFronts = await _fronting(alterAt);
    final newFolders = await _groups(
      [
        for (final f in data.folders) (f, folderAt[f.id]!, folderAt[f.parent]),
        for (final t in data.tags) (t, tagAt[t.id]!, null),
      ],
      folders,
      alterAt,
      newAlters,
    );
    await _discord();
    final newOfSystem = {
      if (await _own("Background", data.background)) Permission.appBackground,
      if (await _own("Bio", data.bio)) Permission.bio,
    };
    final newFriends = await _friends(
      await _permissions(alterAt, fieldAt, newAlters, newOfSystem),
    );
    return {
      "fields": newFields,
      "alters": newAlters.length,
      "fronting": newFronts,
      "folders": newFolders,
      "friends": newFriends,
    };
  }

  /// Without [replace], this only gives a tag to who has none, and doesn't
  /// change what they have chosen already.
  Future<void> _discord() async {
    final settings = data.discord;
    if (settings == null) return;
    await conn.execute(
      "INSERT INTO `DiscordSettings` (`User`, `Tag`, `TagOn`, `ShowPronouns`) VALUES (:user, :tag, :on, :pronouns) "
      "ON DUPLICATE KEY UPDATE "
      // In this order, as the second sees what the first did.
      "${replace ? "`TagOn` = VALUES(`TagOn`), `Tag` = VALUES(`Tag`), `ShowPronouns` = VALUES(`ShowPronouns`)" : "`TagOn` = IF(`Tag` = '', VALUES(`TagOn`), `TagOn`), `Tag` = IF(`Tag` = '', VALUES(`Tag`), `Tag`)"};",
      {..._user, ...settings.values},
    );
  }

  /// Puts [value] into a [column] of the account. Without [replace], only for
  /// who has none. Answers whether it is the one of the file now.
  Future<bool> _own(String column, String? value) async {
    if (!replace && value == null) return false;
    final res = await conn.execute(
      "UPDATE `users` SET `$column` = :value WHERE `ID` = :user"
      "${replace ? "" : " AND `$column` IS NULL"};",
      {..._user, "value": value},
    );
    return res.affectedRows > BigInt.zero;
  }

  /// Answers with where the groups of the file are now.
  ///
  /// Nobody may see more by this than either the file or the groups that are
  /// here would show them. So without [replace], groups stay as they are, but
  /// new alters are shown and hidden in them just as in the file, and
  /// [newOfSystem] is hidden by those that hide it in the file.
  Future<Map<String, String>> _permissions(
    Map<String, String> alterAt,
    Map<String, String> fieldAt,
    Set<String> newAlters,
    Set<String> newOfSystem,
  ) async {
    final file = data.rights;
    if (file == null) return const {};
    final present = await permissionGroups(conn, user, lock: true);
    final own = {for (final g in present) g.id};
    final at = _places("permissions", [
      for (final g in file)
        if (g.kind == GroupKind.custom) g.id,
    ], own);
    Rules moved(Rules rules) => {
      for (final MapEntry(:key, :value) in rules.entries)
        if (jsUUID(key) == null)
          key: value
        else if (fieldAt[key] case final field?)
          field: value,
    };
    Map<String, Rules> single(_Rights g) => {
      for (final MapEntry(:key, :value) in g.alters.entries)
        if (alterAt[key] case final alter?) alter: moved(value),
    };

    if (replace) {
      await conn.execute(
        "DELETE FROM `PermissionGroups` WHERE `User` = :user AND `Kind` = 0;",
        _user,
      );
    }
    var count = replace ? file.length : present.length;
    for (final (i, g) in file.indexed) {
      final builtIn = present
          .where((p) => p.kind == g.kind && p.kind != GroupKind.custom)
          .firstOrNull;
      final id = at[g.id] ??= builtIn!.id;
      final here = replace
          ? null
          : builtIn ?? present.where((p) => p.id == id).firstOrNull;
      if (here == null) {
        if (builtIn == null && !replace) count++;
        await savePermissionGroup(
          conn,
          user,
          PermissionGroup(
            id: id,
            kind: g.kind,
            name: builtIn?.name ?? g.name,
            all: moved(g.all),
            alters: single(g),
          ),
          i,
        );
        continue;
      }
      final all = moved(g.all), alters = single(g);
      for (final p in newOfSystem) {
        if (all[p] != true) here.all.remove(p);
      }
      for (final alter in newAlters) {
        final wanted = {...all, ...?alters[alter]};
        for (final p in {...wanted.keys, ...here.all.keys}) {
          if (Permission.ofSystem.contains(p) || wanted[p] == here.all[p]) {
            continue;
          }
          (here.alters[alter] ??= {})[p] = wanted[p] ?? false;
        }
      }
      await savePermissionGroup(conn, user, here, 0);
    }
    if (count > maxPermissionGroups) {
      throw RequestError(ServerErrorCodes.error_too_many);
    }

    if (replace) {
      // Whoever had a group that is gone could see more without it.
      final left = {for (final g in await permissionGroups(conn, user)) g.id};
      final friends = await conn.execute(
        "SELECT `Friend`, `Groups` FROM `Friends` WHERE `User` = :user FOR UPDATE;",
        _user,
      );
      for (final f in friends.rows) {
        final had = groupList(f.colByName('Groups')).where(own.contains);
        if (had.every(left.contains)) continue;
        await conn.execute(
          "UPDATE `Friends` SET `Groups` = '[]' WHERE `User` = :user AND `Friend` = :friend;",
          {..._user, "friend": dbString(f.colByName('Friend'))},
        );
      }
    }
    return at;
  }

  /// Keeps those of the file who aren't friends, to be asked by hand. Those who
  /// are get their groups back with [replace].
  Future<int> _friends(Map<String, String> groupAt) async {
    var added = 0;
    if (replace && data.rights != null) {
      await conn.execute(
        "DELETE FROM `ImportedFriends` WHERE `User` = :user;",
        _user,
      );
    }
    for (final f in data.friends) {
      final moved = await conn.execute(
        "SELECT `NewID` FROM `MovedAccounts` WHERE `OldID` = :id AND `NewID` <> '';",
        {"id": f.id},
      );
      final id = moved.rows.isEmpty
          ? f.id
          : dbString(moved.rows.first.colByName('NewID'));
      if (id == user.toString()) continue;
      final values = {
        ..._user,
        "friend": id,
        "groups": json.encode([for (final g in f.groups) ?groupAt[g]]),
      };
      final known = await conn.execute(
        "SELECT 1 FROM `Friends` WHERE `User` = :user AND `Friend` = :friend;",
        {..._user, "friend": id},
      );
      if (known.rows.isNotEmpty) {
        if (replace && data.rights != null) {
          await conn.execute(
            "UPDATE `Friends` SET `Groups` = :groups WHERE `User` = :user AND `Friend` = :friend;",
            values,
          );
        }
        continue;
      }
      final res = await conn.execute(
        "INSERT IGNORE INTO `ImportedFriends` (`User`, `Friend`, `Name`, `Groups`) VALUES (:user, :friend, :name, :groups);",
        {...values, "name": f.name},
      );
      added += res.affectedRows.toInt();
    }
    final all = await conn.execute(
      "SELECT COUNT(*) AS c FROM `ImportedFriends` WHERE `User` = :user;",
      _user,
    );
    if (dbInt(all.rows.first.colByName('c')) > 2 * maxFriends) {
      throw RequestError(ServerErrorCodes.error_too_many);
    }
    return added;
  }

  /// Also corrects [at] for those that are there under another ID.
  Future<int> _fields(Set<String> own, Map<String, String> at) async {
    final res = await conn.execute(
      "SELECT `ID`, `FieldName`, `FieldType` FROM `Fields` WHERE `User` = :user;",
      _user,
    );
    final system = <int, String>{};
    final named = <(String, int), String>{};
    for (final r in res.rows) {
      final id = dbString(r.colByName('ID'));
      final type = dbInt(r.colByName('FieldType'));
      type < 0
          ? system[type] = id
          : named[(dbString(r.colByName('FieldName')), type)] = id;
    }
    final next = await _next("Fields", "User");
    final rows = <List<dynamic>>[];
    // Only employees can have the seal, and only once.
    final seal = ServerFieldType.Seal.value();
    final account = await conn.execute(
      "SELECT `Employee` FROM `users` WHERE `ID` = :user;",
      _user,
    );
    final employee = dbInt(account.rows.first.colByName('Employee')) != 0;
    String? sealed;
    for (final MapEntry(:key, :value) in named.entries) {
      if (key.$2 == seal) sealed = value;
    }
    for (final (i, f) in data.fields.indexed) {
      if (f.type < 0) {
        // Everybody has these. An unknown one is of no use here.
        final id = system[f.type];
        id == null ? at.remove(f.id) : at[f.id] = id;
        if (replace && id != null) {
          await conn.execute(
            "UPDATE `Fields` SET `FieldName` = :name, `SortOrder` = :order WHERE `ID` = :id AND `User` = :user;",
            {..._user, "id": id, "name": f.name, "order": f.order},
          );
        }
        continue;
      }
      if (own.contains(at[f.id])) continue;
      if (f.type == seal) {
        if (sealed != null) {
          at[f.id] = sealed;
          continue;
        }
        if (!employee) {
          at.remove(f.id);
          continue;
        }
        sealed = at[f.id];
      }
      if (named.remove((f.name, f.type)) case final id? when !replace) {
        at[f.id] = id;
        continue;
      }
      rows.add([
        user.toString(),
        at[f.id],
        f.type == seal ? ServerFieldType.sealName : f.name,
        f.type,
        replace ? f.order : next + i,
      ]);
    }
    if (own.length + rows.length > _maxFields) {
      throw RequestError(ServerErrorCodes.error_too_many);
    }
    await _insert("Fields", const [
      "User",
      "ID",
      "FieldName",
      "FieldType",
      "SortOrder",
    ], rows);
    return rows.length;
  }

  /// Answers with the new IDs of those that were added.
  Future<Set<String>> _alters(
    Set<String> own,
    Map<String, String> at,
    Map<String, String> fieldAt,
  ) async {
    final next = await _next("Alters", "User");
    final added = <String>{};
    for (final a in data.alters) {
      final id = at[a.id]!;
      if (own.contains(id)) continue;
      final fields = utf8.encode(
        json.encode({
          "A": [
            for (final MapEntry(:key, :value) in a.fields.entries)
              if (fieldAt[key] case final field?) {"id": field, "value": value},
          ],
        }),
      );
      if (fields.length > MAX_ALTER_FIELDS_BYTES) {
        throw RequestError(ServerErrorCodes.error_payload_too_large);
      }
      // One at a time, as each can be large.
      await _insert(
        "Alters",
        const [
          "User",
          "ID",
          "Name",
          "Avatar",
          "Banner",
          "Background",
          "Fields",
          "SubID",
          "ParentID",
          "Flags",
          "ProxyName",
          "Proxies",
          "SortOrder",
        ],
        [
          [
            user.toString(),
            id,
            a.name,
            a.avatar,
            a.banner,
            a.background,
            fields,
            a.subid,
            a.parent == a.id ? null : at[a.parent],
            a.flags,
            a.proxyName,
            a.proxies,
            next + added.length,
          ],
        ],
      );
      added.add(id);
    }
    if (own.length + added.length > maxAlters) {
      throw RequestError(ServerErrorCodes.error_too_many);
    }
    return added;
  }

  Future<int> _fronting(Map<String, String> at) async {
    final res = await conn.execute(
      "SELECT `AlterID`, `StartTime`, `EndTime` FROM `Fronting` WHERE `User` = :user;",
      _user,
    );
    final known = <(String, int)>{};
    final open = <String>{};
    for (final r in res.rows) {
      final alter = dbString(r.colByName('AlterID'));
      known.add((alter, dbInt(r.colByName('StartTime'))));
      if (dbInt(r.colByName('EndTime')) == 0) open.add(alter);
    }
    final rows = <List<dynamic>>[];
    for (final f in data.fronting) {
      final alter = at[f.alter] ?? _bad();
      if (!known.add((alter, f.start))) continue;
      // Nobody can be in front twice.
      if (f.end == 0 && !open.add(alter)) continue;
      rows.add([UUID.v4().toString(), user.toString(), alter, f.start, f.end]);
    }
    await _insert("Fronting", const [
      "ID",
      "User",
      "AlterID",
      "StartTime",
      "EndTime",
    ], rows);
    return rows.length;
  }

  /// Each folder with its place, and that of the folder above.
  Future<int> _groups(
    List<(_Group, String, String?)> groups,
    Set<String> own,
    Map<String, String> alterAt,
    Set<String> newAlters,
  ) async {
    final next = await _next("Folders", "UserID");
    final now = TimeUtils.getUnixTimestamp();
    final members = <List<dynamic>>[];
    var added = 0;
    for (final (g, id, parent) in groups) {
      final isNew = !own.contains(id);
      if (isNew) {
        await _insert(
          "Folders",
          const [
            "ID",
            "UserID",
            "Name",
            "Color",
            "SortOrder",
            "Counted",
            "ParentFolder",
            "Created",
            "Modified",
            "Description",
          ],
          [
            [
              id,
              user.toString(),
              g.name,
              g.color,
              next + added,
              switch (g.counted) {
                null => null,
                final counted => counted ? 1 : 0,
              },
              parent,
              now,
              now,
              g.desc,
            ],
          ],
        );
        added++;
      }
      // Whoever was taken out of a group since the export stays out.
      for (final (i, a) in g.alters.indexed) {
        final alter = alterAt[a] ?? _bad();
        if (isNew || newAlters.contains(alter)) members.add([id, alter, i]);
      }
    }
    if (own.length + added > maxGroups) {
      throw RequestError(ServerErrorCodes.error_too_many);
    }
    await _insert("AlterFolders", const [
      "FolderID",
      "AlterID",
      "SortOrder",
    ], members);
    return added;
  }
}

/// POST /import {mode, data}: puts an export of the app into the account.
///
/// `mode` is `merge`, which only adds what isn't there, or `replace`, which
/// deletes the alters, front history, fields and folders first. It all
/// happens, or none of it. Images are on the CDN, where the app puts them.
Future<void> handleImport(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  ctx.requireMethod("POST");
  final replace = switch (ctx.body['mode']) {
    "merge" => false,
    "replace" => true,
    _ => _bad(),
  };
  final js = ctx.body['data'];
  if (js is! Map<String, dynamic>) _bad();
  final data = _Export(js);
  await sanityCheckUserFields(ctx.pool, auth.id);
  final added = await ctx.pool.transactional(
    (conn) => _Importer(conn, auth.id, replace, data).run(),
  );
  await touchFront(ctx.pool, auth.id, quiet: true);
  ctx.sendData(added);
}
