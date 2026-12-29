import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:switchboard/dart/codecs/octocon_format.dart';
import 'package:switchboard/dart/globalHelpers.dart';

/// Reads what Ourcana exports. There is no public description of it, and it has
/// changed more than once, so this goes by what a file has, not by the version
/// it says:
///
/// - Lists called `system`, `members`, `frontHistory`, `tags` and
///   `customFields`.
/// - A `graph` of `nodes`, each with a `type` and `properties`, and `edges`,
///   which say who has which tag.
/// - Either of those in a ZIP file, together with the pictures.
///
/// Whatever is missing or not as expected is left out, rather than the whole
/// import failing for it.
class Ourcana {
  /// Throws a [FormatException] if it isn't from Ourcana.
  static OurcanaData decode(Uint8List bytes) {
    final zipped = bytes.length > 3 && bytes[0] == 0x50 && bytes[1] == 0x4B;
    if (!zipped) return OurcanaData.fromJson(json.decode(utf8.decode(bytes)));

    final files = {
      for (final f in ZipDecoder().decodeBytes(bytes).files)
        if (f.isFile) f.name: f,
    };
    if (files.values.fold(0, (sum, f) => sum + f.size) > _mostUnpacked) {
      throw const FormatException("This file is too large.");
    }
    final names = files.keys.where((n) => n.endsWith(".json")).toList()
      // The one that is named after the app, or else one that isn't in a folder.
      ..sort((a, b) => _rank(a).compareTo(_rank(b)));
    for (final name in names) {
      try {
        final data = OurcanaData.fromJson(
          json.decode(utf8.decode(files[name]!.content)),
        );
        _addPictures(data, files);
        return data;
      } on FormatException catch (_) {}
    }
    throw const FormatException("There is no Ourcana export in this file.");
  }

  /// So that a small file can't fill the memory when it is unpacked.
  static const int _mostUnpacked = 1 << 30;

  static int _rank(String name) =>
      name.split("/").last.toLowerCase().startsWith("ourcana")
      ? 0
      : name.contains("/")
      ? 2
      : 1;

  /// They are in a folder `avatars`, named after whose they are, or listed in
  /// `image_assets/index.json`.
  static void _addPictures(OurcanaData data, Map<String, ArchiveFile> files) {
    final found = <String, ArchiveFile>{};
    for (final e in files.entries) {
      if (!e.key.endsWith("image_assets/index.json")) continue;
      try {
        final index = json.decode(utf8.decode(e.value.content));
        for (final asset in _maps(_map(index)['assets'])) {
          final path = _text(asset['localPath']);
          final file = files.entries
              .where((f) => f.key == path || f.key.endsWith("/$path"))
              .firstOrNull;
          if (path.isEmpty || asset['role'] != "avatar" || file == null) {
            continue;
          }
          final owner = _text(asset['ownerId']);
          if (asset['isPrimary'] == true || !found.containsKey(owner)) {
            found[owner] = file.value;
          }
        }
      } on FormatException catch (_) {}
    }
    for (final e in files.entries) {
      final [..., folder, file] = ["", ...e.key.split("/")];
      if (folder == "avatars" && file.contains(".")) {
        found[file.substring(0, file.lastIndexOf("."))] = e.value;
      }
    }
    for (final member in data.members) {
      if (found[member.id] case final file?) {
        member.avatarUrl =
            "data:application/octet-stream;base64,"
            "${base64.encode(file.content)}";
      }
    }
  }

  static OctoconData convertToOctocon(OurcanaData dat) {
    final data = OctoconData();
    final alterIDs = {for (final (i, m) in dat.members.indexed) m.id: i};
    final tagIDs = {for (final t in dat.tags) t.id};

    data.user = OctoconUser(
      id: dat.system.id,
      description: dat.system.desc,
      fields: [
        for (final f in dat.customFields)
          OctoconField(
            id: f.id,
            name: f.name,
            type: _fieldType(f, dat.members),
            locked: false,
            securityLevel: OctoconSecurityLevel.private,
          ),
      ],
      username: dat.system.name,
      avatarUrl: dat.system.avatarUrl,
    );

    for (final (i, member) in dat.members.indexed) {
      data.alters.add(
        OctoconAlter(
          id: i,
          name: member.name,
          description: member.desc,
          fields: [
            for (final f in dat.customFields)
              if (member.customFields[f.id] case final value?)
                OctoField(id: f.id, value: value),
          ],
          color: member.color,
          avatarURL: member.avatarUrl,
          discordProxies: [],
          pronouns: member.pronouns,
          proxyName: member.name,
        ),
      );
    }

    for (final front in dat.frontHistory) {
      for (final member in front.memberIds) {
        // Somebody may have been deleted since.
        final alter = alterIDs[member];
        if (alter == null) continue;
        data.fronts.add(
          OctoconFront(
            id: front.id,
            comment: "",
            alterId: alter,
            timeStart: front.startTime,
            // For the purposes of importing, don't leave someone fronting.
            timeEnd: front.endTime ?? front.startTime,
          ),
        );
      }
    }

    for (final tag in dat.tags) {
      data.tags.add(
        OctoconTag(
          id: tag.id,
          name: tag.label,
          description: "",
          color: tag.color,
          insertedAt: DateTime.now(),
          updatedAt: DateTime.now(),
          securityLevel: OctoconSecurityLevel.trusted,
          alters: [
            for (final (i, m) in dat.members.indexed)
              if (m.tagIds.contains(tag.id)) i,
          ],
          parentTagId: tagIDs.contains(tag.parentId) && tag.parentId != tag.id
              ? tag.parentId!
              : UUID_ZERO,
        ),
      );
    }
    return data;
  }

  /// A kind of field that everything in it fits into.
  static String _fieldType(OurcanaField field, List<OurcanaMember> members) {
    final values = members.map((m) => m.customFields[field.id]).nonNulls;
    return switch (field.type) {
      "number" when values.every((v) => int.tryParse(v) != null) => "number",
      "boolean" ||
      "toggle" when values.every((v) => bool.tryParse(v) != null) => "boolean",
      _ => "text",
    };
  }
}

Map<String, dynamic> _map(Object? v) => v is Map<String, dynamic> ? v : {};

Iterable<Map<String, dynamic>> _maps(Object? v) =>
    v is List ? v.whereType<Map<String, dynamic>>() : const [];

/// Any text or number, or nothing.
String _text(Object? v) => v is String || v is num || v is bool ? "$v" : "";

/// The first of [keys] that has something.
String _first(Map<String, dynamic> js, List<String> keys) =>
    keys
        .map((k) => _text(js[k]).trim())
        .where((v) => v.isNotEmpty)
        .firstOrNull ??
    "";

String? _orNull(String s) => s.isEmpty ? null : s;

/// `#RRGGBB` or `#AARRGGBB`, or nothing if it is none of those.
String _color(Object? v) {
  if (v is int) {
    return "#${(v & 0xFFFFFF).toRadixString(16).padLeft(6, "0")}";
  }
  var hex = _text(v).replaceFirst("#", "").replaceFirst("0x", "");
  if (hex.length == 3) hex = hex.split("").map((c) => c + c).join();
  return RegExp(r'^([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').hasMatch(hex)
      ? "#$hex"
      : "";
}

/// Milliseconds or seconds since 1970, or a date as text.
DateTime? _time(Object? v) {
  final n = v is num ? v : num.tryParse(_text(v));
  if (n == null) return DateTime.tryParse(_text(v));
  if (n <= 0 || n > 8e15) return null;
  // As seconds, this is the year 5138, and as milliseconds 1973.
  return DateTime.fromMillisecondsSinceEpoch((n < 1e11 ? n * 1000 : n).round());
}

/// All relevant data for importing from Ourcana
class OurcanaData {
  final OurcanaSystem system;
  final List<OurcanaMember> members;
  final List<OurcanaFront> frontHistory;
  final List<OurcanaTag> tags;
  final List<OurcanaField> customFields;

  OurcanaData({
    required this.system,
    required this.members,
    required this.frontHistory,
    required this.tags,
    required this.customFields,
  });

  factory OurcanaData.fromJson(Object? file) {
    final js = _map(file);
    final graph = _map(js['graph']);
    final nodes = _maps(graph['nodes']).toList();
    if (js['format'] != "ourcana" &&
        nodes.isEmpty &&
        (js['members'] is! List || js['frontHistory'] is! List)) {
      throw const FormatException("This isn't from Ourcana.");
    }

    /// What there is of a kind, as lists or in the graph.
    List<Map<String, dynamic>> all(String list, Set<String> types) {
      final listed = _maps(js[list]).toList();
      if (listed.isNotEmpty) return listed;
      return [
        for (final n in nodes)
          if (types.contains(n['type']))
            {..._map(n['properties']), "id": n['id']},
      ];
    }

    final tagged = <String, List<String>>{};
    for (final e in _maps(graph['edges'])) {
      if (e['type'] != "taggedWith") continue;
      (tagged[_text(e['from'])] ??= []).add(_text(e['to']));
    }

    final system = _map(js['system']);
    final fields = all("customFields", const {"customField"});
    return OurcanaData(
      system: OurcanaSystem.fromJson(
        system.isNotEmpty
            ? system
            : all("", const {"system"}).firstOrNull ?? const {},
      ),
      members: [
        for (final m in all("members", const {"member"}))
          OurcanaMember.fromJson(m, tagged[_text(m['id'])] ?? const []),
      ],
      frontHistory: [
        for (final f in all("frontHistory", const {
          "front",
          "frontEvent",
          "frontEntry",
        }))
          ?OurcanaFront.fromJson(f),
      ],
      tags: [
        for (final t in all("tags", const {"tag"}))
          // Those that everybody has.
          if (!_text(t['id']).startsWith("tag_default_"))
            OurcanaTag.fromJson(t),
      ],
      customFields: [for (final f in fields) OurcanaField.fromJson(f)]
        ..sort((a, b) => a.order.compareTo(b.order)),
    );
  }
}

class OurcanaSystem {
  final String id;
  final String name;
  final String desc;
  final String avatarUrl;

  OurcanaSystem.fromJson(Map<String, dynamic> js)
    : id = _text(js['id']),
      name = _first(js, const ["name", "username"]),
      desc = _text(js['desc']),
      avatarUrl = _text(js['avatarUrl']);
}

class OurcanaMember {
  final String id;
  final String name;
  final String pronouns;
  final String desc;
  final String color;
  String avatarUrl;
  final List<String> tagIds;

  /// By the ID of the field.
  final Map<String, String> customFields;

  OurcanaMember.fromJson(Map<String, dynamic> js, List<String> tagged)
    : id = _text(js['id']),
      name =
          _orNull(
            _first(
              js,
              js['showOnlyDisplayName'] == true
                  ? const ["displayName", "name"]
                  : const ["name", "displayName"],
            ),
          ) ??
          "Unnamed",
      pronouns = _text(js['pronouns']),
      desc = _text(js['desc']),
      color = _color(js['color']),
      avatarUrl = _text(js['avatarUrl']),
      tagIds = [
        if (js['tagIds'] case final List tags)
          for (final t in tags) _text(t),
        ...tagged,
      ],
      customFields = _values(js['customFields']);

  /// Either `{field: value}`, or a list of who has what.
  static Map<String, String> _values(Object? js) => {
    if (js is Map<String, dynamic>)
      for (final e in js.entries)
        if (_value(e.value) case final value?) e.key: value,
    for (final e in _maps(js))
      if (_value(e['value']) case final value?)
        _first(e, const ["fieldId", "id"]): value,
  };

  static String? _value(Object? v) => _orNull(
    v is List ? v.map(_text).where((s) => s.isNotEmpty).join(", ") : _text(v),
  );
}

class OurcanaFront {
  final String id;
  final List<String> memberIds;
  final DateTime startTime;

  /// Null if they are still in front.
  final DateTime? endTime;

  OurcanaFront._(this.id, this.memberIds, this.startTime, this.endTime);

  /// Null if it doesn't say when it began.
  static OurcanaFront? fromJson(Map<String, dynamic> js) {
    final start = _time(js['startTime']);
    if (start == null) return null;
    final end = js['isLive'] == true ? null : _time(js['endTime']);
    final members = js['memberIds'];
    return OurcanaFront._(
      _text(js['id']),
      [
        if (members is List)
          for (final m in {...members}) _text(m)
        else
          _text(js['memberId']),
      ],
      start,
      end == null || end.isBefore(start) ? null : end,
    );
  }
}

class OurcanaTag {
  final String id;
  final String color;
  final String label;
  final String? parentId;

  OurcanaTag.fromJson(Map<String, dynamic> js)
    : id = _text(js['id']),
      color = _color(js['color']),
      label = _orNull(_first(js, const ["label", "name"])) ?? "Unnamed",
      parentId = _orNull(_text(js['parentId']));
}

class OurcanaField {
  final String id;
  final String name;
  final String type;
  final num order;

  OurcanaField.fromJson(Map<String, dynamic> js)
    : id = _text(js['id']),
      name = _orNull(_first(js, const ["label", "name"])) ?? "Field",
      type = _text(js['type']).toLowerCase(),
      order = js['order'] is num ? js['order'] : 0;
}
