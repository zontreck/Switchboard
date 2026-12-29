import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/support.dart';

import 'support.dart';

class _Support extends Support {
  int asked = 0;

  /// What the store will say.
  String? really;
  @override
  Future<void> start() async {}
  @override
  Future<void> refresh() async {
    asked++;
    active = really;
  }

  @override
  Future<List<SupportOffer>> offers() async => [];
  @override
  Future<void> choose(SupportOffer offer) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final gif = Uint8List.fromList(utf8.encode("GIF89a, or so"));
  const images = ImageCollection.images, avatars = ImageCollection.avatars;

  /// Of the collection `images`.
  late Set<String> files;
  late Set<String> faces;
  late FakeServer server;
  late _Support support;
  late bool employee;
  int people = 0;
  final tiers = supportTiers.keys.toList();
  final usual = Images.limits;

  setUp(() async {
    Images.limits = {
      null: 3,
      for (final (i, t) in tiers.indexed) t: i < 3 ? 4 + i : null,
    };
    MemoryState.A.currentUser.ID = UUID.parse(
      "00000000-0000-4000-8000-${'${++people}'.padLeft(12, '0')}",
    );
    employee = false;
    files = {"a", "b"};
    faces = {};
    server = FakeServer((c) {
      final name = c.uri.pathSegments.last;
      if (c.uri.path == "/auth/me") {
        return (
          200,
          {
            "account": {"employee": employee},
          },
        );
      }
      if (c.uri.path.startsWith("/auth")) {
        final exp = DateTime.now().add(const Duration(hours: 1));
        final claims = base64Url.encode(
          utf8.encode(json.encode({"exp": exp.millisecondsSinceEpoch ~/ 1000})),
        );
        return (200, {"access_token": "x.$claims.x", "refresh_token": "r"});
      }
      final kept = c.uri.path.startsWith("/files/avatars/") ? faces : files;
      if (c.method == "PUT") kept.add(name);
      if (c.method == "DELETE") kept.remove(name);
      return (
        200,
        {
          "files": [
            for (final f in kept) {"name": f},
          ],
        },
      );
    });
    Atlantis.A = Atlantis(dio: server.dio, store: MemoryStore());
    await Atlantis.A.signIn("river", "secret");
    Support.A = support = _Support();
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    Images.limits = usual;
  });

  test("the usual limits", () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    Images.limits = usual;
    expect(
      [
        for (final t in [null, ...tiers]) usual[t],
      ],
      [7000, 15000, 30000, 60000, null],
    );
    expect(
      "${ImageLimitException(images)}",
      contains("up to 7,000 images without"),
    );
    support.active = tiers[1];
    expect(
      "${ImageLimitException(images)}",
      contains("30,000 images with the Star"),
    );
    expect(Images.thousands(999), "999");
    expect(Images.thousands(1234567), "1,234,567");
  });

  for (final (i, tier) in tiers.indexed.take(3)) {
    test("${supportTiers[tier]} has its own limit", () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      support.really = tier;
      while (files.length < 4 + i) {
        await Images.upload(images, gif);
      }
      await expectLater(
        Images.upload(images, gif),
        throwsA(isA<ImageLimitException>()),
      );
      expect(files, hasLength(4 + i));
    });
  }

  test("avatars and other images each have their own limit", () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    for (int i = 0; i < 3; i++) {
      await Images.upload(avatars, gif);
    }
    await expectLater(
      Images.upload(avatars, gif),
      throwsA(
        isA<ImageLimitException>().having(
          (e) => "$e",
          "names them",
          contains("3 avatars"),
        ),
      ),
    );
    // There were two, so one fits, whatever the avatars are up to.
    final image = await Images.upload(images, gif);
    await expectLater(
      Images.upload(images, gif),
      throwsA(isA<ImageLimitException>()),
    );
    expect((faces.length, files.length), (3, 3));

    // What an alter refers to them by leads to the right place.
    final face = (await Images.list(avatars)).first;
    expect(face.reference, contains("/files/avatars/"));
    expect(image.reference, image.name);
    for (final i in [face, image]) {
      expect(Images.resolve(i.owner, i.reference), i.url);
    }
    await Images.deleteAll();
    expect([...faces, ...files], isEmpty);
  });

  test("larger tiers start at once, smaller ones later", () {
    expect(isUpgrade(tiers[0], tiers[3]), true);
    expect(isUpgrade(tiers[3], tiers[2]), false);
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    test("a phone stops at the limit: ${platform.name}", () async {
      debugDefaultTargetPlatformOverride = platform;
      await Images.upload(images, gif);
      await expectLater(
        Images.upload(images, gif),
        throwsA(isA<ImageLimitException>()),
      );
      expect(files, hasLength(3));
      expect(support.asked, 1, reason: "the store may know better");
      // Room again.
      await Images.delete(
        (await Images.list(images)).firstWhere((i) => i.name == "a"),
      );
      await Images.upload(images, gif);
      // Deleted on another device.
      files.remove("b");
      await Images.upload(images, gif);
      expect(files, hasLength(3));
    });
  }

  test("the largest lifts it, and ending one deletes nothing", () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    support.really = tiers.last;
    for (int i = 0; i < 4; i++) {
      await Images.upload(images, gif);
    }
    expect(files, hasLength(6));
    support.active = support.really = null;
    await expectLater(
      Images.upload(images, gif),
      throwsA(isA<ImageLimitException>()),
    );
    expect(files, hasLength(6));
  });

  test("employees have no limit, until somebody else signs in", () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    employee = true;
    for (int i = 0; i < 4; i++) {
      await Images.upload(images, gif);
    }
    expect(files, hasLength(6));
    expect(Images.limit, null);

    employee = false;
    await Atlantis.A.signOut();
    expect(Images.limit, 3);
    await Atlantis.A.signIn("finn", "secret");
    await expectLater(
      Images.upload(images, gif),
      throwsA(isA<ImageLimitException>()),
    );
  });

  test("who isn't known to be an employee keeps the limit", () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final usually = server.answer;
    server.answer = (c) => c.uri.path == "/auth/me" ? (503, {}) : usually(c);
    await Images.upload(images, gif);
    await expectLater(
      Images.upload(images, gif),
      throwsA(isA<ImageLimitException>()),
    );
  });

  for (final platform in [
    TargetPlatform.linux,
    TargetPlatform.windows,
    TargetPlatform.macOS, // The one that isn't from the store.
  ]) {
    test("no limit elsewhere: ${platform.name}", () async {
      debugDefaultTargetPlatformOverride = platform;
      for (int i = 0; i < 4; i++) {
        await Images.upload(images, gif);
      }
      expect(files, hasLength(6));
    });
  }
}
