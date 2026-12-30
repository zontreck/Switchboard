import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:switchboardd/migrations.dart';
import 'package:switchboardd/server/atlantis.dart';
import 'package:switchboardd/server/image_migration.dart';
import 'package:test/test.dart';

const id = "11111111-1111-4111-8111-111111111111";
const cdn = "https://cdn.example.com";

void main() {
  Map<String, dynamic> answer([Map<String, dynamic> more = const {}]) => {
    "active": true,
    "account_id": id,
    "username": "ann",
    "role": "user",
    ...more,
  };

  group("what a token allows", () {
    test("somebody signed in may write, an administrator everything", () {
      expect(identityFromIntrospection(answer())!.access, TokenAccess.write);
      final admin = identityFromIntrospection(answer({"role": "admin"}))!;
      expect(admin.isAdmin, isTrue);
    });
    test("a personal token goes by its own access, not by the role", () {
      TokenAccess of(Object? access) => identityFromIntrospection(
        answer({"role": "admin", "access": access}),
      )!.access;
      expect(of("read"), TokenAccess.read);
      expect(of("write"), TokenAccess.write);
      expect(of("admin"), TokenAccess.admin);
      expect(of("new"), TokenAccess.read);
      expect(of(null), TokenAccess.read);
    });
    test("inactive or broken answers are nobody", () {
      expect(identityFromIntrospection(answer())!.employee, isNull);
      for (final employee in [true, false]) {
        final who = identityFromIntrospection(answer({"employee": employee}));
        expect(who!.employee, employee);
        expect(who.isAdmin, isFalse);
      }
      expect(identityFromIntrospection({"active": false}), isNull);
      expect(identityFromIntrospection(answer({"account_id": "x"})), isNull);
      expect(identityFromIntrospection(answer({"active": "true"})), isNull);
    });
    test("machine tokens and nonsense aren't passed on", () {
      expect(looksLikeToken("atl_${'a' * 40}"), isFalse);
      expect(looksLikeToken("hello"), isFalse);
      expect(looksLikeToken("atp_${'a' * 40}"), isTrue);
      expect(looksLikeToken("a.b.c"), isTrue);
    });
  });

  group("asking Atlantis", () {
    late int asked;
    late DateTime now;
    late Map<String, dynamic> Function() reply;
    late Atlantis atlantis;
    setUp(() {
      asked = 0;
      now = DateTime(2026);
      reply = answer;
      atlantis = Atlantis(
        (_) async {
          asked++;
          return reply();
        },
        onSeen: (_) async {},
        now: () => now,
      );
    });
    test("an answer counts for a minute", () async {
      await atlantis.identify("a.b.c");
      await atlantis.identify("a.b.c");
      expect(asked, 1);
      now = now.add(const Duration(seconds: 61));
      await atlantis.identify("a.b.c");
      expect(asked, 2);
    });
    test("many at once ask once", () async {
      await Future.wait([
        for (var i = 0; i < 5; i++) atlantis.identify("a.b.c"),
      ]);
      expect(asked, 1);
    });
    test("being away isn't a bad token, and isn't remembered", () async {
      reply = () => throw Exception("away");
      await expectLater(
        atlantis.identify("a.b.c"),
        throwsA(isA<AtlantisUnavailable>()),
      );
      reply = answer;
      expect(await atlantis.identify("a.b.c"), isNotNull);
    });
  });

  test("WebP becomes PNG, and PNG and GIF stay", () {
    // One lossless WebP pixel.
    final webp = base64Decode(
      "UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA==",
    );
    final made = forCdn(webp);
    expect(made.converted, isTrue);
    final image = img.decodePng(made.bytes)!;
    expect((image.width, image.height), (1, 1));
    expect(forCdn(made.bytes).converted, isFalse);
    final gif = img.encodeGif(img.Image(width: 1, height: 1));
    final kept = forCdn(gif);
    expect((kept.type, kept.converted, kept.bytes), ("image/gif", false, gif));
    expect(() => forCdn(Uint8List(0)), throwsFormatException);
    expect(() => forCdn(utf8.encode("<html>")), throwsA(anything));
  });

  test("folder colors of both kinds", () {
    expect(folderColor("[0,0,0,0]"), "");
    expect(folderColor("[255, 1, 2, 171]"), "FF0102AB");
    expect(folderColor("ff00aa00"), "FF00AA00");
    expect(folderColor("red"), "");
  });

  test("only staff can migrate images, which shows at once", () async {
    var staff = false, broken = false;
    final asked = <String>[];
    final server = await HttpServer.bind("127.0.0.1", 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) async {
      await r.drain<void>();
      final login = r.uri.path == "/auth/login";
      if (!login) asked.add(r.uri.path);
      final upload = r.method == "PUT";
      r.response.statusCode = upload && broken
          ? 500
          : login || staff
          ? 200
          : 403;
      r.response.write(
        json.encode(
          login
              ? {"access_token": "a", "refresh_token": "r"}
              : upload && broken
              ? {
                  "error": {"message": "Something went wrong."},
                }
              : staff
              ? {"files": [], "next": null, "sha256": "x"}
              : {
                  "error": {"message": "Only staff see everyone's files."},
                },
        ),
      );
      await r.response.close();
    });
    final url = "http://127.0.0.1:${server.port}";
    final said = <String>[];
    final store = CdnImageStore(
      atlantis: Uri.parse(url),
      cdnUrl: url,
      log: said.add,
      waits: const [Duration.zero],
    );
    await store.signIn("river", "secret");
    await expectLater(
      store.checkAccess(),
      throwsA(
        isA<HttpException>().having(
          (e) => e.message,
          "message",
          allOf(contains("Only staff"), contains("developer or admin")),
        ),
      ),
    );
    staff = true;
    asked.clear();
    await store.checkAccess();
    const test = "00000000-0000-4000-8000-000000000000/test";
    expect(asked, [
      "/files/avatars",
      "/files/avatars/$test",
      "/files/avatars/$test",
      "/files/images",
      "/files/images/$test",
      "/files/images/$test",
    ]);
    expect(said, isEmpty);

    // A CDN that can't store anything.
    broken = true;
    await expectLater(
      store.checkAccess(),
      throwsA(
        isA<HttpException>().having(
          (e) => e.message,
          "message",
          allOf(contains("answered 500"), contains("65532")),
        ),
      ),
    );
    expect(said, hasLength(1));
  });

  test("files on the CDN are read and deleted", () async {
    final files = {
      "/files/images/own/pic": [0x89, 0x50, 0xFF, 0x00],
    };
    final server = await HttpServer.bind("127.0.0.1", 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) async {
      await r.drain<void>();
      if (r.uri.path == "/auth/login") {
        r.response.write('{"access_token": "a", "refresh_token": "r"}');
      } else if (!files.containsKey(r.uri.path)) {
        r.response.statusCode = 404;
        r.response.write('{"error": {"message": "No such file."}}');
      } else if (r.method == "DELETE") {
        files.remove(r.uri.path);
        r.response.statusCode = 204;
      } else {
        r.response.headers.contentType = ContentType("image", "png");
        r.response.add(files[r.uri.path]!);
      }
      await r.response.close();
    });
    final url = "http://127.0.0.1:${server.port}";
    final store = CdnImageStore(atlantis: Uri.parse(url), cdnUrl: url);
    await store.signIn("river", "secret");
    final file = await store.get("images", "own", "pic");
    expect(file.type, "image/png");
    expect(file.bytes, [0x89, 0x50, 0xFF, 0x00]);
    await store.delete("images", "own", "pic");
    await expectLater(
      store.get("images", "own", "pic"),
      throwsA(
        isA<HttpException>().having(
          (e) => e.message,
          "message",
          contains("No such file."),
        ),
      ),
    );
  });

  test("old image addresses, and only those, are rewritten", () {
    dynamic go(dynamic v) => rewriteImageUrls(v, {id: "images/own"}, cdn);
    expect(
      go({
        "A": ["![x](https://api.systemswitchboard.com/images/$id?t=1) y"],
      }),
      {
        "A": ["![x]($cdn/files/images/own/$id) y"],
      },
    );
    expect(
      go("https://apitest.systemswitchboard.com/avatar/$id"),
      "$cdn/files/images/own/$id",
    );
    expect(
      rewriteImageUrls("https://api.systemswitchboard.com/avatar/$id", {
        id: "avatars/own",
      }, cdn),
      "$cdn/files/avatars/own/$id",
    );
    const unknown =
        "https://api.systemswitchboard.com/images/22222222-2222-4222-8222-222222222222";
    expect(go(unknown), unknown);
    expect(
      go("https://evil.example/images/$id"),
      "https://evil.example/images/$id",
    );
    expect(go(5), 5);
  });
}
