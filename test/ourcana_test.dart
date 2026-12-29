import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:switchboard/dart/codecs/any_format.dart';
import 'package:switchboard/dart/codecs/octocon_format.dart';
import 'package:switchboard/dart/globalHelpers.dart';

Uint8List bytes(Object js) => utf8.encode(json.encode(js));

Future<OctoconData> read(Uint8List file) async {
  final result = await ImportFile.decode(file) as OtherImport;
  expect(result.app, "Ourcana");
  return result.data;
}

final start = DateTime.utc(2026, 5, 1), end = DateTime.utc(2026, 5, 2);

/// As the codec has always known it.
Map<String, dynamic> lists() => {
  "format": "ourcana",
  "version": 2,
  "exportedAt": "2026-05-03T00:00:00Z",
  "system": {"id": "s", "name": "Us", "avatarUuid": "x"},
  "members": [
    {
      "id": "a",
      "name": "Ann",
      "color": "#112233",
      "tagIds": ["t2"],
    },
    {"id": "b", "name": "Bo", "pronouns": "they", "tagIds": []},
  ],
  "frontHistory": [
    {
      "id": "f",
      "memberIds": ["a", "b"],
      "startTime": start.millisecondsSinceEpoch,
      "endTime": end.millisecondsSinceEpoch,
    },
  ],
  "tags": [
    {"id": "t1", "label": "Out", "color": "#445566"},
    {"id": "t2", "label": "In", "color": "#445566", "parentId": "t1"},
  ],
};

/// The same as a graph.
Map<String, dynamic> graph() => {
  "format": "ourcana",
  "version": 5,
  "exportedAt": 1777766400000,
  "graph": {
    "nodes": [
      {
        "id": "s",
        "type": "system",
        "properties": {"username": "Us"},
      },
      {
        "id": "a",
        "type": "member",
        "properties": {
          "name": "Ann",
          "color": "#112233",
          "customFields": {"age": 30, "cat": true, "mix": 1, "gone": "x"},
        },
      },
      {
        "id": "b",
        "type": "member",
        "properties": {
          "name": "hidden",
          "displayName": "Bo",
          "showOnlyDisplayName": true,
          "pronouns": "they",
          "customFields": {"mix": "many", "age": null},
        },
      },
      {
        "id": "f",
        "type": "frontEvent",
        "properties": {
          "memberIds": ["a", "b"],
          "startTime": "2026-05-01T00:00:00Z",
          "endTime": end.millisecondsSinceEpoch ~/ 1000,
        },
      },
      {
        "id": "t1",
        "type": "tag",
        "properties": {"label": "Out", "color": "#445566"},
      },
      {
        "id": "t2",
        "type": "tag",
        "properties": {"label": "In", "color": "#445566", "parentId": "t1"},
      },
      {
        "id": "tag_default_1",
        "type": "tag",
        "properties": {"label": "Host"},
      },
      for (final (i, (id, type)) in const [
        ("mix", "number"),
        ("cat", "toggle"),
        ("age", "number"),
      ].indexed)
        {
          "id": id,
          "type": "customField",
          "properties": {"label": id, "type": type, "order": 9 - i},
        },
    ],
    "edges": [
      {"type": "taggedWith", "from": "a", "to": "t2"},
      {"type": "memberOf", "from": "b", "to": "s"},
    ],
  },
};

void expectSystem(OctoconData data) {
  expect(data.user.username, "Us");
  expect([for (final a in data.alters) a.name], ["Ann", "Bo"]);
  expect(data.alters[0].color, "#112233");
  expect(data.alters[1].pronouns, "they");
  expect([for (final f in data.fronts) f.alterId], [0, 1]);
  expect(data.fronts.first.timeStart.isAtSameMomentAs(start), isTrue);
  expect(data.fronts.first.timeEnd!.isAtSameMomentAs(end), isTrue);
  final [out, inner] = data.tags;
  expect([out.name, out.parentTagId, out.alters], ["Out", UUID_ZERO, []]);
  expect(
    [inner.name, inner.parentTagId, inner.alters],
    [
      "In",
      out.id,
      [0],
    ],
  );
}

void main() {
  test("lists", () async => expectSystem(await read(bytes(lists()))));

  test("a graph, with custom fields", () async {
    final data = await read(bytes(graph()));
    expectSystem(data);
    expect(
      [for (final f in data.user.fields) (f.name, f.type)],
      // Not all of "mix" are numbers.
      [("age", "number"), ("cat", "boolean"), ("mix", "text")],
    );
    expect(
      [for (final f in data.alters[0].fields) f.value],
      ["30", "true", "1"],
    );
    expect([for (final f in data.alters[1].fields) f.value], ["many"]);
  });

  test("a ZIP file, with pictures", () async {
    final zip = Archive()
      ..add(ArchiveFile.bytes("deck/avatars/a.png", [1, 2, 3]))
      ..add(ArchiveFile.bytes("deck/image_assets/x.png", [4, 5]))
      ..add(
        ArchiveFile.bytes(
          "deck/image_assets/index.json",
          bytes({
            "assets": [
              {
                "role": "avatar",
                "ownerId": "b",
                "localPath": "image_assets/x.png",
              },
              {"role": "avatar", "ownerId": "b", "localPath": "gone.png"},
              {
                "role": "banner",
                "ownerId": "a",
                "localPath": "image_assets/x.png",
              },
            ],
          }),
        ),
      )
      ..add(ArchiveFile.bytes("deck/ourcana-export.json", bytes(graph())));
    final data = await read(ZipEncoder().encodeBytes(zip));
    expectSystem(data);
    expect(
      [
        for (final a in data.alters)
          Uri.parse(a.avatarURL).data!.contentAsBytes(),
      ],
      [
        [1, 2, 3],
        [4, 5],
      ],
    );
  });

  test("what is missing or odd is left out", () async {
    final js = lists();
    js.remove("exportedAt");
    js["system"] = null;
    js["tags"] = [
      {"id": 7, "label": null, "color": null, "parentId": 7},
    ];
    js["members"] = [
      {
        "id": 1,
        "name": null,
        "color": "red",
        "avatarUrl": null,
        "tagIds": [7],
      },
    ];
    js["frontHistory"] = [
      {"memberIds": [], "startTime": 1777593600000},
      {
        "memberIds": [1, "deleted"],
        "startTime": 1777593600000,
        "endTime": null,
      },
      {"memberId": 1, "startTime": 1777593600.5, "isLive": true},
      {
        "memberIds": [1],
        "startTime": null,
      },
    ];
    final data = await read(bytes(js));
    expect(data.alters.single.name, "Unnamed");
    expect(data.alters.single.color, "");
    expect(data.fronts, hasLength(2));
    expect(data.fronts.every((f) => f.timeEnd == f.timeStart), isTrue);
    expect(data.tags.single.alters, [0]);
    expect(data.tags.single.parentTagId, UUID_ZERO);
  });

  test("others stay with their own codec, and the rest is refused", () async {
    final pluralKit = await ImportFile.decode(
      bytes({
        "version": 2,
        "name": "Us",
        "members": [
          {"id": "abcde", "name": "Ann", "proxy_tags": []},
        ],
        "groups": [],
        "switches": [],
      }),
    );
    expect((pluralKit as OtherImport).app, "PluralKit");
    for (final file in [
      bytes({}),
      bytes({"name": "Us"}),
      bytes({"format": "ourcana"}),
      bytes([]),
      Uint8List.fromList([0x50, 0x4B, 3, 4]),
      Uint8List(0),
    ]) {
      await expectLater(ImportFile.decode(file), throwsFormatException);
    }
  });
}
