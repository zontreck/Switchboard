import 'dart:async';

import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/server/atlantis.dart';

/// How much there is of somebody.
typedef DataUsage = ({int bytes, int items});

/// Tables with something of people that don't refer to `users` themselves: which
/// table they belong to, and by what.
const _belongings = {
  "AlterFolders": ("AlterID", "Alters", "ID"),
  "AlterTags": ("AlterID", "Alters", "ID"),
  "DiscordMessages": ("AlterID", "Alters", "ID"),
  "PushMessages": ("Token", "PushDevices", "Token"),
};

/// The same for copies from before migration 0009, which refer to nothing. They
/// can have been dropped.
const _copies = ["FoldersBefore0009", "FolderEntriesBefore0009"];

/// What of a row counts as an item. People wouldn't count the rest.
const _items = {
  "Alters": "1",
  "Fronting": "1",
  "Folders": "1",
  "Fields": "t.`FieldType` >= 0",
};

/// How much the database has of everybody. The bytes are those of all values,
/// as text, which is close enough. The items are alters, fronts, folders, and
/// fields that people made themselves.
///
/// It goes by the database, so new tables that refer to `users` count too. If a
/// table refers to two people, it counts for the first, such as whoever sent a
/// request.
Future<Map<String, DataUsage>> measureUsage(MySQLConnectionPool pool) async {
  final columns = <String, List<String>>{};
  for (final r in (await pool.execute(
    "SELECT `TABLE_NAME` AS t, `COLUMN_NAME` AS c FROM `information_schema`.`COLUMNS` "
    "WHERE `TABLE_SCHEMA` = DATABASE() ORDER BY `TABLE_NAME`, `ORDINAL_POSITION`;",
  )).rows) {
    (columns[dbString(r.colByName('t'))] ??= []).add(
      dbString(r.colByName('c')),
    );
  }

  final owners = <String, String>{"users": "ID"};
  final refers = await pool.execute(
    "SELECT `TABLE_NAME` AS t, `COLUMN_NAME` AS c FROM `information_schema`.`KEY_COLUMN_USAGE` "
    "WHERE `TABLE_SCHEMA` = DATABASE() AND `REFERENCED_TABLE_SCHEMA` = DATABASE() "
    "AND `REFERENCED_TABLE_NAME` = 'users' AND `REFERENCED_COLUMN_NAME` = 'ID';",
  );
  for (final r in refers.rows) {
    final table = dbString(r.colByName('t')),
        column = dbString(r.colByName('c'));
    final all = columns[table] ?? [column];
    final before = owners[table];
    if (before == null || all.indexOf(column) < all.indexOf(before)) {
      owners[table] = column;
    }
  }
  for (final table in _copies) {
    if (columns.containsKey(table)) owners[table] = "UserID";
  }

  final usage = <String, DataUsage>{};
  Future<void> add(String table, String owner, String from) async {
    final bytes = columns[table]!
        .map((c) => "COALESCE(LENGTH(t.`$c`), 0)")
        .join(" + ");
    final res = await pool.execute(
      "SELECT $owner AS `who`, CAST(SUM($bytes) AS SIGNED) AS `bytes`, "
      "CAST(SUM(${_items[table] ?? "0"}) AS SIGNED) AS `items` "
      "FROM $from WHERE $owner IS NOT NULL GROUP BY $owner;",
    );
    for (final r in res.rows) {
      final id = dbString(r.colByName('who')).toLowerCase();
      if (!UUID.validate(id)) continue;
      final had = usage[id] ?? (bytes: 0, items: 0);
      usage[id] = (
        bytes: had.bytes + dbInt(r.colByName('bytes')),
        items: had.items + dbInt(r.colByName('items')),
      );
    }
  }

  for (final MapEntry(key: table, value: column) in owners.entries) {
    await add(table, "t.`$column`", "`$table` t");
  }
  for (final MapEntry(key: table, value: (column, parent, key))
      in _belongings.entries) {
    if (!columns.containsKey(table)) continue;
    await add(
      table,
      "p.`${owners[parent]}`",
      "`$table` t JOIN `$parent` p ON p.`$key` = t.`$column`",
    );
  }
  return usage;
}

/// Tells Atlantis how much there is of whom, and deletes what people there ask
/// to have deleted, without deleting their account.
///
/// Atlantis knows one server for each product, so only one may do this: the
/// others would replace what it says, and confirm deletions before it deleted
/// anything. See `ATLANTIS_DATA` in README.md.
class DataKeeper {
  /// As many people as Atlantis takes at once.
  static const atOnce = 1000;

  final MySQLConnectionPool pool;
  final Atlantis atlantis;

  /// How often it says what changed, and everything.
  final Duration interval;
  final Duration everything;
  final DateTime Function() _now;

  final _said = <String, DataUsage>{};
  DateTime? _saidAll;
  Future<void> _last = Future.value();

  /// What the log said last about each of the two jobs, until it works again.
  final _problems = <String, String>{};

  DataKeeper(
    this.pool,
    this.atlantis, {
    this.interval = const Duration(hours: 1),
    this.everything = const Duration(days: 1),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// One after the other, so that nothing is said about somebody that was
  /// measured before they were erased.
  Future<T> _alone<T>(Future<T> Function() work) {
    final mine = _last.then((_) => work());
    _last = mine.then((_) {}, onError: (_) {});
    return mine;
  }

  /// Says how much there is of whom: of everybody the first time and once a day,
  /// and otherwise of those with whom that changed. Answers how many that were.
  Future<int> report() => _alone(() async {
    final usage = await measureUsage(pool);
    final now = _now();
    final all = _saidAll == null || now.difference(_saidAll!) >= everything;
    final news = {
      for (final MapEntry(:key, :value) in usage.entries)
        if (all || _said[key] != value) key: value,
      if (!all)
        for (final id in _said.keys)
          if (!usage.containsKey(id)) id: (bytes: 0, items: 0),
    };
    if (news.isEmpty && !all) return 0;
    // If it stops halfway, everything is said the next time.
    final before = _saidAll;
    _saidAll = null;
    final entries = news.entries.toList();
    for (int i = 0; i == 0 || i < entries.length; i += atOnce) {
      await atlantis.sayUsage(
        Map.fromEntries(entries.skip(i).take(atOnce)),
        all: all && i == 0,
      );
    }
    _said
      ..clear()
      ..addAll(usage);
    _saidAll = all ? now : before;
    return news.length;
  });

  /// Asks who wants their data deleted, for up to [wait] seconds, deletes it,
  /// and says so. Answers how many that were. What fails isn't confirmed, comes
  /// again the next time, and is thrown once the others are done.
  Future<int> honor({int wait = 0}) async {
    final asked = await atlantis.askDeletions(wait: wait);
    if (asked.isEmpty) return 0;
    return _alone(() async {
      final done = <String>[];
      final erased = <String>{};
      Object? failed;
      for (final (:request, :account) in asked) {
        try {
          if (!UUID.validate(account)) {
            throw FormatException("Not an account: $account");
          }
          final id = UUID.parse(account);
          // Before, so that whoever comes now is made anew afterwards, and
          // after, in case somebody came in between.
          atlantis.forget(id);
          try {
            await eraseData(pool, id);
          } finally {
            atlantis.forget(id);
          }
          done.add(request);
          erased.add(id.toString().toLowerCase());
        } catch (e) {
          failed = e;
        }
      }
      if (done.isNotEmpty) {
        await atlantis.askDeletions(done: done);
        erased.forEach(_said.remove);
        await atlantis.sayUsage({
          for (final id in erased) id: (bytes: 0, items: 0),
        });
      }
      if (failed != null) throw failed;
      return done.length;
    });
  }

  /// Does both for as long as the server runs.
  void start() {
    unawaited(_reporting());
    unawaited(_honoring());
  }

  static const _saying = "say how much data there is";
  static const _deleting = "delete what people asked to have deleted";

  Future<void> _reporting() async {
    while (true) {
      Duration pause = interval;
      try {
        await report();
        _problems.remove(_saying);
      } catch (e) {
        pause = _failed(_saying, e);
      }
      await Future.delayed(pause);
    }
  }

  Future<void> _honoring() async {
    while (true) {
      Duration pause = const Duration(seconds: 1);
      try {
        final erased = await honor(wait: 25);
        if (erased > 0) {
          print(
            "[DATA] Deleted what people asked to have deleted: $erased accounts",
          );
        }
        _problems.remove(_deleting);
      } catch (e) {
        pause = _failed(_deleting, e);
      }
      await Future.delayed(pause);
    }
  }

  /// Says once what is wrong, and answers when to try again.
  Duration _failed(String what, Object e) {
    final old = e is AtlantisRefused && e.status == 404;
    final problem = old
        ? "Atlantis is older than 0.36.0, so it can't show people their data here, or have it deleted"
        : "Couldn't $what: $e";
    if (!_problems.containsValue(problem)) {
      print("[DATA] $problem. Trying again later");
    }
    _problems[what] = problem;
    return old ? const Duration(minutes: 10) : const Duration(minutes: 1);
  }
}
