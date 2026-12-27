import 'package:flutter/foundation.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboardd/payloads.dart';

/// Goes up whenever something about the system may have changed.
final ValueNotifier<int> systemChanged = ValueNotifier(0);

/// Folders nest, tags don't. An alter can be in any number of either.
enum GroupKind { folder, tag }

class AlterGroup {
  final GroupKind kind;
  final String id;
  final String name;

  /// `AARRGGBB`, or empty.
  final String color;
  final String desc;
  final String? parent;
  final int order;
  final List<String> alters;

  AlterGroup({
    required this.kind,
    required this.id,
    required this.name,
    this.color = "",
    this.desc = "",
    this.parent,
    this.order = 0,
    this.alters = const [],
  });

  factory AlterGroup.fromJson(GroupKind kind, Map<String, dynamic> js) =>
      AlterGroup(
        kind: kind,
        id: js['id'],
        name: js['name'],
        color: js['color'] ?? "",
        desc: js['desc'] ?? "",
        parent: js['parent'],
        order: js['order'] ?? 0,
        alters: [for (final a in js['alters'] as List) "$a"],
      );
}

class Organization {
  final List<AlterGroup> folders;
  final List<AlterGroup> tags;

  Organization({this.folders = const [], this.tags = const []});

  factory Organization.fromJson(Map<String, dynamic> js) => Organization(
    folders: [
      for (final f in js['folders'] as List)
        AlterGroup.fromJson(GroupKind.folder, f),
    ],
    tags: [
      for (final t in js['tags'] as List) AlterGroup.fromJson(GroupKind.tag, t),
    ],
  );

  List<AlterGroup> of(GroupKind kind) =>
      kind == GroupKind.folder ? folders : tags;

  AlterGroup? find(String? id) =>
      [...folders, ...tags].where((g) => g.id == id).firstOrNull;

  /// The folders in tree order, with how deep each is. Folders that can't be
  /// reached from the top, which only old data could have, are put there.
  List<(AlterGroup, int)> tree() {
    final result = <(AlterGroup, int)>[];
    final seen = <String>{};
    void add(AlterGroup folder, int depth) {
      if (!seen.add(folder.id)) return;
      result.add((folder, depth));
      for (final f in folders) {
        if (f.parent == folder.id) add(f, depth + 1);
      }
    }

    for (final f in folders) {
      if (f.parent == null) add(f, 0);
    }
    for (final f in folders) {
      add(f, 0);
    }
    return result;
  }

  /// [folder] and everything below it.
  Set<String> below(String folder) {
    final ids = {folder};
    var size = 0;
    while (size != ids.length) {
      size = ids.length;
      ids.addAll([
        for (final f in folders)
          if (ids.contains(f.parent)) f.id,
      ]);
    }
    return ids;
  }

  Iterable<AlterGroup> containing(String alter) =>
      [...folders, ...tags].where((g) => g.alters.contains(alter));
}

enum AlterSort {
  custom("My order"),
  name("Name, A to Z"),
  nameDown("Name, Z to A"),
  recent("Fronted last"),
  most("Fronted most");

  const AlterSort(this.label);
  final String label;

  static AlterSort of(String? name) =>
      values.where((v) => v.name == name).firstOrNull ?? custom;
}

/// Everything about a system that the main page shows, read at once.
class SystemData {
  final List<Alter> alters;
  final Map<String, Fronter> fronting;
  final List<ServerField> fields;
  final Organization organization;

  /// Only read when it is needed to sort.
  final List<Fronter> history;

  SystemData({
    this.alters = const [],
    this.fronting = const {},
    this.fields = const [],
    Organization? organization,
    this.history = const [],
  }) : organization = organization ?? Organization();

  static Future<SystemData> load({bool history = false}) async {
    final alters = NetworkInterface.requestAltersList(null);
    final fronting = NetworkInterface.getFronters(false);
    final fields = NetworkInterface.getDataFields();
    final organization = NetworkInterface.getOrganization();
    final past = history
        ? NetworkInterface.getFronters(true)
        : Future<S2CFrontHistoryResponse?>.value();
    await Future.wait([alters, fronting, fields, organization, past]);
    return SystemData(
      alters: (await alters).alters,
      fronting: {for (final f in (await fronting).data) f.front.alterId: f},
      fields: (await fields).data,
      organization: await organization,
      history: (await past)?.data ?? const [],
    );
  }

  /// What an alter has in one of the fields that everybody has.
  dynamic system(Alter alter, ServerFieldType type) {
    final field = fields.where((f) => f.fieldType == type).firstOrNull;
    if (field == null) return null;
    return alter.getDataByFieldID(field.fieldID).data["data"];
  }

  String pronouns(Alter alter) =>
      "${system(alter, ServerFieldType.Pronouns) ?? ""}";

  /// `[A, R, G, B]`, or null if none was chosen.
  List<int>? color(Alter alter) {
    final c = system(alter, ServerFieldType.ColorSys);
    if (c is! List || c.length != 4 || c.every((v) => v == 0)) return null;
    return [for (final v in c) (v as num).round()];
  }

  /// The alters to show, in order.
  ///
  /// [group] is a folder, which includes those below it, or a tag. Every word
  /// of [query] has to be somewhere: in the name, pronouns, proxy, any text
  /// field, or the name of a folder or tag. `#word` only looks at those last.
  List<Alter> show({
    String? group,
    String query = "",
    AlterSort sort = AlterSort.custom,
    bool frontingOnly = false,
  }) {
    var result = alters;
    final chosen = organization.find(group);
    if (chosen != null) {
      final ids = <String>{...chosen.alters};
      if (chosen.kind == GroupKind.folder) {
        final below = organization.below(chosen.id);
        for (final f in organization.folders) {
          if (below.contains(f.id)) ids.addAll(f.alters);
        }
      }
      final byId = {for (final a in alters) a.id.toString(): a};
      result = [for (final id in ids) ?byId[id]];
    }
    if (frontingOnly) {
      result = [
        for (final a in result)
          if (fronting.containsKey(a.id.toString())) a,
      ];
    }
    final words = query.toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((w) => w.isEmpty || w == "#");
    if (words.isNotEmpty) {
      result = [
        for (final a in result)
          if (_matches(a, words)) a,
      ];
    }

    int byName(Alter a, Alter b) =>
        a.name.toLowerCase().compareTo(b.name.toLowerCase());
    switch (sort) {
      case AlterSort.custom:
        return result;
      case AlterSort.name:
        return [...result]..sort(byName);
      case AlterSort.nameDown:
        return [...result]..sort((a, b) => byName(b, a));
      case AlterSort.recent:
      case AlterSort.most:
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final value = <String, int>{};
        for (final Fronter(:front) in [...history, ...fronting.values]) {
          final end = front.end == 0 ? now : front.end;
          value.update(
            front.alterId,
            (v) => sort == AlterSort.recent
                ? (end > v ? end : v)
                : v + end - front.start,
            ifAbsent: () => sort == AlterSort.recent ? end : end - front.start,
          );
        }
        int of(Alter a) => value[a.id.toString()] ?? 0;
        return [...result]..sort((a, b) {
          final c = of(b).compareTo(of(a));
          return c != 0 ? c : byName(a, b);
        });
    }
  }

  bool _matches(Alter alter, List<String> words) {
    final groups = organization
        .containing(alter.id.toString())
        .map((g) => g.name)
        .join("\n")
        .toLowerCase();
    final text = [
      alter.name,
      alter.proxyName,
      ...alter.proxies,
      for (final f in alter.fields)
        if (f.data["data"] is String) f.data["data"] as String,
      groups,
    ].join("\n").toLowerCase();
    return words.every(
      (w) => w.startsWith("#")
          ? groups.contains(w.substring(1))
          : text.contains(w),
    );
  }
}
