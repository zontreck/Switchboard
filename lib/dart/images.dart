import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';

/// Somebody's image on the CDN.
class CdnImage {
  final String owner;
  final String name;
  final int size;
  final DateTime? updatedAt;

  CdnImage({
    required this.owner,
    required this.name,
    this.size = 0,
    this.updatedAt,
  });

  String get url => Images.urlOf(owner, name);
}

/// Images on the CDN. They are uploaded straight there, as whoever is signed
/// in; the Switchboard server only knows their names.
class Images {
  /// What can be picked. See [kept] for what is uploaded as it is.
  static const List<String> extensions = ["png", "jpg", "jpeg", "gif", "webp"];

  /// The formats that are uploaded as they are, by how a file starts. Anything
  /// else becomes a PNG. The collection on the CDN has to allow each of these.
  /// PNG isn't here, as those are written anew: see [toPng].
  static const Map<String, String> kept = {"image/gif": "GIF8"};

  static const int _largest = 4096;

  /// Converts any image that this device can show. That also leaves out what
  /// photos say about where they were taken.
  static Future<Uint8List> toPng(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromUint8List(bytes),
        getTargetSize: (w, h) {
          final scale = _largest / (w > h ? w : h);
          return scale >= 1
              ? ui.TargetImageSize(width: w, height: h)
              : ui.TargetImageSize(
                  width: (w * scale).ceil(),
                  height: (h * scale).ceil(),
                );
        },
      );
      final image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      codec.dispose();
      return data!.buffer.asUint8List();
    } catch (_) {
      throw AtlantisException(
        "wrong_type",
        "This file can't be read as an image.",
      );
    }
  }

  static String get _me => MemoryState.A.currentUser.ID.toString();

  static String urlOf(String owner, String name) =>
      "$CDN_URL/files/images/$owner/$name";

  /// The address of an alter's avatar or banner, which is an address already,
  /// the name of an image, or nothing. Null for nothing.
  static String? resolve(String owner, String image) {
    if (image.isEmpty || image == "null" || image == UUID.ZERO.toString()) {
      return null;
    }
    return image.startsWith("http") ? image : urlOf(owner, image);
  }

  static Future<(String, Uint8List)> _prepare(Uint8List bytes) async {
    for (final MapEntry(key: type, value: start) in kept.entries) {
      if (bytes.length > start.length &&
          String.fromCharCodes(bytes, 0, start.length) == start) {
        return (type, bytes);
      }
    }
    return ("image/png", await toPng(bytes));
  }

  /// All of one's own, newest first.
  static Future<List<CdnImage>> list() async {
    final js = await _call("GET", _me);
    final images = [
      for (final f in js['files'] as List)
        CdnImage(
          owner: _me,
          name: f['name'] as String,
          size: f['size_bytes'] as int? ?? 0,
          updatedAt: DateTime.tryParse("${f['updated_at']}")?.toLocal(),
        ),
    ];
    final never = DateTime(0);
    images.sort(
      (a, b) => (b.updatedAt ?? never).compareTo(a.updatedAt ?? never),
    );
    return images;
  }

  /// Always under a new name, so that nobody sees an old image from a cache.
  static Future<CdnImage> upload(Uint8List bytes) async {
    final (type, file) = await _prepare(bytes);
    final name = UUID.v4().toString().toLowerCase();
    await _call("PUT", "$_me/$name", body: file, contentType: type);
    return CdnImage(
      owner: _me,
      name: name,
      size: file.length,
      updatedAt: DateTime.now(),
    );
  }

  static Future<void> delete(String name) => _call("DELETE", "$_me/$name");

  static Future<void> deleteAll() async {
    for (final image in await list()) {
      await delete(image.name);
    }
  }

  static Future<Map<String, dynamic>> _call(
    String method,
    String path, {
    Uint8List? body,
    String? contentType,
  }) async {
    Future<Map<String, dynamic>> go(String? token) {
      if (token == null) {
        throw AtlantisException("signed_out", "Please sign in again.", 401);
      }
      return Atlantis.A.call(
        method,
        "$CDN_URL/files/images/$path",
        body: body,
        contentType: contentType,
        token: token,
      );
    }

    final token = await Atlantis.A.accessToken();
    try {
      return await go(token);
    } on AtlantisException catch (e) {
      if (e.code != "invalid_token") rethrow;
      return go(await Atlantis.A.accessToken(not: token));
    }
  }
}
