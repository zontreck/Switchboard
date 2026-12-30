import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/codecs/octocon_format.dart';
import 'package:switchboard/support.dart';
import 'package:switchboardd/background.dart';

/// What the CDN keeps apart. Each has its own limit, see [Images.limits].
enum ImageCollection {
  avatars("Avatars"),

  /// Everything else: banners, backgrounds, and what is in descriptions.
  images("Images");

  final String title;
  const ImageCollection(this.title);
}

/// Somebody's image on the CDN.
class CdnImage {
  final ImageCollection collection;
  final String owner;
  final String name;
  final int size;
  final DateTime? updatedAt;

  CdnImage({
    required this.collection,
    required this.owner,
    required this.name,
    this.size = 0,
    this.updatedAt,
  });

  String get url => Images.urlOf(collection, owner, name);

  /// How an alter refers to it. Only those in [ImageCollection.images] can go
  /// by their name, as that is where the server, the bot and older versions of
  /// the app look for one.
  String get reference => collection == ImageCollection.images ? name : url;
}

/// There are as many images as somebody can have with their subscription, or
/// without one.
class ImageLimitException extends AtlantisException {
  ImageLimitException._(super.code, super.message);

  factory ImageLimitException(ImageCollection collection) {
    final most = Images.limit == null
        ? "any number of ${collection.name}"
        : "up to ${Images.thousands(Images.limit!)} ${collection.name}";
    final tier = supportTiers[Support.A?.active];
    return ImageLimitException._(
      "image_limit",
      tier == null
          ? "You can have $most without a subscription. Delete some, or "
                "subscribe under Support Us."
          : "You can have $most with the $tier subscription. Delete some, or "
                "choose a larger one under Support Us.",
    );
  }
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
  static Future<Uint8List> toPng(
    Uint8List bytes, {
    int largest = _largest,
  }) async {
    try {
      final codec = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromUint8List(bytes),
        getTargetSize: (w, h) {
          final scale = largest / (w > h ? w : h);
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

  /// How many images somebody can have in each [ImageCollection], with each
  /// tier and with none. Null is no limit. They only count in copies from an
  /// app store, which is why this is here and not on the CDN.
  static Map<String?, int?> limits = {
    null: 7000,
    "com.zontreck.switchboard.support": 15000,
    "com.zontreck.switchboard.support2": 30000,
    "com.zontreck.switchboard.support3": 60000,
    "com.zontreck.switchboard.support4": null,
  };

  /// The one that applies here and now. Employees have none.
  static int? get limit => isStoreEdition && !Atlantis.A.isEmployee
      ? limits[Support.A?.active]
      : null;

  static String describe(int? limit) => limit == null
      ? "as many avatars and other images as you like"
      : "up to ${thousands(limit)} avatars and ${thousands(limit)} other images";

  static String thousands(int n) =>
      "$n".replaceAllMapped(RegExp(r"\B(?=(\d{3})+$)"), (_) => ",");

  /// How many there are, once that is known, and whose they are.
  static final _counts = <ImageCollection, (String, int)>{};

  static void _counted(ImageCollection collection, int more) {
    if (_counts[collection] case (final owner, final n)) {
      _counts[collection] = (owner, n + more);
    }
  }

  /// Throws if there is no room for another one.
  static Future<void> _checkRoom(ImageCollection collection) async {
    if (limit == null) return;
    if (_counts[collection]?.$1 != _me) await list(collection);
    if (_counts[collection]!.$2 < limit!) return;
    // Some may be gone by now, or somebody subscribed on another device.
    await Support.A?.refresh();
    if (limit == null) return;
    await Atlantis.A.checkAccount();
    if (limit == null) return;
    await list(collection);
    if (limit case final most? when _counts[collection]!.$2 >= most) {
      throw ImageLimitException(collection);
    }
  }

  static String get _me => MemoryState.A.currentUser.ID.toString();

  static String urlOf(ImageCollection collection, String owner, String name) =>
      "$CDN_URL/files/${collection.name}/$owner/$name";

  /// The address of an alter's avatar or banner, which is an address already,
  /// the name of one in [ImageCollection.images], or nothing. Null for
  /// nothing.
  static String? resolve(String owner, String image) {
    if (image.isEmpty ||
        image == "null" ||
        image == UUID.ZERO.toString() ||
        isOctoconAddress(image)) {
      return null;
    }
    return image.startsWith("http")
        ? image
        : urlOf(ImageCollection.images, owner, image);
  }

  /// A background of [owner] with the full address of its image, or null if
  /// there is nothing to show.
  static Background? behind(String owner, Background? background) {
    if (background?.type != BackgroundType.image) return background;
    final address = resolve(owner, background!.image);
    return address == null ? null : background.withImage(address);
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
  static Future<List<CdnImage>> list(ImageCollection collection) async {
    final js = await _call("GET", collection, _me);
    final owner = _me;
    final images = [
      for (final f in js['files'] as List)
        CdnImage(
          collection: collection,
          owner: owner,
          name: f['name'] as String,
          size: f['size_bytes'] as int? ?? 0,
          updatedAt: DateTime.tryParse("${f['updated_at']}")?.toLocal(),
        ),
    ];
    _counts[collection] = (owner, images.length);
    final never = DateTime(0);
    images.sort(
      (a, b) => (b.updatedAt ?? never).compareTo(a.updatedAt ?? never),
    );
    return images;
  }

  /// Always under a new name, so that nobody sees an old image from a cache.
  /// Only an import gives a [name], and never one that is taken.
  static Future<CdnImage> upload(
    ImageCollection collection,
    Uint8List bytes, {
    String? name,
  }) async {
    await _checkRoom(collection);
    final (type, file) = await _prepare(bytes);
    name ??= UUID.v4().toString().toLowerCase();
    await _call("PUT", collection, "$_me/$name", body: file, contentType: type);
    _counted(collection, 1);
    return CdnImage(
      collection: collection,
      owner: _me,
      name: name,
      size: file.length,
      updatedAt: DateTime.now(),
    );
  }

  static Future<void> delete(CdnImage image) async {
    await _call("DELETE", image.collection, "$_me/${image.name}");
    _counted(image.collection, -1);
  }

  static Future<void> deleteAll() async {
    for (final collection in ImageCollection.values) {
      for (final image in await list(collection)) {
        await delete(image);
      }
    }
  }

  static Future<Map<String, dynamic>> _call(
    String method,
    ImageCollection collection,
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
        "$CDN_URL/files/${collection.name}/$path",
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
