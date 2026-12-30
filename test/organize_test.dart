import 'package:flutter_test/flutter_test.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboardd/network.dart';

import 'support.dart';

void main() {
  late SystemData system;

  setUp(() async {
    Atlantis.A = Atlantis(
      dio: FakeServer(
        (_) => (200, {"access_token": "a", "refresh_token": "r"}),
      ).dio,
      store: MemoryStore("r"),
    );
    NetworkInterface.dio = FakeServer.system().dio;
    NetworkCaches.invalidate();
    system = await SystemData.load();
  });

  List<String> names({
    String? group,
    String query = "",
    AlterSort sort = AlterSort.custom,
    bool fronting = false,
  }) => [
    for (final a in system.show(
      group: group,
      query: query,
      sort: sort,
      frontingOnly: fronting,
    ))
      a.name.split(" ").first,
  ];
  String id(String name) =>
      system.organization.folders.firstWhere((g) => g.name == name).id;

  test("reads what the server sends", () {
    expect(names(), [
      "Juniper", "Wren", "Atlas", "Pip", //
      "Marigold", "Echo", "Sable", "Lark",
    ]);
    expect(names(fronting: true), ["Juniper", "Marigold"]);
    expect(system.pronouns(system.alters.first), "she/her");
    expect(system.color(system.alters.first), [255, 46, 125, 90]);
    expect(system.color(system.alters[5]), null);
  });

  test("a folder shows those in the folders below it", () {
    expect(names(group: id("Garden house")), [
      "Juniper", "Wren", "Atlas", "Pip", //
    ]);
    expect(names(group: id("Greenhouse")), ["Pip"]);
    expect(
      [for (final (g, depth) in system.organization.tree()) (g.name, depth)],
      [
        ("Garden house", 0), ("Greenhouse", 1), ("Night shift", 0), //
        // An older server has these apart.
        ("protector", 0), ("little", 0),
      ],
    );
  });

  test("searches names, text, and folders", () {
    expect(names(query: "MARI"), ["Marigold"]);
    expect(names(query: "they/them"), ["Wren"]);
    expect(names(query: "tea walks wren"), ["Wren"]);
    expect(names(query: "#protector"), ["Atlas", "Sable"]);
    expect(names(query: "#protector sable"), ["Sable"]);
    // A name is no folder.
    expect(names(query: "#sable"), isEmpty);
    expect(names(query: "protector", group: id("Night shift")), ["Sable"]);
  });

  test("sorts without touching the order of its own", () {
    expect(names(sort: AlterSort.name).first, "Atlas");
    expect(names(sort: AlterSort.nameDown).first, "Wren");
    expect(names().first, "Juniper");
  });

  group("the list", () {
    List<String> list(
      ListOptions options, {
      String? group,
      String query = "",
      AlterSort sort = AlterSort.custom,
    }) => [
      for (final o in system.browse(
        group: group,
        query: query,
        sort: sort,
        options: options,
      ))
        o is AlterGroup ? "[${o.name}]" : (o as Alter).name.split(" ").first,
    ];
    const groups = [
      "[Garden house]",
      "[Night shift]",
      "[protector]",
      "[little]",
    ];
    const all = [
      "Juniper", "Wren", "Atlas", "Pip", //
      "Marigold", "Echo", "Sable", "Lark",
    ];

    test("has folders to go into, which have what is right inside", () {
      expect(list(const ListOptions()), [...groups, ...all]);
      expect(list(const ListOptions(), group: id("Garden house")), [
        "[Greenhouse]", "Juniper", "Wren", "Atlas", //
      ]);
      expect(list(const ListOptions(), group: id("protector")), [
        "Atlas", "Sable", //
      ]);
      expect(
        [for (final g in system.organization.path(id("Greenhouse"))) g.name],
        ["Garden house", "Greenhouse"],
      );
      // As buttons, a folder has everyone below it.
      expect(list(const ListOptions(folders: false)), all);
      expect(
        list(const ListOptions(folders: false), group: id("Garden house")),
        ["Juniper", "Wren", "Atlas", "Pip"],
      );
    });

    test("can hide who is in a folder, but not from a search", () {
      const hide = ListOptions(hideGrouped: true);
      expect(list(hide), [...groups, "Marigold", "Echo", "Lark"]);
      expect(list(hide, group: id("Greenhouse")), ["Pip"]);
      expect(list(hide, query: "pip"), ["Pip"]);
      expect(list(const ListOptions(folders: false, hideGrouped: true)), all);
    });

    test("puts folders where they were chosen to be", () {
      expect(list(const ListOptions(foldersByName: true)).take(4), [
        "[Garden house]", "[little]", "[Night shift]", "[protector]", //
      ]);
      const among = ListOptions(foldersFirst: false);
      expect(list(among), [...all, ...groups]);
      expect(list(among, sort: AlterSort.name), [
        "Atlas", "Echo", "[Garden house]", "Juniper", "Lark", "[little]", //
        "Marigold", "[Night shift]", "Pip", "[protector]", "Sable", "Wren",
      ]);
    });

    test("puts whoever fronts on top", () {
      const rest = ["Wren", "Atlas", "Pip", "Echo", "Sable", "Lark"];
      expect(list(const ListOptions(frontingFirst: true)), [
        ...groups, "Juniper", "Marigold", ...rest, //
      ]);
      const above = ListOptions(
        frontingFirst: true,
        frontingAboveFolders: true,
        hideGrouped: true,
      );
      // Juniper is in a folder, but fronts.
      expect(list(above), [
        "Juniper", "Marigold", ...groups, "Echo", "Lark", //
      ]);
      expect(list(const ListOptions(frontingFirst: true, folders: false)), [
        "Juniper",
        "Marigold",
        ...rest,
      ]);
    });

    test("finds folders too", () {
      expect(list(const ListOptions(), query: "green"), [
        "[Greenhouse]", "Pip", //
      ]);
      expect(
        list(const ListOptions(), query: "#night", group: id("Garden house")),
        isEmpty,
      );
    });
  });

  test("folders in a circle are all shown, once", () {
    AlterGroup folder(String id, String? parent) =>
        AlterGroup(kind: GroupKind.folder, id: id, name: id, parent: parent);
    final odd = Organization(folders: [folder("a", "b"), folder("b", "a")]);
    expect(odd.tree(), hasLength(2));
    expect(odd.below("a"), {"a", "b"});
    expect([for (final g in odd.path("b")) g.id], ["a", "b"]);
  });
}
