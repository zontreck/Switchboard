import 'package:flutter/foundation.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboardd/payloads.dart';

/// Goes up whenever something about the system may have changed.
final ValueNotifier<int> systemChanged = ValueNotifier(0);

/// Where a folder is on the server. Servers from before 0.4.3 have some apart, as
/// tags, which can't be inside of others. Nobody sees a difference.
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

  /// Whether the alters in it are in the count that others see. Null is as in
  /// the folder above.
  final bool? counted;
  final List<String> alters;

  AlterGroup({
    required this.kind,
    required this.id,
    required this.name,
    this.color = "",
    this.desc = "",
    this.parent,
    this.order = 0,
    this.counted,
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
        counted: js['counted'],
        alters: [for (final a in js['alters'] as List) "$a"],
      );

  /// Whether every word of [query] is in the name, or in [inside], the names of
  /// the folders that it is in. `#word` is as good as `word`.
  bool matches(String query, [String inside = ""]) {
    final text = "$name\n$inside".toLowerCase();
    return query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .every((w) => text.contains(w.startsWith("#") ? w.substring(1) : w));
  }
}

class Organization {
  final List<AlterGroup> folders;

  Organization({this.folders = const []});

  factory Organization.fromJson(Map<String, dynamic> js) => Organization(
    folders: [
      for (final f in js['folders'] as List)
        AlterGroup.fromJson(GroupKind.folder, f),
      for (final t in js['tags'] as List? ?? const [])
        AlterGroup.fromJson(GroupKind.tag, t),
    ],
  );

  AlterGroup? find(String? id) => folders.where((g) => g.id == id).firstOrNull;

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

  /// What is right inside of [group], or at the top: folders.
  List<AlterGroup> inside(String? group) => group == null
      ? [
          for (final (f, depth) in tree())
            if (depth == 0) f,
        ]
      : [
          for (final f in folders)
            if (f.parent == group) f,
        ];

  /// The way from the top to [group], which is the last one.
  List<AlterGroup> path(String? group) {
    final result = <AlterGroup>[];
    var g = find(group);
    while (g != null && !result.contains(g)) {
      result.insert(0, g);
      g = find(g.parent);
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
      folders.where((g) => g.alters.contains(alter));

  /// Whether one of the folders in [ids] keeps the alters in them out
  /// of the count that others see. The same as on the server.
  bool leavesOut(Set<String> ids) {
    final paths = [
      for (final f in folders)
        if (ids.contains(f.id)) path(f.id),
    ];
    final higher = {for (final p in paths) ...p.take(p.length - 1)};
    return paths.any(
      (p) =>
          !higher.contains(p.last) &&
          p.map((f) => f.counted).nonNulls.lastOrNull == false,
    );
  }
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

/// What goes where in the list of alters. The person chooses it.
class ListOptions {
  /// Whether folders are in the list, to go into.
  final bool folders;

  /// Whether alters that are in a folder are only shown in there.
  final bool hideGrouped;
  final bool foldersFirst;
  final bool foldersByName;
  final bool frontingFirst;

  /// If both are first, whether whoever fronts comes before the folders.
  final bool frontingAboveFolders;

  const ListOptions({
    this.folders = true,
    this.hideGrouped = false,
    this.foldersFirst = true,
    this.foldersByName = false,
    this.frontingFirst = false,
    this.frontingAboveFolders = false,
  });

  factory ListOptions.chosen() {
    final ms = MemoryState.A;
    return ListOptions(
      folders: !ms.groupsAsButtons && !ms.foldersHidden,
      hideGrouped: ms.hideGrouped,
      foldersFirst: ms.foldersFirst,
      foldersByName: ms.foldersByName,
      frontingFirst: ms.frontingFirst,
      frontingAboveFolders: ms.frontingAboveFolders,
    );
  }
}

/// Everything about a system that the main page shows, read at once.
class SystemData {
  final List<Alter> alters;
  final Map<String, Fronter> fronting;
  final List<ServerField> fields;
  final Organization organization;

  /// Only read when it is needed to sort.
  final List<Fronter> history;

  /// Whether whoever this belongs to works at Astara Studios. Null for one's
  /// own.
  final bool? employee;

  SystemData({
    this.alters = const [],
    this.fronting = const {},
    this.fields = const [],
    Organization? organization,
    this.history = const [],
    this.employee,
  }) : organization = organization ?? Organization();

  SystemData withAlters(List<Alter> alters) => SystemData(
    alters: alters,
    fronting: fronting,
    fields: fields,
    organization: organization,
    history: history,
    employee: employee,
  );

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

  /// What the list has in [group], or at the top: each an [Alter] or an
  /// [AlterGroup] to go into.
  ///
  /// With [ListOptions.folders], a folder only has what is right inside of it.
  /// A search looks through everything below, and also finds folders.
  List<Object> browse({
    String? group,
    String query = "",
    AlterSort sort = AlterSort.custom,
    ListOptions options = const ListOptions(),
  }) {
    final chosen = organization.find(group);
    final words = _words(query);
    var found = show(
      group: group,
      query: query,
      sort: sort,
      below: !options.folders || words.isNotEmpty,
    );
    final folders = <AlterGroup>[];
    if (options.folders) {
      if (words.isEmpty) {
        folders.addAll(organization.inside(chosen?.id));
      } else {
        final below = chosen == null
            ? null
            : (organization.below(chosen.id)..remove(chosen.id));
        folders.addAll([
          for (final (g, _) in organization.tree())
            if ((below == null || below.contains(g.id)) &&
                words.every(
                  (w) => g.name.toLowerCase().contains(
                    w.startsWith("#") ? w.substring(1) : w,
                  ),
                ))
              g,
        ]);
      }
      if (options.foldersByName) {
        folders.sort((a, b) => _compare(a.name, b.name));
      }
    }

    bool fronts(Alter a) => fronting.containsKey(a.id.toString());
    if (options.folders &&
        options.hideGrouped &&
        chosen == null &&
        words.isEmpty) {
      final grouped = {for (final g in organization.folders) ...g.alters};
      found = [
        for (final a in found)
          // Whoever fronts is always on top, if that was chosen.
          if (!grouped.contains(a.id.toString()) ||
              options.frontingFirst && fronts(a))
            a,
      ];
    }
    final first = [
      if (options.frontingFirst)
        for (final a in found)
          if (fronts(a)) a,
    ];
    final others = [
      for (final a in found)
        if (!options.frontingFirst || !fronts(a)) a,
    ];
    if (options.foldersFirst) {
      return options.frontingAboveFolders
          ? [...first, ...folders, ...others]
          : [...folders, ...first, ...others];
    }
    final rest = <Object>[...others, ...folders];
    // Only names can put folders among the alters.
    String name(Object o) => o is AlterGroup ? o.name : (o as Alter).name;
    if (sort == AlterSort.name) {
      rest.sort((a, b) => _compare(name(a), name(b)));
    } else if (sort == AlterSort.nameDown) {
      rest.sort((a, b) => _compare(name(b), name(a)));
    }
    return [...first, ...rest];
  }

  static int _compare(String a, String b) =>
      a.toLowerCase().compareTo(b.toLowerCase());

  static List<String> _words(String query) =>
      query.toLowerCase().split(RegExp(r'\s+'))
        ..removeWhere((w) => w.isEmpty || w == "#");

  /// The alters to show, in order.
  ///
  /// [group] is a folder. With [below], it includes what is in
  /// those below it. Every word
  /// of [query] has to be somewhere: in the name, pronouns, proxy, any text
  /// field, or the name of a folder. `#word` only looks at those last.
  List<Alter> show({
    String? group,
    String query = "",
    AlterSort sort = AlterSort.custom,
    bool frontingOnly = false,
    bool below = true,
  }) {
    var result = alters;
    final chosen = organization.find(group);
    if (chosen != null) {
      final ids = <String>{...chosen.alters};
      if (below) {
        final inside = organization.below(chosen.id);
        for (final f in organization.folders) {
          if (inside.contains(f.id)) ids.addAll(f.alters);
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
    final words = _words(query);
    if (words.isNotEmpty) {
      result = [
        for (final a in result)
          if (_matches(a, words)) a,
      ];
    }

    int byName(Alter a, Alter b) => _compare(a.name, b.name);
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
