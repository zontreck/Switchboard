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
  String id(String name) => [
    ...system.organization.folders,
    ...system.organization.tags,
  ].firstWhere((g) => g.name == name).id;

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
      [("Garden house", 0), ("Greenhouse", 1), ("Night shift", 0)],
    );
  });

  test("searches names, text, and folders and tags", () {
    expect(names(query: "MARI"), ["Marigold"]);
    expect(names(query: "they/them"), ["Wren"]);
    expect(names(query: "tea walks wren"), ["Wren"]);
    expect(names(query: "#protector"), ["Atlas", "Sable"]);
    expect(names(query: "#protector sable"), ["Sable"]);
    // A name is no tag.
    expect(names(query: "#sable"), isEmpty);
    expect(names(query: "protector", group: id("Night shift")), ["Sable"]);
  });

  test("sorts without touching the order of its own", () {
    expect(names(sort: AlterSort.name).first, "Atlas");
    expect(names(sort: AlterSort.nameDown).first, "Wren");
    expect(names().first, "Juniper");
  });

  test("folders in a circle are all shown, once", () {
    AlterGroup folder(String id, String? parent) =>
        AlterGroup(kind: GroupKind.folder, id: id, name: id, parent: parent);
    final odd = Organization(folders: [folder("a", "b"), folder("b", "a")]);
    expect(odd.tree(), hasLength(2));
    expect(odd.below("a"), {"a", "b"});
  });
}
