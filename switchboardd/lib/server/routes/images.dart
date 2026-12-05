import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboardd/db.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/server/context.dart';

/// Largest decoded upload accepted, in bytes.
const int MAX_IMAGE_BYTES = 10 * 1024 * 1024;

/// Largest accepted width or height, guarding against decompression bombs.
const int MAX_IMAGE_DIMENSION = 4096;

const String _storedImageType = "image/png";

/// Decodes and re-encodes an uploaded image as PNG, off the main isolate.
///
/// Re-encoding guarantees the stored bytes are a well formed image and drops
/// any embedded metadata (EXIF location, etc).
Uint8List _normalizeImage(Uint8List raw) {
  final decoder = img.findDecoderForData(raw);
  if (decoder == null) throw const FormatException("Unknown image format");
  final info = decoder.startDecode(raw);
  if (info == null ||
      info.width <= 0 ||
      info.height <= 0 ||
      info.width > MAX_IMAGE_DIMENSION ||
      info.height > MAX_IMAGE_DIMENSION) {
    throw const FormatException("Image dimensions out of range");
  }
  final image = decoder.decode(raw, frame: 0);
  if (image == null) throw const FormatException("Invalid image data");
  return img.encodePng(image);
}

/// Reads `image` (base64) from the request body and returns normalized PNG bytes.
Future<Uint8List> readUploadedImage(RequestContext ctx) async {
  final b64 = jsString(ctx.body['image']);
  if (b64 == null || b64.isEmpty) {
    throw RequestError(ServerErrorCodes.error_bad_request);
  }
  Uint8List raw;
  try {
    raw = base64Decode(b64);
  } on FormatException {
    throw RequestError(ServerErrorCodes.error_invalid_image);
  }
  if (raw.length > MAX_IMAGE_BYTES) {
    throw RequestError(ServerErrorCodes.error_payload_too_large);
  }
  try {
    return await Isolate.run(() => _normalizeImage(raw));
  } catch (_) {
    throw RequestError(ServerErrorCodes.error_invalid_image);
  }
}

ContentType _contentType(String stored) {
  try {
    return ContentType.parse(stored.isEmpty ? _storedImageType : stored);
  } catch (_) {
    return ContentType("application", "octet-stream");
  }
}

/// /images/{id}
///
/// - GET    /images/{id}            public, returns the image bytes
/// - POST   /images/new {image}     upload a new image, returns {img: id}
/// - PUT    /images/{id} {image}    replace an image you own
/// - DELETE /images/{id}            delete an image you own
Future<void> handleImages(RequestContext ctx) async {
  final arg = ctx.pathArg;

  if (ctx.method == "POST") {
    final auth = ctx.requireLogin();
    if (arg != "new") {
      throw RequestError(
        "Cannot post to a image ID, you must use the /images/new endpoint.",
      );
    }
    final bytes = await readUploadedImage(ctx);
    final id = UUID.v4();
    await ctx.pool.execute(
      "INSERT INTO `Images` (`OwnerID`, `ImageID`, `ImageType`, `ImageBinary`, `Timestamp`) VALUES (:owner, :id, :type, :bin, :ts);",
      {
        "owner": auth.id.toString(),
        "id": id.toString(),
        "type": _storedImageType,
        "bin": bytes,
        "ts": TimeUtils.getUnixTimestamp(),
      },
    );
    ctx.sendData({"img": id.toString()});
    return;
  }

  final id = jsUUID(arg);

  switch (ctx.method) {
    case "GET":
      {
        if (id == null) {
          ctx.sendNotFound();
          return;
        }
        final res = await ctx.pool.withConnection(
          (conn) => conn.execute(
            "SELECT `ImageType`, `ImageBinary`, `Timestamp` FROM `Images` WHERE `ImageID` = :id LIMIT 1;",
            {"id": id.toString()},
          ),
        );
        if (res.rows.isEmpty) {
          ctx.sendNotFound();
          return;
        }
        final row = res.rows.first.assoc();
        ctx.sendBytes(
          dbBytes(row['ImageBinary']),
          _contentType(dbString(row['ImageType'])),
          headers: {
            "X-SB-CreatedAt": dbInt(row['Timestamp']).toString(),
            "X-Content-Type-Options": "nosniff",
          },
        );
        return;
      }

    case "PUT":
    case "DELETE":
      {
        final auth = ctx.requireLogin();
        if (id == null) throw RequestError("No such image found");
        final res = await ctx.pool.execute(
          "SELECT `OwnerID` FROM `Images` WHERE `ImageID` = :id LIMIT 1;",
          {"id": id.toString()},
        );
        if (res.rows.isEmpty) throw RequestError("No such image found");
        if (dbUUID(res.rows.first.colByName('OwnerID')) != auth.id) {
          throw RequestError("Resource Owner");
        }

        final keys = {"id": id.toString(), "owner": auth.id.toString()};
        if (ctx.method == "DELETE") {
          await ctx.pool.execute(
            "DELETE FROM `Images` WHERE `ImageID` = :id AND `OwnerID` = :owner;",
            keys,
          );
          ctx.sendOk("Image deleted");
        } else {
          final bytes = await readUploadedImage(ctx);
          await ctx.pool.execute(
            "UPDATE `Images` SET `ImageBinary` = :bin, `ImageType` = :type, `Timestamp` = :ts WHERE `ImageID` = :id AND `OwnerID` = :owner;",
            {
              ...keys,
              "bin": bytes,
              "type": _storedImageType,
              "ts": TimeUtils.getUnixTimestamp(),
            },
          );
          ctx.sendOk("Image replaced");
        }
        return;
      }

    default:
      throw RequestError(ServerErrorCodes.error_method_not_allowed);
  }
}

/// /avatar/{alterID}
///
/// - GET    /avatar/{alterID}           public; placeholder if none is set
/// - POST   /avatar/{alterID} {image}   set the avatar of an alter you own
/// - DELETE /avatar/{alterID}           remove the avatar of an alter you own
Future<void> handleAvatar(RequestContext ctx) async {
  final alterID = jsUUID(ctx.pathArg);

  switch (ctx.method) {
    case "GET":
      {
        if (alterID != null) {
          final res = await ctx.pool.withConnection(
            (conn) => conn.execute(
              "SELECT `ImageType`, `ImageBinary`, `Timestamp` FROM `Avatars` WHERE `AlterId` = :id LIMIT 1;",
              {"id": alterID.toString()},
            ),
          );
          if (res.rows.isNotEmpty) {
            final row = res.rows.first.assoc();
            ctx.sendBytes(
              dbBytes(row['ImageBinary']),
              _contentType(dbString(row['ImageType'])),
              headers: {
                "X-SB-CreatedAt": dbInt(row['Timestamp']).toString(),
                "X-Content-Type-Options": "nosniff",
              },
            );
            return;
          }
        }
        final placeholder = ctx.state.placeholderAvatar;
        if (placeholder == null) {
          ctx.sendNotFound();
        } else {
          ctx.sendBytes(placeholder, ContentType("image", "png"));
        }
        return;
      }

    case "POST":
      {
        final auth = ctx.requireLogin();
        if (alterID == null) throw RequestError("Unauthorized action");
        final owned = await ctx.pool.execute(
          "SELECT 1 FROM `Alters` WHERE `ID` = :id AND `User` = :user LIMIT 1;",
          {"id": alterID.toString(), "user": auth.id.toString()},
        );
        if (owned.rows.isEmpty) throw RequestError("Unauthorized action");

        final bytes = await readUploadedImage(ctx);
        await ctx.pool.transactional((conn) async {
          await conn.execute(
            "REPLACE INTO `Avatars` (`User`, `AlterId`, `ImageType`, `ImageBinary`, `Timestamp`) VALUES (:user, :id, :type, :bin, :ts);",
            {
              "user": auth.id.toString(),
              "id": alterID.toString(),
              "type": _storedImageType,
              "bin": bytes,
              "ts": TimeUtils.getUnixTimestamp(),
            },
          );
          await conn.execute(
            "UPDATE `Alters` SET `Avatar` = :id WHERE `ID` = :id AND `User` = :user;",
            {"id": alterID.toString(), "user": auth.id.toString()},
          );
        });
        ctx.sendOk();
        return;
      }

    case "DELETE":
      {
        final auth = ctx.requireLogin();
        if (alterID == null) throw RequestError("No such image found");
        final res = await ctx.pool.execute(
          "SELECT `User` FROM `Avatars` WHERE `AlterId` = :id LIMIT 1;",
          {"id": alterID.toString()},
        );
        if (res.rows.isEmpty) throw RequestError("No such image found");
        if (dbUUID(res.rows.first.colByName('User')) != auth.id) {
          throw RequestError("Resource Owner");
        }
        await ctx.pool.execute(
          "DELETE FROM `Avatars` WHERE `AlterId` = :id AND `User` = :user;",
          {"id": alterID.toString(), "user": auth.id.toString()},
        );
        ctx.sendOk("Image deleted");
        return;
      }

    default:
      throw RequestError(ServerErrorCodes.error_method_not_allowed);
  }
}
