import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/codecs/any_format.dart';
import 'package:switchboard/dart/codecs/switchboard_format.dart';
import 'package:switchboard/dart/friends.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/dart/job.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/network.dart';

/// The kinds of file to export to.
enum ExportKind {
  json("json", "application/json"),
  nbt("nbt", "application/octet-stream");

  final String extension;
  final String mimeType;
  const ExportKind(this.extension, this.mimeType);
}

Uint8List _encode((SwitchboardFormat, ExportKind) job) => switch (job.$2) {
  ExportKind.json => job.$1.toJson(),
  ExportKind.nbt => job.$1.toNbt(),
};

/// As they are, since images can't be made smaller this way.
Uint8List _zip(List<(String, Uint8List)> files) {
  final zip = Archive();
  for (final (name, bytes) in files) {
    zip.add(ArchiveFile.noCompress(name, bytes.length, bytes));
  }
  return ZipEncoder().encodeBytes(zip);
}

/// Saves a file, and answers with whether it did.
typedef SaveFile =
    Future<bool> Function(String name, Uint8List bytes, String type);

/// Reads everything of a person into one file, and puts it back.
class Backup {
  /// The most that all images in one file can have. The whole file is held in
  /// memory, more than once, also on phones.
  static const int mostImageBytes = 200 * 1024 * 1024;

  /// More than this goes into another ZIP file, so that there is no limit to
  /// how many images can be saved that way.
  static const int mostZipBytes = 100 * 1024 * 1024;

  static const int _atOnce = 6;

  static Future<Uint8List> encode(SwitchboardFormat data, ExportKind kind) =>
      compute(_encode, (data, kind));

  /// Reads a file from this app or another one.
  static Future<ImportFile> decode(Uint8List bytes) =>
      compute(ImportFile.decode, bytes);

  static int sizeOf(Iterable<CdnImage> images) =>
      images.fold(0, (sum, i) => sum + i.size);

  /// `3 avatars` or `1 image`.
  static String describe(ImageCollection c, int n) =>
      howMany(n, c == ImageCollection.avatars ? "avatar" : "image");

  static void _need(bool success, String? reason) {
    if (!success) throw Exception("The Switchboard server said no ($reason).");
  }

  static Future<void> _each<T>(
    List<T> items,
    Future<void> Function(T item) job,
    void Function(int done) progress,
  ) async {
    final left = items.iterator;
    var done = 0;
    var failed = false;
    Future<void> work() async {
      while (!failed && left.moveNext()) {
        try {
          await job(left.current);
        } catch (_) {
          failed = true;
          rethrow;
        }
        progress(++done);
      }
    }

    await Future.wait([for (var i = 0; i < _atOnce; i++) work()]);
  }

  /// The steps of [read], for the plan of a [Job].
  static List<String> readSteps(Set<ImageCollection> embed) => [
    "Alters",
    "Custom fields",
    "Front history",
    "Folders",
    "Friends and permission groups",
    "Discord settings",
    "List of images",
    for (final c in embed) c.title,
  ];

  static Transferred _transferred(JobStep step) =>
      (bytes, all) => all >= bytes && all > 0
      ? step.update("${fileSize(bytes)} of ${fileSize(all)}", bytes / all)
      : step.update("${fileSize(bytes)} so far");

  static Future<List<Alter>> _readAlters(Job job) =>
      job.step("Alters", (step) async {
        NetworkCaches.invalidate();
        final list = await NetworkInterface.requestAltersList(
          null,
          onPage: step.count,
        );
        step.update(howMany(list.alters.length, "alter"));
        return list.alters;
      });

  /// Everything of whoever is signed in. It says where all images are, and has
  /// those of the collections in [embed] themselves. Also says how many of
  /// those couldn't be found.
  static Future<(SwitchboardFormat, int)> read(
    Job job, {
    Set<ImageCollection> embed = const {},
  }) async {
    final alters = await _readAlters(job);
    final fields = await job.step("Custom fields", (step) async {
      final fields = await NetworkInterface.getDataFields();
      _need(fields.success, fields.reason);
      step.update(howMany(fields.data.length, "field"));
      return fields;
    });
    final fronts = await job.step("Front history", (step) async {
      final fronts = await NetworkInterface.getFronters(
        true,
        onTransfer: _transferred(step),
      );
      _need(fronts.success, fronts.reason);
      step.update(howMany(fronts.data.length, "entry", "entries"));
      return fronts;
    });
    final organization = await job.step("Folders", (step) async {
      final all = await NetworkInterface.getOrganization();
      step.update(howMany(all.folders.length, "folder"));
      return all;
    });
    final (access, friends) = await job.step("Friends and permission groups", (
      step,
    ) async {
      try {
        final access = await NetworkInterface.getAccessGroups();
        final friends = await NetworkInterface.getFriends();
        final all = {
          // Those from an earlier import that aren't friends yet come along.
          for (final p in [
            ...friends[FriendList.friends],
            ...friends[FriendList.imported],
          ])
            p.id: p,
        };
        step.update(
          "${howMany(access.length, "group")}, ${howMany(all.length, "friend")}",
        );
        return (access, [...all.values]);
      } on NotOnServer {
        step.update("This server has none");
        return (null, null);
      }
    });
    final discord = await job.step("Discord settings", (step) async {
      try {
        return await NetworkInterface.getDiscordSettings();
      } on NoDiscordSettings {
        step.update("This server has none");
        return null;
      }
    });
    final images = await job.step("List of images", (step) async {
      final images = <CdnImage>[];
      final found = <String>[];
      for (final (i, c) in ImageCollection.values.indexed) {
        step.update(
          [...found, "looking for ${c.name}"].join(", "),
          i / ImageCollection.values.length,
        );
        final some = await Images.list(c);
        images.addAll(some);
        found.add(describe(c, some.length));
      }
      step.update(found.join(", "));
      return images;
    });

    final wanted = images.where((i) => embed.contains(i.collection));
    if (sizeOf(wanted) > mostImageBytes) {
      throw const FormatException(
        "These images are too large for one file. Export without them, and "
        "save them as ZIP files.",
      );
    }
    final bytes = <CdnImage, Uint8List>{};
    for (final c in embed) {
      bytes.addAll(
        await _downloadAll(job, c.title, [
          for (final i in images)
            if (i.collection == c) i,
        ]),
      );
    }

    final user = MemoryState.A.currentUser;
    final mine = await NetworkInterface.getUser("");
    _need(mine.success, mine.reason);
    final alterIDs = {for (final a in alters) a.id.toString()};
    final fieldIDs = {for (final f in fields.data) f.fieldID.toString()};

    Map<String, dynamic> group(AlterGroup g) => {
      "id": g.id,
      "name": g.name,
      "color": g.color,
      "counted": ?g.counted,
      "alters": [
        for (final a in g.alters)
          if (alterIDs.contains(a)) a,
      ],
    };

    // They can still have rules for fields that are gone.
    final permissions = {
      for (final p in Permission.ofSystem) p.id,
      for (final p in Permission.all(fields.data)) p.id,
    };
    Rules rules(Rules rules) => {
      for (final e in rules.entries)
        if (permissions.contains(e.key)) e.key: e.value,
    };

    final data = <String, dynamic>{
      "format": "switchboard",
      "version": SwitchboardFormat.newest,
      "exported": DateTime.now().millisecondsSinceEpoch ~/ 1000,
      "app": MemoryState.A.applicationVersion,
      "cdn": CDN_URL,
      "user": {"id": user.ID.toString(), "name": user.Name},
      "background": ?Images.behind(
        user.ID.toString(),
        mine.data?.background,
      )?.toJson(),
      "bio": ?mine.data?.bio,
      "fields": [for (final f in fields.data) f.encode()],
      "alters": [
        for (final a in alters)
          {
            "id": a.id.toString(),
            "name": a.name,
            "avatar": a.avatarAddress ?? "",
            "banner": a.bannerAddress ?? "",
            "background": ?a.shownBackground?.toJson(),
            "subid": a.subid,
            "parent": alterIDs.contains(a.parent.toString())
                ? a.parent.toString()
                : null,
            "flags": a.flags,
            "proxy_name": a.proxyName,
            "proxies": a.proxies,
            // What was in a field that has been deleted stays with the alter,
            // where nobody can see it.
            "fields": {
              for (final f in a.fields)
                if (fieldIDs.contains(f.id.toString())) f.id.toString(): f.data,
            },
          },
      ],
      "fronting": [
        for (final f in fronts.data)
          if (alterIDs.contains(f.front.alterId)) f.front.toJson(),
      ]..sort((a, b) => (a['start'] as int).compareTo(b['start'] as int)),
      "folders": [
        for (final f in organization.folders)
          {
            ...group(f),
            "desc": f.desc,
            "parent": organization.folders.any((p) => p.id == f.parent)
                ? f.parent
                : null,
          },
      ],
      // Older files have some folders here.
      "tags": <Object>[],
      if (access != null)
        "groups": [
          for (final g in access)
            {
              "id": g.id,
              "kind": g.kind.name,
              "name": g.name,
              "all": rules(g.all),
              "alters": {
                for (final e in g.alters.entries)
                  if (alterIDs.contains(e.key)) e.key: rules(e.value),
              },
            },
        ],
      if (friends != null)
        "friends": [
          for (final f in friends)
            {"id": f.id, "name": f.name, "groups": f.groups},
        ],
      "discord": ?discord?.toJson(),
    };

    return (
      SwitchboardFormat(data, [
        for (final i in images)
          ExportImage(i.collection.name, i.name, bytes[i]),
      ]),
      wanted.length - bytes.length,
    );
  }

  /// Without those that aren't there any more.
  static Future<Map<CdnImage, Uint8List>> _downloadAll(
    Job job,
    String title,
    List<CdnImage> images,
  ) => job.step(title, (step) async {
    final found = <CdnImage, Uint8List>{};
    var size = 0;
    void show(int n) => step.count(n, images.length, ", ${fileSize(size)}");
    if (images.isNotEmpty) show(0);
    await _each(images, (image) async {
      final bytes = await _download(image);
      if (bytes == null) return;
      found[image] = bytes;
      size += bytes.length;
    }, show);
    final gone = images.length - found.length;
    step.update(
      "${found.length} downloaded, ${fileSize(size)}"
      "${gone == 0 ? "" : ", $gone couldn't be found"}",
    );
    return found;
  });

  /// Null if it isn't there any more.
  static Future<Uint8List?> _download(CdnImage image, [int tries = 3]) async {
    try {
      final reply = await NetworkInterface.dio.get<List<int>>(
        image.url,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(minutes: 2),
        ),
      );
      return Uint8List.fromList(reply.data!);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 404 || status == 410) return null;
      // One of thousands may fail for no good reason.
      if (tries <= 1) rethrow;
      return _download(image, tries - 1);
    }
  }

  static const _starts = {
    "\x89PNG": "png",
    "GIF8": "gif",
    "\xFF\xD8\xFF": "jpg",
    "RIFF": "webp",
  };

  static String _extension(Uint8List bytes) {
    final start = String.fromCharCodes(bytes.take(4));
    for (final e in _starts.entries) {
      if (start.startsWith(e.key)) return ".${e.value}";
    }
    return "";
  }

  /// Something that every system takes as part of a file's name.
  static String _fileName(String s) => String.fromCharCodes(
    s
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F\x7F]'), "_")
        .replaceAll(RegExp(r'^[ .]+'), "")
        .runes
        .take(60),
  ).trim();

  /// The steps of [saveImages] that are known before it begins.
  static List<String> zipSteps(ImageCollection c) => [
    "List of ${c.name}",
    "Alters",
    ..._partSteps(c),
  ];

  static List<String> _partSteps(ImageCollection c) => [
    c.title,
    "Writing the ZIP file",
    "Saving",
  ];

  /// Saves all of [collection] as ZIP files, which are one if there aren't too
  /// many. Each image has its name on the CDN, after that of whoever uses it.
  /// Says how many were saved, in how many files, and how many couldn't be
  /// found. Null if the person cancelled.
  static Future<({int images, int files, int missing})?> saveImages(
    ImageCollection collection,
    Job job, {
    required SaveFile save,
    int most = mostZipBytes,
  }) async {
    final images = await job.step("List of ${collection.name}", (step) async {
      final images = await Images.list(collection);
      step.update(
        "${describe(collection, images.length)}, ${fileSize(sizeOf(images))}",
      );
      return images;
    });
    final alters = await _readAlters(job);
    final names = <String, String>{};
    for (final a in alters) {
      for (final address in [
        a.avatarAddress,
        a.bannerAddress,
        a.shownBackground?.image,
      ]) {
        if (address != null) names.putIfAbsent(address, () => a.name);
      }
    }

    final parts = <List<CdnImage>>[];
    var size = 0;
    for (final image in images) {
      if (parts.isEmpty || size + image.size > most) {
        parts.add([]);
        size = 0;
      }
      parts.last.add(image);
      size += image.size;
    }

    String of(int i) =>
        parts.length == 1 ? "" : " (${i + 1} of ${parts.length})";
    job.plan([
      for (var i = 0; i < parts.length; i++)
        for (final title in _partSteps(collection)) "$title${of(i)}",
    ]);

    var saved = 0;
    final day = isoDate(DateTime.now());
    for (final (i, part) in parts.indexed) {
      final [download, write, keep] = _partSteps(collection);
      final found = await _downloadAll(job, "$download${of(i)}", part);
      if (found.isEmpty) continue;
      final bytes = await job.step("$write${of(i)}", (step) async {
        final bytes = await compute(_zip, [
          for (final MapEntry(key: image, value: bytes) in found.entries)
            (
              switch (_fileName(names[image.url] ?? "")) {
                "" => "${image.name}${_extension(bytes)}",
                final who => "$who (${image.name})${_extension(bytes)}",
              },
              bytes,
            ),
        ]);
        step.update(fileSize(bytes.length));
        return bytes;
      });
      final number = parts.length == 1 ? "" : "-${i + 1}-of-${parts.length}";
      final done = await job.step("$keep${of(i)}", (step) async {
        step.update("Choose where to keep it");
        return save(
          "switchboard-${collection.name}-$day$number.zip",
          bytes,
          "application/zip",
        );
      });
      if (!done) return null;
      saved += found.length;
    }
    return (images: saved, files: parts.length, missing: images.length - saved);
  }

  /// The steps of [write], for the plan of a [Job].
  static List<String> writeSteps(SwitchboardFormat file) => [
    if (file.embedded.isNotEmpty) ...[
      "Images that are there already",
      "Uploading images",
    ],
    "Sending your system",
  ];

  /// Puts an export into the account of whoever is signed in. With [replace],
  /// the system that is there now goes; without, only what is missing is added.
  ///
  /// Images go first. If anything fails before the end, all that changed is
  /// that some of them are there, and the next try goes on from that.
  static Future<({Map<String, int> added, int badImages})> write(
    SwitchboardFormat file,
    Job job, {
    required bool replace,
  }) async {
    final me = MemoryState.A.currentUser.ID;
    final own = file.userID == me.toString() && file.cdn == CDN_URL;
    final names = <(String, String), String>{};
    final images = [...file.embedded];
    var bad = 0;

    if (images.isNotEmpty) {
      final missing = await job.step("Images that are there already", (
        step,
      ) async {
        final there = {
          for (final c in ImageCollection.values)
            for (final i in await Images.list(c)) (c.name, i.name),
        };
        final missing = <(ExportImage, String)>[];
        for (final image in images) {
          // The same file always gives the same names, so that importing it
          // again doesn't upload anything twice.
          final name = own
              ? image.name
              : UUID.v5(me, "${image.collection}/${image.name}").toString();
          names[(image.collection, image.name)] = name;
          if (there.add((image.collection, name))) missing.add((image, name));
        }
        step.update("${images.length - missing.length} of ${images.length}");
        return missing;
      });
      await job.step("Uploading images", (step) async {
        if (missing.isNotEmpty) step.count(0, missing.length);
        await _each(missing, (upload) async {
          final (image, name) = upload;
          try {
            await Images.upload(
              ImageCollection.values.byName(image.collection),
              image.bytes!,
              name: name,
            );
          } on AtlantisException catch (e) {
            if (e.code != "wrong_type") rethrow;
            names.remove((image.collection, image.name));
            bad++;
          }
        }, (n) => step.count(n, missing.length));
        step.update(
          missing.isEmpty ? "None are missing" : "${missing.length - bad} done",
        );
      });
    }

    final added = await job.step("Sending your system", (step) async {
      final shown = _transferred(step);
      final added = await NetworkInterface.importSystem(
        _moveImages(file, me.toString(), names),
        replace: replace,
        onTransfer: (bytes, all) => bytes < all
            ? shown(bytes, all)
            : step.update(
                replace
                    ? "The server is replacing everything"
                    : "The server is adding what is missing",
              ),
      );
      step.update("Done");
      return added;
    });
    return (added: added, badImages: bad);
  }

  /// Makes everything refer to the images of [me]. Those that aren't in the
  /// file are left where they are, in the account that they are from.
  static Map<String, dynamic> _moveImages(
    SwitchboardFormat file,
    String me,
    Map<(String, String), String> names,
  ) {
    final address = RegExp(
      "${RegExp.escape("${file.cdn}/files/")}(avatars|images)/"
      "${RegExp.escape(file.userID)}/([a-z0-9][a-z0-9_-]{0,63})",
    );
    // An address has nothing that JSON writes in another way.
    dynamic move(Object? part) => json.decode(
      json.encode(part).replaceAllMapped(address, (m) {
        final name = names[(m[1]!, m[2]!)];
        return name == null
            ? m[0]!
            : Images.urlOf(ImageCollection.values.byName(m[1]!), me, name);
      }),
    );
    String image(String reference) {
      // Alters refer to one's own by their name.
      final mine = Images.urlOf(ImageCollection.images, me, "");
      if (reference.startsWith(mine)) return reference.substring(mine.length);
      if (!RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$').hasMatch(reference) ||
          reference == UUID.ZERO.toString()) {
        return reference;
      }
      final name = names[("images", reference)];
      if (name != null) return name;
      return file.userID == me && file.cdn == CDN_URL
          ? reference
          : "${file.cdn}/files/images/${file.userID}/$reference";
    }

    // The server checks the rest of it.
    Object? background(Object? b) => b is Map && b['image'] is String
        ? {...b, "image": image(b['image'])}
        : b;

    return {
      ...file.data,
      "background": background(move(file.data['background'])),
      "bio": move(file.data['bio']),
      "alters": [
        for (final a in move(file.data['alters']) as List)
          {
            ...a as Map<String, dynamic>,
            "background": background(a['background']),
            "avatar": image(a['avatar'] as String? ?? ""),
            "banner": image(a['banner'] as String? ?? ""),
          },
      ],
      "folders": move(file.data['folders']),
    };
  }
}
