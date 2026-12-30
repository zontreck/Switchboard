import 'dart:convert';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:libac_dart/nbt/ModifiedUtf8.dart';
import 'package:libac_dart/nbt/NbtIo.dart';
import 'package:libac_dart/nbt/Stream.dart';
import 'package:libac_dart/nbt/Tag.dart';
import 'package:libac_dart/nbt/impl/ByteArrayTag.dart';
import 'package:libac_dart/nbt/impl/ByteTag.dart';
import 'package:libac_dart/nbt/impl/CompoundTag.dart';
import 'package:libac_dart/nbt/impl/DoubleTag.dart';
import 'package:libac_dart/nbt/impl/IntArrayTag.dart';
import 'package:libac_dart/nbt/impl/IntTag.dart';
import 'package:libac_dart/nbt/impl/ListTag.dart';
import 'package:libac_dart/nbt/impl/LongArrayTag.dart';
import 'package:libac_dart/nbt/impl/LongTag.dart';
import 'package:libac_dart/nbt/impl/StringTag.dart';
import 'package:libac_dart/utils/uuid/NbtUUID.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';

/// An image within an export, or only where it is.
class ExportImage {
  /// `avatars` or `images`, as on the CDN.
  final String collection;
  final String name;

  /// Null if only its address is in the file.
  final Uint8List? bytes;
  ExportImage(this.collection, this.name, [this.bytes]);

  static const collections = ["avatars", "images"];
  static final _name = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');

  /// Both become part of an address, so nothing else is accepted.
  void check() {
    if (!collections.contains(collection) || !_name.hasMatch(name)) {
      throw const FormatException("There is an image with a bad name");
    }
  }
}

/// Everything of one person, as one file: JSON for people and other programs,
/// or compressed NBT for Switchboard itself. Both hold the same.
///
/// [data] is what the JSON file has, but for the images, and what `/import` of
/// the server takes:
///
///     format    "switchboard"
///     version   see [newest]
///     exported  when, as Unix time
///     app       the version that made it
///     cdn       where the images were
///     user      {id, name}
///     background  what is behind the app, as in `background.dart` of the
///               server. It is only there if one was chosen
///     bio       what they wrote about their system, if they did
///     fields    [{id, name, type, order}]
///     alters    [{id, name, avatar, banner, background, subid, parent, flags,
///                 proxy_name, proxies, fields: {field ID: {type, data}}}]
///     fronting  [{alter, start, end}], where an end of 0 is still in front
///     folders   [{id, name, color, desc, parent, counted, alters}]
///     tags      [{id, name, color, counted, alters}], where counted is only
///               there if it was chosen. Empty in new files: these are folders
///               at the top now
///     groups    [{id, kind, name, all: {permission: allowed},
///                 alters: {alter ID: {permission: allowed}}}], the permission
///               groups. Early files don't have them, nor friends
///     friends   [{id, name, groups: [group ID]}], the first being the most
///               important
///     discord   {tag, tag_on, show_pronouns}, which isn't in early files
///     images    [{collection, name, url, data}], where data is base64, and is
///               only there if the person wanted the images in the file
///
/// An avatar or banner is an address, or empty, and so is the image of a
/// background. In early files, it can also be
/// the name of one of the images.
///
/// Lists are in the order that the person gave them. Add to this, but don't
/// change what is there: old files have to stay readable.
class SwitchboardFormat {
  static const int newest = 1;

  /// So that a small file can't fill the memory when it is unpacked.
  static const int _mostUnpacked = 1 << 30;

  final Map<String, dynamic> data;

  /// All that the person had, whether anything uses them or not.
  final List<ExportImage> images;

  SwitchboardFormat(this.data, [this.images = const []]);

  DateTime get exported =>
      DateTime.fromMillisecondsSinceEpoch((data['exported'] as int) * 1000);
  String get userID => data['user']['id'] as String;
  String get userName => data['user']['name'] as String;
  String get cdn => data['cdn'] as String;
  Iterable<ExportImage> get embedded => images.where((i) => i.bytes != null);
  int count(String kind) => (data[kind] as List).length;

  /// Reads either kind of file. Throws a [FormatException] that can be shown to
  /// people if it isn't one, or is damaged.
  static SwitchboardFormat decode(Uint8List bytes) {
    try {
      final first = bytes.isEmpty ? 0 : bytes[0];
      final result = first == 0x1F || first == TagType.Compound.byte
          ? _NbtReader(bytes).read()
          : _fromJson(bytes);
      _check(result);
      return result;
    } on UnknownFormat {
      rethrow;
    } on NewerFormat {
      rethrow;
    } catch (_) {
      throw const FormatException("This file is damaged and can't be read.");
    }
  }

  static SwitchboardFormat _fromJson(Uint8List bytes) {
    final Object? js;
    try {
      js = json.decode(utf8.decode(bytes));
    } on FormatException {
      throw const UnknownFormat();
    }
    if (js is! Map<String, dynamic>) throw const UnknownFormat();
    _checkFormat(js['format'], js['version']);
    final images = js.remove('images') as List? ?? const [];
    return SwitchboardFormat(js, [
      for (final i in images)
        ExportImage(
          i['collection'],
          i['name'],
          i['data'] == null ? null : base64.decode(i['data']),
        ),
    ]);
  }

  static void _checkFormat(Object? format, Object? version) {
    if (format != "switchboard" || version is! int) throw const UnknownFormat();
    if (version > newest) {
      throw const NewerFormat();
    }
  }

  /// What the app itself relies on. The server checks all the rest.
  static void _check(SwitchboardFormat f) {
    for (final i in f.images) {
      i.check();
    }
    f.exported;
    f.cdn;
    f.userName;
    UUID.parse(f.userID);
    for (final kind in ["fields", "alters", "fronting", "folders", "tags"]) {
      (f.data[kind] as List).cast<Map<String, dynamic>>().every((_) => true);
    }
    for (final kind in ["groups", "friends"]) {
      (f.data[kind] as List?)?.cast<Map<String, dynamic>>().every((_) => true);
    }
    f.data['discord'] as Map<String, dynamic>?;
    f.data['background'] as Map<String, dynamic>?;
    f.data['bio'] as String?;
  }

  Uint8List toJson() => JsonUtf8Encoder().convert({
    ...data,
    "images": [
      for (final i in images)
        {
          "collection": i.collection,
          "name": i.name,
          "url": "$cdn/files/${i.collection}/$userID/${i.name}",
          if (i.bytes case final bytes?) "data": base64.encode(bytes),
        },
    ],
  }).asBytes;

  Uint8List toNbt() => NbtIo.writeToStreamCompressed(_NbtWriter(this).write());
}

/// The file isn't an export of Switchboard.
class UnknownFormat extends FormatException {
  const UnknownFormat() : super("This isn't an export from Switchboard.");
}

/// It is one, but this version of the app can't know what is in it.
class NewerFormat extends FormatException {
  const NewerFormat()
    : super(
        "This file is from a newer version of Switchboard. Update the app to "
        "import it.",
      );
}

extension on List<int> {
  Uint8List get asBytes {
    final self = this;
    return self is Uint8List ? self : Uint8List.fromList(self);
  }
}

// What makes the NBT small: IDs are four numbers instead of 36 letters, and
// only said once, after which things go by their place in the list. The front
// history is three columns of numbers, with each start counted from the one
// before. Whatever is empty is left out.

/// An image name that the app gave, which is a UUID.
final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

List<int> _ints(String id) => NbtUUID.fromUUID(UUID.parse(id)).toInts();
String _idOf(List<int> ints) => NbtUUID.fromInts(ints).toString();

/// Holds a value that NBT has no tag for, as JSON.
const _asJson = r"$json";

/// Doesn't copy the bytes into a list of numbers, which takes eight times the
/// memory.
class _Bytes extends ByteArrayTag {
  final Uint8List bytes;
  _Bytes(this.bytes);

  @override
  void writeValue(ByteLayer data, {int depth = -1}) => data
    ..writeInt(bytes.length)
    ..writeBytes(bytes);
}

/// What is kept as it is, under these names.
const _kept = [
  ("Groups", "groups"),
  ("Friends", "friends"),
  ("Background", "background"),
  ("Bio", "bio"),
];

class _NbtWriter {
  final SwitchboardFormat format;
  final Map<String, dynamic> data;
  _NbtWriter(this.format) : data = format.data;

  late final _alters = _places("alters");
  late final _fields = _places("fields");
  late final _folders = _places("folders");

  Map<String, int> _places(String kind) => {
    for (final (i, e) in (data[kind] as List).indexed) e['id'] as String: i,
  };

  /// A string tag can only have 64 KiB. Longer ones are bytes.
  static Tag _text(String s) =>
      s.length > 0xFFFF ~/ 3 && ModifiedUtf8.encode(s).length > 0xFFFF
      ? _Bytes(utf8.encode(s))
      : StringTag.valueOf(s);

  static bool _fits(int n) => n >= -0x80000000 && n <= 0x7FFFFFFF;

  static Tag _value(Object? v) {
    switch (v) {
      case String():
        return _text(v);
      case bool():
        return ByteTag.valueOf(v ? 1 : 0);
      case int():
        return _fits(v) ? IntTag.valueOf(v) : LongTag.valueOf64(Int64(v));
      case double():
        return DoubleTag.valueOf(v);
      case List() when v.isNotEmpty && v.every((e) => e is int && _fits(e)):
        return IntArrayTag.valueOf(v.cast());
      case Map() when !v.containsKey(_asJson) && !v.containsValue(null):
        return _compound({
          for (final e in v.entries) "${e.key}": _value(e.value),
        });
    }
    return _compound({_asJson: _text(json.encode(v))});
  }

  static CompoundTag _compound(Map<String, Tag?> tags) {
    final result = CompoundTag();
    tags.forEach((name, tag) {
      if (tag != null) result.put(name, tag);
    });
    return result;
  }

  static ListTag _list(Iterable<Tag> tags) {
    final result = ListTag();
    tags.forEach(result.add);
    return result;
  }

  static Tag? _textOrNone(String s) => s.isEmpty ? null : _text(s);
  static Tag? _intOrNone(int n) => n == 0 ? null : IntTag.valueOf(n);
  static Tag _id(String id) => IntArrayTag.valueOf(_ints(id));

  static Tag? _place(Map<String, int> places, String? id) =>
      switch (places[id]) {
        null => null,
        final n => IntTag.valueOf(n),
      };

  /// One's own images are five numbers, and the last four are the ID. The first
  /// is 0 for an avatar, 2 for another image, and 1 for only the name of that.
  Tag? _image(String image) {
    if (_uuid.hasMatch(image)) {
      return IntArrayTag.valueOf([1, ..._ints(image)]);
    }
    for (final (kind, collection) in const [(0, "avatars"), (2, "images")]) {
      final start = "${format.cdn}/files/$collection/${format.userID}/";
      if (!image.startsWith(start)) continue;
      final name = image.substring(start.length);
      if (_uuid.hasMatch(name)) {
        return IntArrayTag.valueOf([kind, ..._ints(name)]);
      }
    }
    return _textOrNone(image);
  }

  Tag _group(dynamic g) => _compound({
    "Id": _id(g['id']),
    "Name": _text(g['name']),
    "Color": _textOrNone(g['color']),
    "Description": _textOrNone(g['desc'] ?? ""),
    "Parent": _place(_folders, g['parent']),
    "Counted": g['counted'] == null ? null : _value(g['counted']),
    "Alters": IntArrayTag.valueOf([
      for (final a in g['alters'] as List) ?_alters[a],
    ]),
  });

  CompoundTag _fronting() {
    final fronts = (data['fronting'] as List)
        .where((f) => _alters.containsKey(f['alter']))
        .toList();
    var before = 0;
    final starts = <Int64>[];
    for (final f in fronts) {
      starts.add(Int64(f['start']) - before);
      before = f['start'];
    }
    return _compound({
      "Alter": IntArrayTag.valueOf([
        for (final f in fronts) _alters[f['alter']]!,
      ]),
      "Start": LongArrayTag.valueOf64(starts),
      // -1 is still in front.
      "Length": LongArrayTag.valueOf64([
        for (final f in fronts)
          f['end'] == 0 ? Int64(-1) : Int64(f['end']) - f['start'],
      ]),
    });
  }

  CompoundTag write() {
    final user = data['user'];
    return _compound({
      "Format": StringTag.valueOf("switchboard"),
      "Version": IntTag.valueOf(data['version']),
      "Exported": LongTag.valueOf64(Int64(data['exported'])),
      "App": _text(data['app']),
      "Cdn": _text(data['cdn']),
      "User": _compound({"Id": _id(user['id']), "Name": _text(user['name'])}),
      "Fields": _list([
        for (final f in data['fields'] as List)
          _compound({
            "Id": _id(f['id']),
            "Name": _text(f['name']),
            "Type": IntTag.valueOf(f['type']),
            "Order": _intOrNone(f['order']),
          }),
      ]),
      "Alters": _list([
        for (final a in data['alters'] as List)
          _compound({
            "Id": _id(a['id']),
            "Name": _text(a['name']),
            "Avatar": _image(a['avatar']),
            "Banner": _image(a['banner']),
            "Background": a['background'] == null
                ? null
                : _value(a['background']),
            "SubId": _intOrNone(a['subid']),
            "Parent": _place(_alters, a['parent']),
            "Flags": _intOrNone(a['flags']),
            "ProxyName": _textOrNone(a['proxy_name']),
            "Proxies": (a['proxies'] as List).isEmpty
                ? null
                : _list([
                    for (final p in a['proxies'] as List) StringTag.valueOf(p),
                  ]),
            "Fields": _compound({
              for (final e in (a['fields'] as Map).entries)
                if (_fields[e.key] case final place?) "$place": _value(e.value),
            }),
          }),
      ]),
      "Fronting": _fronting(),
      "Folders": _list([for (final f in data['folders'] as List) _group(f)]),
      "Tags": _list([for (final t in data['tags'] as List) _group(t)]),
      for (final (name, kind) in _kept)
        name: data[kind] == null ? null : _value(data[kind]),
      "Discord": switch (data['discord']) {
        null => null,
        final discord => _compound({
          "Tag": _textOrNone(discord['tag']),
          "TagOn": _value(discord['tag_on']),
          "ShowPronouns": _value(discord['show_pronouns']),
        }),
      },
      "Images": _list([
        for (final i in format.images)
          _compound({
            "Collection": StringTag.valueOf(i.collection),
            "Name": StringTag.valueOf(i.name),
            "Data": i.bytes == null ? null : _Bytes(i.bytes!),
          }),
      ]),
    })..setKey("Switchboard");
  }
}

class _NbtReader {
  final ByteLayer io;
  _NbtReader(Uint8List bytes) : io = ByteLayer.of(bytes) {
    if (bytes.length < 18 || bytes[0] != 0x1F) return;
    // The last four bytes say how large it gets.
    final size = ByteData.sublistView(
      bytes,
      bytes.length - 4,
    ).getUint32(0, Endian.little);
    if (size > SwitchboardFormat._mostUnpacked) throw const FormatException();
    io
      ..decompress()
      ..resetPosition();
  }

  static Object? _plain(Tag? tag) => switch (tag) {
    null => null,
    StringTag() => tag.value,
    ByteArrayTag() => utf8.decode([for (final b in tag.value) b & 0xFF]),
    ByteTag() => tag.value != 0,
    IntTag() => tag.value,
    LongTag() => tag.value64.toInt(),
    DoubleTag() => tag.value,
    IntArrayTag() => [...tag.value],
    CompoundTag() =>
      tag.containsKey(_asJson)
          ? json.decode(_text(tag[_asJson]))
          : <String, dynamic>{
              for (final e in tag.entries) e.key: _plain(e.value),
            },
    _ => throw const FormatException(),
  };

  static String _text(Tag? tag) => _plain(tag) as String? ?? "";
  static int _int(Tag? tag) => _plain(tag) as int? ?? 0;
  static List<int> _array(Tag? tag) => (tag as IntArrayTag?)?.value ?? const [];
  static List<Tag> _items(Tag? tag) => (tag as ListTag?)?.value ?? const [];

  static String _image(Tag? tag, String cdn, String user) {
    if (tag is! IntArrayTag) return _text(tag);
    final id = _idOf(tag.value.sublist(1));
    return switch (tag.value[0]) {
      0 => "$cdn/files/avatars/$user/$id",
      1 => id,
      2 => "$cdn/files/images/$user/$id",
      _ => throw const FormatException(),
    };
  }

  /// Images are read straight from the file. As tags, they would take eight
  /// times the memory.
  List<ExportImage> _images() {
    final type = io.readByte();
    final count = io.readInt();
    if (count > 0 && type != TagType.Compound.byte) {
      throw const FormatException();
    }
    final images = <ExportImage>[];
    for (var i = 0; i < count; i++) {
      Uint8List? bytes;
      final rest = _compound((name, type) {
        if (name != "Data" || type != TagType.ByteArray) return false;
        bytes = io.readBytes(io.readInt()).asBytes;
        return true;
      });
      images.add(
        ExportImage(_text(rest["Collection"]), _text(rest["Name"]), bytes),
      );
    }
    return images;
  }

  /// Reads what is in a compound, except for what [special] reads itself.
  Map<String, Tag> _compound(bool Function(String name, TagType type) special) {
    final tags = <String, Tag>{};
    while (true) {
      final type = TagType.tryGet(io.readByte());
      if (type == null) throw const FormatException();
      if (type == TagType.End) return tags;
      final name = io.readString();
      if (special(name, type)) continue;
      // At a depth of 0, LibAC would take this for the whole file.
      tags[name] = Tag.makeTagOfType(type)..readValue(io, depth: 1);
    }
  }

  SwitchboardFormat read() {
    if (io.readByte() != TagType.Compound.byte) throw const UnknownFormat();
    io.readString();
    var images = const <ExportImage>[];
    final root = _compound((name, type) {
      if (name != "Images" || type != TagType.List) return false;
      images = _images();
      return true;
    });
    final format = root["Format"];
    SwitchboardFormat._checkFormat(
      format is StringTag ? format.value : null,
      _int(root["Version"]),
    );

    final user = root["User"] as CompoundTag;
    final userID = _idOf(_array(user["Id"]));
    final cdn = _text(root["Cdn"]);
    List<CompoundTag> all(String kind) => _items(root[kind]).cast();
    String idOf(CompoundTag t) => _idOf(_array(t["Id"]));
    final alters = [for (final a in all("Alters")) idOf(a)];
    final fields = [for (final f in all("Fields")) idOf(f)];
    final folders = [for (final f in all("Folders")) idOf(f)];
    String? at(List<String> ids, Tag? tag) =>
        tag == null ? null : ids[_int(tag)];

    Map<String, dynamic> group(CompoundTag g) => {
      "id": idOf(g),
      "name": _text(g["Name"]),
      "color": _text(g["Color"]),
      "counted": ?_plain(g["Counted"]),
      "alters": [for (final a in _array(g["Alters"])) alters[a]],
    };

    final fronting = root["Fronting"] as CompoundTag;
    final who = _array(fronting["Alter"]);
    final starts = (fronting["Start"] as LongArrayTag).value64;
    final lengths = (fronting["Length"] as LongArrayTag).value64;
    var start = Int64.ZERO;

    return SwitchboardFormat({
      "format": "switchboard",
      "version": _int(root["Version"]),
      "exported": _int(root["Exported"]),
      "app": _text(root["App"]),
      "cdn": cdn,
      "user": {"id": userID, "name": _text(user["Name"])},
      "fields": [
        for (final (i, f) in all("Fields").indexed)
          {
            "id": fields[i],
            "name": _text(f["Name"]),
            "type": _int(f["Type"]),
            "order": _int(f["Order"]),
          },
      ],
      "alters": [
        for (final (i, a) in all("Alters").indexed)
          {
            "id": alters[i],
            "name": _text(a["Name"]),
            "avatar": _image(a["Avatar"], cdn, userID),
            "banner": _image(a["Banner"], cdn, userID),
            if (a["Background"] case final tag?) "background": _plain(tag),
            "subid": _int(a["SubId"]),
            "parent": at(alters, a["Parent"]),
            "flags": _int(a["Flags"]),
            "proxy_name": _text(a["ProxyName"]),
            "proxies": [for (final p in _items(a["Proxies"])) _text(p)],
            "fields": {
              for (final e in (a["Fields"] as CompoundTag).entries)
                fields[int.parse(e.key)]: _plain(e.value),
            },
          },
      ],
      "fronting": [
        for (final (i, a) in who.indexed)
          {
            "alter": alters[a],
            "start": (start += starts[i]).toInt(),
            "end": lengths[i] < 0 ? 0 : (start + lengths[i]).toInt(),
          },
      ],
      "folders": [
        for (final f in all("Folders"))
          {
            ...group(f),
            "desc": _text(f["Description"]),
            "parent": at(folders, f["Parent"]),
          },
      ],
      "tags": [for (final t in all("Tags")) group(t)],
      for (final (name, kind) in _kept)
        if (root[name] case final tag?) kind: _plain(tag),
      if (root["Discord"] case final CompoundTag discord)
        "discord": {
          "tag": _text(discord["Tag"]),
          "tag_on": _plain(discord["TagOn"]) as bool,
          "show_pronouns": _plain(discord["ShowPronouns"]) as bool,
        },
    }, images);
  }
}
