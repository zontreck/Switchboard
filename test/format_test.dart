/// Also for browsers: `flutter test --platform chrome test/format_test.dart`
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:libac_dart/nbt/NbtIo.dart';
import 'package:libac_dart/nbt/impl/CompoundTag.dart';
import 'package:libac_dart/nbt/impl/LongTag.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboard/pages/progress_bar.dart';
import 'package:switchboard/pages/seal_field.dart';
import 'package:switchboard/dart/codecs/switchboard_format.dart';

const cdn = "https://cdn.example.com";

/// Always the same, whatever the platform.
SwitchboardFormat example({int alters = 40, int fronts = 3000}) {
  final random = Random(7);
  String id(String kind, int n) => UUID.v5(UUID.ZERO, "$kind$n").toString();
  final me = id("user", 0);
  final texts = ["Loves tea 🍵 and naps", "Älteste", "", "x\u0000y"];
  var time = 1500000000;
  return SwitchboardFormat(
    {
      "format": "switchboard",
      "version": 1,
      "exported": 1798416000,
      "app": "0.4.1",
      "cdn": cdn,
      "user": {"id": me, "name": "ann"},
      "fields": [
        {"id": id("field", 0), "name": "Description", "type": -1, "order": 0},
        {"id": id("field", 1), "name": "Color", "type": -2, "order": 1},
        {"id": id("field", 2), "name": "Odd", "type": 0, "order": 999},
      ],
      "alters": [
        for (var i = 0; i < alters; i++)
          {
            "id": id("alter", i),
            "name": "Alter $i",
            "avatar": switch (i % 4) {
              0 => "$cdn/files/avatars/$me/${id("image", i)}",
              1 => id("image", i),
              2 => "https://elsewhere.example.com/$i.png",
              _ => "",
            },
            "banner": i == 0 ? id("banner", i) : "",
            "subid": i,
            "parent": i.isOdd ? id("alter", 0) : null,
            "flags": i == 3 ? 1 : 0,
            "proxy_name": i == 1 ? "Al" : "",
            "proxies": [if (i.isEven) "a$i:text"],
            "fields": {
              id("field", 0): {
                "type": 1,
                "data": i == 5 ? "é🦊" * 30000 : texts[i % 4],
              },
              id("field", 1): {
                "type": 2,
                "data": [255, i, 2, 3],
              },
              if (i < 8)
                id("field", 2): {
                  "type": 0,
                  "data": [
                    null,
                    true,
                    1798416000123,
                    -5000000000,
                    1.5,
                    <dynamic>[],
                    ["a", 1, null],
                    {r"$json": 1},
                  ][i],
                },
            },
          },
      ],
      "fronting": [
        for (var i = 0; i < fronts; i++)
          {
            "alter": id("alter", random.nextInt(alters)),
            "start": time += random.nextInt(90000),
            "end": i > fronts - 3 ? 0 : time + random.nextInt(90000),
          },
      ],
      "folders": [
        {
          "id": id("folder", 0),
          "name": "In",
          "color": "FF112233",
          "counted": false,
          "alters": [id("alter", 3), id("alter", 1)],
          "desc": "d",
          "parent": id("folder", 1),
        },
        {
          "id": id("folder", 1),
          "name": "Out",
          "color": "",
          "alters": <String>[],
          "desc": "",
          "parent": null,
        },
      ],
      "tags": [
        {
          "id": id("tag", 0),
          "name": "T",
          "color": "",
          "alters": [id("alter", 2)],
        },
      ],
      "groups": [
        {
          "id": id("group", 0),
          "kind": "custom",
          "name": "Close",
          "all": {"visible": true},
          "alters": {
            id("alter", 2): {"name": false},
          },
        },
      ],
      "friends": <Map<String, dynamic>>[],
      "background": {
        "type": "gradient",
        "colors": ["#102030", "#405060"],
        "shape": "glow",
        "angle": 0,
        "dim": 10,
      },
      "bio": "We are **five** 🌻",
    },
    [
      ExportImage("avatars", id("image", 0), Uint8List.fromList([0, 128, 255])),
      ExportImage("images", id("image", 1), Uint8List(0)),
    ],
  );
}

void same(SwitchboardFormat a, SwitchboardFormat b) {
  expect(a.data, b.data);
  expect(
    [
      for (final i in a.images)
        (
          i.collection,
          i.name,
          i.bytes == null ? null : base64.encode(i.bytes!),
        ),
    ],
    [
      for (final i in b.images)
        (
          i.collection,
          i.name,
          i.bytes == null ? null : base64.encode(i.bytes!),
        ),
    ],
  );
}

void main() {
  test("both kinds hold everything", () {
    final file = example();
    final js = file.toJson(), nbt = file.toNbt();
    same(SwitchboardFormat.decode(js), example());
    same(SwitchboardFormat.decode(nbt), example());
    expect(nbt[0], 0x1F, reason: "compressed");
    // The one from the other also gives the same file again.
    expect(SwitchboardFormat.decode(nbt).toJson(), js);
    printOnFailure("JSON ${js.length}, NBT ${nbt.length}");
    expect(nbt.length * 8, lessThan(js.length));
  });

  test("lists of colors stay as they are", () {
    final file = example(alters: 4, fronts: 1);
    final alters = file.data["alters"] as List;
    for (final (i, colors) in [
      [
        [255, 1, 2, 3],
        [0, 0, 0, 0],
      ],
      [
        [128, 255, 255, 255],
      ],
      <List<int>>[],
      [
        [
          [255, 1, 2, 3, "Moss"],
          [255, 1, 2, 3],
        ],
        [
          [255, 0, 0, 0],
        ],
      ],
    ].indexed) {
      final fields = alters[i]["fields"] as Map;
      fields[fields.keys.first] = {"type": 5, "data": colors, "names": i.isOdd};
    }
    same(SwitchboardFormat.decode(file.toJson()), file);
    same(SwitchboardFormat.decode(file.toNbt()), file);
  });

  test("progress bars stay as they are", () {
    final file = example();
    final alters = file.data["alters"] as List;
    for (final (i, data) in [
      [0, {}],
      Progress(percent: 42).toJson(),
      Progress(
        percent: 100,
        style: ProgressStyle.ring,
        motion: ProgressMotion.stripes,
        second: const Color(0xFF112233),
        round: false,
      ).toJson(),
    ].indexed) {
      final fields = alters[i]["fields"] as Map;
      fields[fields.keys.first] = {"type": 6, "data": data};
    }
    same(SwitchboardFormat.decode(file.toJson()), file);
    same(SwitchboardFormat.decode(file.toNbt()), file);
  });

  test("seals stay as they are", () {
    final file = example();
    final alters = file.data["alters"] as List;
    for (final (i, look) in [
      SealLook(),
      SealLook(on: true),
      SealLook(
        on: true,
        size: SealSize.huge,
        place: SealPlace.top,
        side: SealSide.right,
      ),
    ].indexed) {
      final fields = alters[i]["fields"] as Map;
      fields[fields.keys.first] = {"type": 7, "data": look.toJson()};
    }
    same(SwitchboardFormat.decode(file.toJson()), file);
    same(SwitchboardFormat.decode(file.toNbt()), file);
  });

  test("links to images take little space", () {
    final file = example();
    final id = UUID.v5(UUID.ZERO, "x").toString();
    final linked = SwitchboardFormat(file.data, [
      ExportImage("avatars", id),
      ExportImage("images", id, Uint8List.fromList([1])),
    ]);
    // A banner as a link, as an ID, and somebody else's.
    file.data["alters"][1]["banner"] = "$cdn/files/images/${file.userID}/$id";
    file.data["alters"][2]["banner"] = id;
    file.data["alters"][3]["banner"] = "$cdn/files/images/$id/$id";
    same(SwitchboardFormat.decode(linked.toNbt()), linked);
    same(SwitchboardFormat.decode(linked.toJson()), linked);
  });

  test("an empty system", () {
    final file = example(alters: 0, fronts: 0);
    for (final kind in ["folders", "tags", "fields"]) {
      file.data[kind] = <dynamic>[];
    }
    same(SwitchboardFormat.decode(file.toNbt()), file);
    same(SwitchboardFormat.decode(file.toJson()), file);
  });

  test("64-bit numbers are exact, also in a browser", () {
    final n = Int64.parseInt("9007199254740993");
    final tag = CompoundTag()..put("n", LongTag.valueOf64(n));
    final back = NbtIo.readFromStream(NbtIo.writeToStreamCompressed(tag));
    expect((back as CompoundTag)["n"]!.asLong64().toString(), "$n");
  });

  test("what isn't an export, or is damaged, is refused", () {
    Matcher fails<T>() => throwsA(isA<T>());
    Uint8List text(String s) => utf8.encode(s);
    for (final s in ["", "hello", "[]", "{}", '{"format":"other"}']) {
      expect(
        () => SwitchboardFormat.decode(text(s)),
        fails<UnknownFormat>(),
        reason: s,
      );
    }
    expect(
      () => SwitchboardFormat.decode(
        text('{"format":"switchboard","version":2}'),
      ),
      fails<NewerFormat>(),
    );
    expect(
      () => SwitchboardFormat.decode(
        text('{"format":"switchboard","version":1}'),
      ),
      fails<FormatException>(),
    );
    final other = NbtIo.writeToStreamCompressed(CompoundTag());
    expect(() => SwitchboardFormat.decode(other), fails<UnknownFormat>());

    final nbt = example(fronts: 50).toNbt();
    for (var cut = 0; cut < nbt.length; cut += nbt.length ~/ 40) {
      expect(
        () => SwitchboardFormat.decode(Uint8List.sublistView(nbt, 0, cut)),
        fails<FormatException>(),
        reason: "$cut",
      );
    }
    final plain = NbtIo.writeToStream(NbtIo.readFromStream(nbt) as CompoundTag);
    for (var at = 0; at < 600; at++) {
      final broken = Uint8List.fromList(plain)..[at] ^= 0x5A;
      try {
        SwitchboardFormat.decode(broken);
      } on FormatException catch (_) {}
    }
    expect(
      () => SwitchboardFormat.decode(
        SwitchboardFormat(example().data, [
          ExportImage("images", "../../someone", Uint8List(1)),
        ]).toJson(),
      ),
      fails<FormatException>(),
    );
  });

  test("files go from one platform to the other", () {
    // Written by `dart:io` and by a browser, which compress differently.
    final small = example(alters: 9, fronts: 20);
    (small.data["alters"] as List).removeAt(5);
    final gone = UUID.v5(UUID.ZERO, "alter5").toString();
    (small.data["fronting"] as List).removeWhere((f) => f["alter"] == gone);
    // They are from before these were there.
    small.data
      ..remove("background")
      ..remove("bio")
      ..remove("groups")
      ..remove("friends");
    (small.data["folders"] as List).first.remove("counted");
    for (final file in crossFiles) {
      same(SwitchboardFormat.decode(base64.decode(file)), small);
    }
  });
}

const crossFiles = [
  // dart:io
  "H4sIAAAAAAAAE7WWf2wTZRjHn/vR9taWZSxEAjGylIlE1629bt26aHAMOqsgG+tQBFmu"
      "vXdt4XZX7m6wZWxsYSCicxJUIOAgREUNQYUQh9uMGcYIJJBolggYQIOwYPgDokF+SPX6"
      "9se1Cxl/wCXN0+ft8336fJ73edvXDJb6tRE1GA5InMwzYPRKcjOngkVJr1JgWoJkJSKJ"
      "AEDQwMxvjUqyingAgFXOT7oYoKqiUTA4ikuLnQxQ1bwIU8OqGlUqS0qCvFiMWrnmqICK"
      "g1KzGegGBckWIH2anj64dfZ7sfV16tZ1HSsn9RMdDNAvc80IKE4UIQeM3ggSeMUMAFRK"
      "k/9T35571tqrg2Tt2bLjzx5IaizzkBKUI1E1IokU0P62KIrFYjFICbesAv8kX92UgbW9"
      "bZ+6FvqSQkO1JEhyWnKPAsMimUeyBpyWD8z+/rarb9ml7Xe6r08LnVBTtS7i+YRYa0la"
      "TF3REKoEFclxBCaV6q+hr87JvzfmDu/P/zK/s7cnmcoUDy5wWMBYtYZTOa0Cg5Z0bHCq"
      "7azN/+bOu+G9Jg+IFjDO5UQRJQOIm5evHq3prN/RXbO3avYX6ytywFQrS60RpDBxChPn"
      "qFRRq2pO95RwUECruGqCAZrnVA6mLZDWIKVARVzBtb1D14aPFHAiXyByUQXMQDjTCtKS"
      "UADQABAD/JDxDpiBYBkwFK5UJBEea7dpGlulo8imKWyVYosgdACkW7vjwo7R47/U5u/0"
      "XvtXXHJhLKsfzux+EAsvNx4crmw498F0krh3y76OAkN9SyCejKDAWMvJSFS1ehjI0frQ"
      "Fk9HVgkT8TPHegQVKSqaGJfIwE2HAoFDCT2hf+V59wFo3PLxD2LP87MiH2URskyKcGby"
      "6CBBQWvDSEb6A1TCFkfFkA6XHL/T7APtNExMSN6PkE6GEvuO3uDb9aA19LHi4Ok62Pbh"
      "ifOf/XhyZhaoS1c6lbFTFBi8AhdStBonqp1u/a6rbeL6qQnq18766O1c0Nffs/Hs5o39"
      "i//cvW/6Ybn/dFNW/aXjjuYmcrRuk+OV4La/2flF9iv5OkB6/N6UPvJTSN8P2ohD5/wD"
      "yScF/TS5fU6L0JC7v3B40snpM2qyoN0PPJ3urOk0ju+A+2FNp/F+oGYcmvoBsi6zcbYi"
      "Z5H2s/N6Brcpb3D1b7WNazbMeP/n8/WLP8/iLteRmDKG9SENqOlBESzttvgbW6WzI4Mg"
      "19v94pU/Vmze3AV3z1wckLMIKsaN6+NP+AR18vJDO3t7bhwju1kdIjN+syoe+bgyqRZo"
      "1IxXlkQ1IoYsYIgTAEB+Yq8hoTIlUEidJRKfUbqXSRerWcIKhnqVk9VETlgabj+C0x7c"
      "h23g67ghVkzF/pPfYH+RAft1Lmzrt+H1PCv23/Fg2zAXrz9zEftvzcPWuB6vD/Via2/B"
      "67/uwf4tnxWMC5AYUsPJ4oDI7cdBwVzsT3kJ+52zsD2dKH7yGP68+m1slz2H1wdKsV+3"
      "Avt9W7AduYPtmUPY5nXiOPcg9q27sG16I5Z4IAdMXkngE/cYMjV9l0rCp45cWDqy59ui"
      "16r8hU8lp4/0iUziWgWM1+t0sqzLxWTc0IDg9SeKsCRvSrp50F2+jlrfjVgCy/MOj+wa"
      "Wz10/Ub68tWi6qUAOUD7uVC8UCIlN76wn7254dW84ZGLpw6P7laScsKvF+N/9Bww+pq5"
      "EMKsDJirJUFAwXjRJi5+mFL6QlQRCDjLWdbOcyxrLyut8Ng9nqag3V3BORzlLo/D4UYm"
      "oOfhoaegKwaZGY2R+HelEpbyyF3WxCF7gHdx9rIyPmD3uJ2c3cE6nE2oycPy5cF0wv+f"
      "/wCxL4ovxAsAAA==",
  // Chrome
  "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"
      "jf8BsS+KL8QLAAA=",
];
