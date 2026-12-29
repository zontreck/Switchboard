import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/codecs/any_format.dart';
import 'package:switchboard/dart/codecs/switchboard_format.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboardd/network.dart';

/// What is going on, and how far along it is, from 0 to 1, if that is known.
typedef Progress = void Function(String text, [double? done]);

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

/// Reads everything of a person into one file, and puts it back.
class Backup {
  /// The most that all images in one file can have. The whole file is held in
  /// memory, more than once, also on phones.
  static const int mostImageBytes = 200 * 1024 * 1024;

  static const int _atOnce = 6;

  static Future<Uint8List> encode(SwitchboardFormat data, ExportKind kind) =>
      compute(_encode, (data, kind));

  /// Reads a file from this app or another one.
  static Future<ImportFile> decode(Uint8List bytes) =>
      compute(ImportFile.decode, bytes);

  static Future<List<CdnImage>> allImages() async => [
    for (final c in ImageCollection.values) ...await Images.list(c),
  ];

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

  /// Everything of whoever is signed in, with the images in [images]. Also says
  /// how many of those couldn't be read.
  static Future<(SwitchboardFormat, int)> read(
    List<CdnImage> images,
    Progress progress,
  ) async {
    progress("Reading your system");
    NetworkCaches.invalidate();
    final alters = (await NetworkInterface.requestAltersList(null)).alters;
    final fields = await NetworkInterface.getDataFields();
    _need(fields.success, fields.reason);
    final fronts = await NetworkInterface.getFronters(true);
    _need(fronts.success, fronts.reason);
    final organization = await NetworkInterface.getOrganization();

    final user = MemoryState.A.currentUser;
    final alterIDs = {for (final a in alters) a.id.toString()};
    final fieldIDs = {for (final f in fields.data) f.fieldID.toString()};

    Map<String, dynamic> group(AlterGroup g) => {
      "id": g.id,
      "name": g.name,
      "color": g.color,
      "alters": [
        for (final a in g.alters)
          if (alterIDs.contains(a)) a,
      ],
    };

    final data = <String, dynamic>{
      "format": "switchboard",
      "version": SwitchboardFormat.newest,
      "exported": DateTime.now().millisecondsSinceEpoch ~/ 1000,
      "app": MemoryState.A.applicationVersion,
      "cdn": CDN_URL,
      "user": {"id": user.ID.toString(), "name": user.Name},
      "fields": [for (final f in fields.data) f.encode()],
      "alters": [
        for (final a in alters)
          {
            "id": a.id.toString(),
            "name": a.name,
            "avatar": a.avatarUrl,
            "banner": a.bannerUrl,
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
      "tags": [for (final t in organization.tags) group(t)],
    };

    final found = List<ExportImage?>.filled(images.length, null);
    await _each(
      [for (final (i, image) in images.indexed) (i, image)],
      (job) async {
        final (i, image) = job;
        final bytes = await _download(image);
        if (bytes == null) return;
        found[i] = ExportImage(image.collection.name, image.name, bytes);
      },
      (n) =>
          progress("Reading image $n of ${images.length}", n / images.length),
    );
    final whole = [...found.nonNulls];
    return (SwitchboardFormat(data, whole), images.length - whole.length);
  }

  /// Null if it isn't there any more.
  static Future<Uint8List?> _download(CdnImage image) async {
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
      rethrow;
    }
  }

  /// Puts an export into the account of whoever is signed in. With [replace],
  /// the system that is there now goes; without, only what is missing is added.
  ///
  /// Images go first. If anything fails before the end, all that changed is
  /// that some of them are there, and the next try goes on from that.
  static Future<({Map<String, int> added, int badImages})> write(
    SwitchboardFormat file, {
    required bool replace,
    required Progress progress,
  }) async {
    final me = MemoryState.A.currentUser.ID;
    final own = file.userID == me.toString() && file.cdn == CDN_URL;
    final names = <(String, String), String>{};
    var bad = 0;

    if (file.images.isNotEmpty) {
      progress("Looking for images that are there already");
      final there = {
        for (final i in await allImages()) (i.collection.name, i.name),
      };
      final missing = <(ExportImage, String)>[];
      for (final image in file.images) {
        final key = (image.collection, image.name);
        // The same file always gives the same names, so that importing it again
        // doesn't upload anything twice.
        final name = own
            ? image.name
            : UUID.v5(me, "${image.collection}/${image.name}").toString();
        names[key] = name;
        if (there.add((image.collection, name))) missing.add((image, name));
      }
      await _each(
        missing,
        (job) async {
          final (image, name) = job;
          try {
            await Images.upload(
              ImageCollection.values.byName(image.collection),
              image.bytes,
              name: name,
            );
          } on AtlantisException catch (e) {
            if (e.code != "wrong_type") rethrow;
            names.remove((image.collection, image.name));
            bad++;
          }
        },
        (n) => progress(
          "Uploading image $n of ${missing.length}",
          n / missing.length,
        ),
      );
    }

    progress(replace ? "Replacing your system" : "Adding what is missing");
    final data = own ? file.data : _moveImages(file, me.toString(), names);
    final added = await NetworkInterface.importSystem(data, replace: replace);
    return (added: added, badImages: bad);
  }

  /// Makes everything refer to the images of [me]. Those that aren't in the
  /// file are left where they are, in the account that it came from.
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
      if (!RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$').hasMatch(reference) ||
          reference == UUID.ZERO.toString()) {
        return reference;
      }
      return names[("images", reference)] ??
          "${file.cdn}/files/images/${file.userID}/$reference";
    }

    return {
      ...file.data,
      "alters": [
        for (final a in move(file.data['alters']) as List)
          {
            ...a as Map<String, dynamic>,
            "avatar": image(a['avatar'] as String? ?? ""),
            "banner": image(a['banner'] as String? ?? ""),
          },
      ],
      "folders": move(file.data['folders']),
    };
  }
}
