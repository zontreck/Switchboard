import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/api.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/exceptions.dart';
import 'package:switchboard/dart/globalHelpers.dart';
import 'package:switchboard/dart/codecs/octocon_format.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/funcs.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/payloads.dart';
import 'package:synchronized/synchronized.dart';

/// Which notifications somebody wants, and whether the server can send them.
class PushInfo {
  final bool ios;

  /// What the Android app signs up with, or null.
  final Map<String, String>? android;
  final bool switchboard;
  final bool system;

  const PushInfo({
    required this.ios,
    required this.android,
    required this.switchboard,
    required this.system,
  });

  PushInfo.fromJson(Map<String, dynamic> js)
    : ios = js['ios'] == true,
      android = (js['android'] as Map?)?.map((k, v) => MapEntry("$k", "$v")),
      switchboard = js['switchboard'] != false,
      system = js['system'] != false;

  PushInfo copyWith({bool? switchboard, bool? system}) => PushInfo(
    ios: ios,
    android: android,
    switchboard: switchboard ?? this.switchboard,
    system: system ?? this.system,
  );

  /// To this kind of phone.
  bool get available => switch (defaultTargetPlatform) {
    TargetPlatform.iOS => ios,
    TargetPlatform.android => android != null,
    _ => false,
  };
}

/// How many bytes of a request or its answer have gone through, and of how
/// many, which is -1 if that isn't known.
typedef Transferred = void Function(int bytes, int all);

/// Talks to the Switchboard server. Accounts are with [Atlantis], and images
/// with [Images].
class NetworkInterface {
  /// Tests put their own here.
  static Dio dio = Dio();

  /// One lock for each path, so that many widgets asking for the same thing at
  /// once ask the server once.
  static final Map<String, Lock> _locks = {};

  static String _apiUrl = getMainServerURL();
  static String get apiServerURL => _apiUrl;
  static set apiServerURL(String value) {
    _apiUrl = value;
    NetworkCaches.invalidate();
  }

  static Future<Map<String, dynamic>> _once(
    String method,
    String path,
    Object? data,
    String? token, [
    Duration patience = const Duration(seconds: 60),
    Transferred? onTransfer,
  ]) async {
    final reply = await dio.request<dynamic>(
      "$apiServerURL$path",
      data: data,
      onSendProgress: data == null ? null : onTransfer,
      onReceiveProgress: data == null ? onTransfer : null,
      options: Options(
        method: method,
        contentType: Headers.jsonContentType,
        headers: {if (token != null) "Authorization": "Bearer $token"},
        validateStatus: (_) => true,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: patience,
      ),
    );
    final js = reply.data;
    if (js is! Map) {
      throw Exception(
        "The Switchboard server answered with an error (${reply.statusCode}).",
      );
    }
    return typeCorrectJson(js.cast<String, dynamic>());
  }

  static Future<Map<String, dynamic>> _call(
    String method,
    String path, {
    Object? data,
    Duration patience = const Duration(seconds: 60),
    Transferred? onTransfer,
  }) async {
    final token = await Atlantis.A.accessToken();
    var js = await _once(method, path, data, token, patience, onTransfer);
    // Refused before its time, such as after the server's clock was set.
    if (js['reason'] == ServerErrorCodes.error_authentication_failed &&
        token != null) {
      final other = await Atlantis.A.accessToken(not: token);
      js = await _once(method, path, data, other, patience, onTransfer);
    }
    if (js['success'] == true) {
      MemoryState.A.lastErrorRay = "";
    } else {
      MemoryState.A.lastErrorRay = "${js['id']}";
      if (js['reason'] == ServerErrorCodes.error_authentication_failed) {
        throw NotLoggedInException();
      }
    }
    return js;
  }

  /// Reads something, or answers with what it was if that isn't long ago.
  static Future<Map<String, dynamic>> _get(
    String path, [
    Transferred? onTransfer,
  ]) {
    return _locks.putIfAbsent(path, Lock.new).synchronized(() async {
      final cached = NetworkCaches.registry[path];
      if (cached != null && !cached.isStale()) {
        return cached.responseData as Map<String, dynamic>;
      }
      final js = await _call("GET", path, onTransfer: onTransfer);
      if (js['success'] == true) {
        NetworkCaches.registry[path] = NetworkCache(
          path: path,
          requestTime: DateTime.now(),
          responseData: js,
        );
      }
      return js;
    });
  }

  /// Changes something, after which everything is read anew.
  static Future<Map<String, dynamic>> _change(
    String method,
    String path, [
    Object? data,
  ]) async {
    final js = await _call(method, path, data: data);
    NetworkCaches.invalidate();
    return js;
  }

  static Future<S2CLazyResponse> _changed(
    String method,
    String path, [
    Object? data,
  ]) async => S2CLazyResponse.decode(await _change(method, path, data));

  // ---------------------------------------------------------------- account

  static Future<ServerVersionResponse> getServerVersion() async =>
      ServerVersionResponse.fromJson(
        (await _once("GET", "/version", null, null))['data'],
      );

  /// [username] can be empty for whoever is signed in.
  static Future<S2CUserPacket> getUser(String username) async =>
      S2CUserPacket.decode(
        await _get(
          username.isEmpty ? "/user" : "/user/${Uri.encodeComponent(username)}",
        ),
      );

  /// Erases everything but the account itself, images included.
  static Future<S2CLazyResponse> wipeAccount() async {
    await Images.deleteAll();
    return _changed("DELETE", "/wipe");
  }

  /// Puts an export into the account, all of it or nothing. Images are not part
  /// of [data]. Answers with how many of each kind were added.
  static Future<Map<String, int>> importSystem(
    Map<String, dynamic> data, {
    required bool replace,
    Transferred? onTransfer,
  }) async {
    final js = await _call(
      "POST",
      "/import",
      onTransfer: onTransfer,
      data: {"mode": replace ? "replace" : "merge", "data": data},
      patience: const Duration(minutes: 10),
    );
    NetworkCaches.invalidate();
    if (js['success'] != true) {
      throw Exception(switch (js['reason']) {
        ServerErrorCodes.error_payload_too_large =>
          "This system is too large to import.",
        ServerErrorCodes.error_too_many =>
          "There would be too many alters, fields, folders or tags.",
        ServerErrorCodes.error_bad_request ||
        ServerErrorCodes.error_folder_cycle =>
          "Something in this file isn't right, so nothing was imported.",
        _ => "The Switchboard server said no (${js['reason']}).",
      });
    }
    return (js['data'] as Map).cast<String, int>();
  }

  // ---------------------------------------------------------- notifications

  static Future<PushInfo> getPush() async {
    final js = await _call("GET", "/push");
    if (js['success'] != true) {
      throw Exception("The Switchboard server said no (${js['reason']}).");
    }
    return PushInfo.fromJson(js['data']);
  }

  static Future<S2CLazyResponse> savePush(PushInfo info) async =>
      S2CLazyResponse.decode(
        await _call(
          "PUT",
          "/push",
          data: {"switchboard": info.switchboard, "system": info.system},
        ),
      );

  /// [phone] is what the native side answered.
  static Future<void> addPhone(Map<String, dynamic> phone) async {
    final js = await _call("POST", "/push/devices", data: phone);
    if (js['success'] != true) throw Exception("Refused (${js['reason']}).");
  }

  static Future<void> removePhone(String token) =>
      _call("DELETE", "/push/devices", data: {"token": token});

  // ----------------------------------------------------------------- alters

  /// [user] is for administrators, to see somebody else's. [onPage] is told
  /// how many there are so far, and how many there will be.
  static Future<S2CAltersResponse> requestAltersList(
    String? user, {
    void Function(int n, int all)? onPage,
  }) async {
    final count = onPage == null ? 200 : 50;
    final path = "/alters${user == null ? "" : "/$user"}";
    final alters = <Alter>[];
    while (true) {
      final js = await _get("$path?skip=${alters.length}&count=$count");
      if (js['success'] != true) throw Exception("${js['reason']}");
      final page = js['data']['alters'] as List;
      for (final entry in page) {
        alters.add(Alter.decode(entry));
      }
      onPage?.call(alters.length, js['data']['total'] as int);
      if (js['data']['done'] == true || page.isEmpty) break;
    }
    return S2CAltersResponse(alters: alters);
  }

  static Future<S2CAlterResponse> makeNewAlter(String name) async =>
      S2CAlterResponse.decode(
        await _change("PUT", "/alter/new", {
          "alter": {"name": name, "parent": UUID_ZERO, "subid": 0},
        }),
      );

  static Future<S2CAlterResponse> getAlterByID(String id) async =>
      S2CAlterResponse.decode(await _get("/alter/$id"));

  static Future<S2CLazyResponse> updateAlter(Alter alter) =>
      _changed("PATCH", "/alter/${alter.id}", {"alter": alter.encode()});

  static Future<S2CLazyResponse> deleteAlter(String alter) =>
      _changed("DELETE", "/alter/$alter");

  /// Puts these alters first, in this order.
  static Future<S2CLazyResponse> orderAlters(List<String> ids) =>
      _changed("PUT", "/alters/order", {"ids": ids});

  /// Copies an image from elsewhere, or from a `data:` address, to the CDN, and
  /// answers with what an alter can refer to it by, or null if that didn't
  /// work. Throws an [ImageLimitException] if there is no room for it.
  static Future<String?> migrateImage(
    ImageCollection collection,
    String url,
  ) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        isOctoconAddress(url) ||
        !uri.isScheme("https") && !uri.isScheme("http") && uri.data == null) {
      return null;
    }
    try {
      if (uri.data case final data?) {
        return (await Images.upload(
          collection,
          data.contentAsBytes(),
        )).reference;
      }
      final reply = await dio.getUri<List<int>>(
        uri,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 60),
        ),
      );
      final image = await Images.upload(
        collection,
        Uint8List.fromList(reply.data!),
      );
      return image.reference;
    } on DioException {
      return null;
    } on ImageLimitException {
      rethrow;
    } on AtlantisException {
      return null;
    }
  }

  // ----------------------------------------------------------------- fields

  static Future<S2CFieldsResponse> getDataFields() async =>
      S2CFieldsResponse.fromJson(await _get("/fields"));

  static Future<S2CFieldResponse> getField(String fieldID) async =>
      S2CFieldResponse.decode(await _get("/field/$fieldID"));

  static Future<S2CFieldResponse> updateField(ServerField field) async =>
      S2CFieldResponse.decode(
        await _change("POST", "/field/${field.fieldID}", field.encode()),
      );

  /// Create a new field
  ///
  /// [name] The name to give the new field.
  static Future<S2CFieldResponse> newField(
    String name, {
    ServerFieldType type = ServerFieldType.PlainText,
    int order = 999,
  }) async {
    final field = ServerField(
      fieldID: UUID.ZERO,
      fieldName: name,
      fieldType: type,
      sortOrder: order,
    );
    return S2CFieldResponse.decode(
      await _change("POST", "/field/new", field.encode()),
    );
  }

  static Future<S2CLazyResponse> deleteField(String id) =>
      _changed("DELETE", "/field/$id");

  // --------------------------------------------------------------- fronting

  /// Retrieve all fronters from the database.
  ///
  /// [history] Whether to obtain all history or only current fronters
  static Future<S2CFrontHistoryResponse> getFronters(
    bool history, {
    Transferred? onTransfer,
  }) async => S2CFrontHistoryResponse.fromJson(
    await _get("/fronting?history=$history", onTransfer),
  );

  static Future<S2CFrontResponse> setFronting(String alterID) async =>
      S2CFrontResponse.fromJson(
        await _change("POST", "/fronting", {"alter": alterID}),
      );

  /// Inserts a fronter, usually from a data import
  ///
  /// [front] Contains the data to be inserted into the database.
  static Future<S2CLazyResponse> insertFronter(Front front) =>
      _changed("PUT", "/fronting", front.toJson());

  static Future<S2CLazyResponse> deleteFronter(String front) =>
      _changed("DELETE", "/fronting", {"id": front});

  /// Remove a fronter from current front status
  ///
  /// [alter] Fronter ID to update the end time for.
  static Future<S2CLazyResponse> unfrontFronter(String alter) =>
      _changed("PATCH", "/fronting", {"id": alter});

  // ------------------------------------------------------- folders and tags

  static Future<Organization> getOrganization() async {
    final js = await _get("/organize");
    if (js['success'] != true) throw Exception("${js['reason']}");
    return Organization.fromJson(js['data']);
  }

  /// Makes a folder or tag, and answers with its ID.
  static Future<String> newGroup(
    GroupKind kind,
    String name, {
    String? parent,
    String color = "",
    String desc = "",
  }) async {
    final js = await _change("POST", "/${kind.name}/new", {
      "name": name,
      "color": color,
      if (kind == GroupKind.folder) ...{"parent": parent, "desc": desc},
    });
    if (js['success'] != true) throw Exception("${js['reason']}");
    return js['data']['id'] as String;
  }

  /// [changes] can have `name`, `color` and `order`, and for folders `desc`
  /// and `parent`.
  static Future<S2CLazyResponse> updateGroup(
    GroupKind kind,
    String id,
    Map<String, dynamic> changes,
  ) => _changed("PATCH", "/${kind.name}/$id", changes);

  static Future<S2CLazyResponse> deleteGroup(GroupKind kind, String id) =>
      _changed("DELETE", "/${kind.name}/$id");

  /// Exactly these alters will be in it, in this order.
  static Future<S2CLazyResponse> setGroupAlters(
    GroupKind kind,
    String id,
    List<String> alters,
  ) => _changed("PUT", "/${kind.name}/$id", {"alters": alters});

  // ---------------------------------------------------------------- Discord

  static Future<List<DiscordLink>> getDiscordLinks() async {
    final js = await _call("GET", "/discord");
    if (js['success'] != true) throw Exception("${js['reason']}");
    return [for (final l in js['data'] as List) DiscordLink.fromJson(l)];
  }

  /// Takes the code that the bot showed. The answer goes back to the bot.
  static Future<({String confirmation, String discordName})> confirmDiscord(
    String code,
  ) async {
    final js = await _call("POST", "/discord/confirm", data: {"code": code});
    if (js['success'] != true) {
      throw Exception(
        js['reason'] == ServerErrorCodes.error_too_many
            ? "Too many tries. Wait ten minutes and use a new code."
            : "This code is wrong or has expired. Use /link again for a new one.",
      );
    }
    return (
      confirmation: js['data']['confirmation'] as String,
      discordName: js['data']['discord_name'] as String,
    );
  }

  static Future<S2CLazyResponse> setProxyMode(String discordID, String mode) =>
      _changed("PATCH", "/discord", {
        "discord_id": discordID,
        "proxy_mode": mode,
      });

  static Future<S2CLazyResponse> unlinkDiscord(String discordID) =>
      _changed("DELETE", "/discord", {"discord_id": discordID});
}

/// A Discord account that proxies for this system.
class DiscordLink {
  final String id;
  final String name;
  final String proxyMode;

  DiscordLink.fromJson(Map<String, dynamic> js)
    : id = js['discord_id'] as String,
      name = js['discord_name'] as String,
      proxyMode = js['proxy_mode'] as String;
}

abstract class ResponsePacket {
  late String id;
  late String path;
  late String type;
  late String? reason;
  late bool success;
}

class S2CLazyResponse implements ResponsePacket {
  @override
  String id;

  @override
  String path;

  @override
  String? reason;

  @override
  bool success;

  @override
  String type;

  S2CLazyResponse({
    required this.id,
    required this.path,
    required this.reason,
    required this.success,
    required this.type,
  });

  factory S2CLazyResponse.decode(Map<String, dynamic> js) {
    S2CLazyResponse lz = S2CLazyResponse(
      id: UUID_ZERO,
      path: "",
      reason: "reason",
      success: false,
      type: "",
    );

    lz._decode(js);

    return lz;
  }

  void _decode(Map<String, dynamic> js) {
    id = js['id'] ?? UUID_ZERO;
    path = js['path'];
    reason = js['reason'];
    success = js['success'];
    type = js['type'];
  }

  Map<String, dynamic> encode() {
    return {
      "id": id,
      "path": path,
      "success": success,
      "reason": reason,
      "type": type,
    };
  }
}

class S2CUserPacket extends S2CLazyResponse {
  ClientUser? data;

  S2CUserPacket({
    required this.data,
    required super.id,
    required super.path,
    required super.reason,
    required super.success,
    required super.type,
  });

  @override
  Map<String, dynamic> encode() {
    Map<String, dynamic> enc = super.encode();

    enc.addAll({"data": data?.encode()});

    return enc;
  }

  @override
  void _decode(Map<String, dynamic> js) {
    super._decode(js);

    if (js['data'] != null) {
      data = ClientUser.deserialize(js['data']);
    }
  }

  factory S2CUserPacket.decode(Map<String, dynamic> js) {
    S2CUserPacket pkt = S2CUserPacket(
      data: null,
      id: UUID_ZERO,
      path: "path",
      reason: "reason",
      success: false,
      type: "type",
    );
    pkt._decode(js);

    return pkt;
  }
}

class S2CFieldsResponse implements ResponsePacket {
  @override
  String id;

  @override
  String path;

  @override
  String? reason;

  @override
  bool success;

  @override
  String type;

  List<ServerField> data;

  S2CFieldsResponse({
    required this.id,
    required this.path,
    required this.reason,
    required this.success,
    required this.type,
    required this.data,
  });

  Map<String, dynamic> toJson() {
    List<Map<String, dynamic>> fieldJs = [];

    for (var field in data) {
      fieldJs.add(field.encode());
    }

    return {
      "id": id.toString(),
      "path": path,
      "reason": reason,
      "success": success,
      "type": type,
      "data": fieldJs,
    };
  }

  factory S2CFieldsResponse.fromJson(Map<String, dynamic> js) {
    if (!js.containsKey("path")) {
      throw InvalidServerResponseException(
        reason: "Response is not properly formatted",
      );
    }

    List<ServerField> fieldList = [];
    for (var entry in js['data']) {
      fieldList.add(ServerField.decode(entry));
    }

    return S2CFieldsResponse(
      id: js['id'],
      path: js['path'],
      reason: js['reason'],
      success: js['success'],
      type: js['type'],
      data: fieldList,
    );
  }
}

class Alter extends ServerAlter {
  bool _stale = false;

  Alter({
    required super.id,
    required super.user,
    required super.name,
    required super.avatarUrl,
    required super.subid,
    required super.parent,
    required super.flags,
    required super.fields,
    required super.proxyName,
    required super.proxies,
    super.bannerUrl,
    super.sortOrder,
  });

  factory Alter.decode(Map<String, dynamic> js) {
    var x = ServerAlter.decode(js);

    return Alter(
      id: x.id,
      user: x.user,
      name: x.name,
      avatarUrl: x.avatarUrl,
      subid: x.subid,
      parent: x.parent,
      flags: x.flags,
      fields: x.fields,
      proxyName: x.proxyName,
      proxies: x.proxies,
      bannerUrl: x.bannerUrl,
      sortOrder: x.sortOrder,
    );
  }

  void markStale() {
    _stale = true;
  }

  bool get stale => _stale;

  Future<void> pullUpdates() async {
    if (!stale) return;
    var reply = await NetworkInterface.getAlterByID(super.id.toString());
    if (reply.success) {
      Alter alter = reply.data!;
      super.id = alter.id;
      super.user = alter.user;
      _stale = false;
      super.name = alter.name;
      super.avatarUrl = alter.avatarUrl;
      super.subid = alter.subid;
      super.parent = alter.parent;
      super.flags = alter.flags;
      super.fields = alter.fields;
      super.proxyName = alter.proxyName;
      super.proxies = alter.proxies;
      super.bannerUrl = alter.bannerUrl;
      super.sortOrder = alter.sortOrder;
      await isFronting();
    }
  }

  Future<String> getPronouns() async {
    var reply = await NetworkInterface.getDataFields();
    for (var field in reply.data) {
      if (field.fieldType == ServerFieldType.Pronouns) {
        for (var entry in fields) {
          if (entry.id.toString() == field.fieldID.toString()) {
            return entry.data["data"];
          }
        }
      }
    }

    return "";
  }

  void onNewFieldData(ServerFieldData data) {
    addOrUpdateField(data);
  }

  /// Null if there is none.
  String? get avatarAddress => Images.resolve(user.toString(), avatarUrl);

  /// Null if there is none.
  String? get bannerAddress => Images.resolve(user.toString(), bannerUrl);

  /// The server takes these under other names than it gives them.
  @override
  Map<String, dynamic> encode() => {
    ...super.encode(),
    "avatar": avatarUrl,
    "banner": bannerUrl,
  };

  ServerFieldData getDataByFieldID(UUID id) {
    for (var field in fields) {
      if (field.id.toString() == id.toString()) return field;
    }

    return ServerFieldData(id: id, data: {});
  }

  void addOrUpdateField(ServerFieldData data) {
    int indx = -1;
    for (var field in fields) {
      if (field.id.toString() == data.id.toString()) {
        indx = fields.indexOf(field);
      }
    }

    if (indx == -1) {
      print("Add new fieldData: ${data.id.toString()}");
      fields.add(data);
    } else {
      print("Update field data at index $indx!");
      fields[indx].data = data.data;
    }

    sanityCheckFieldData();
  }

  void sanityCheckFieldData() {
    Set<String> seenIds = {};

    fields.removeWhere((field) {
      String id = field.id.toString();

      if (seenIds.contains(id)) {
        return true; // Remove duplicate
      }

      seenIds.add(id);
      return false; // Keep first instance
    });
  }

  Future<List<int>> getAlterColor() async {
    // Download all fields so we have the ID codes
    var reply = await NetworkInterface.getDataFields();
    List<ServerField> srvFields = reply.data;

    late ServerField targetField;

    for (var field in srvFields) {
      if (field.fieldType == ServerFieldType.ColorSys) {
        targetField = field;
      }
    }

    // Enumerate the data to find the field
    for (var data in fields) {
      if (data.id.toString() == targetField.fieldID.toString()) {
        if (data.data["data"] == [0, 0, 0, 0]) return [];
        return data.data["data"];
      }
    }

    return [];
  }

  Future<Fronter> isFronting() async {
    var fronts = await NetworkInterface.getFronters(false);
    for (var fronter in fronts.data) {
      if (fronter.front.alterId.toString() == id.toString()) {
        return fronter;
      }
    }

    return Fronter(
      id: UUID_ZERO,
      front: Front(alterId: id.toString(), start: 0, end: 0),
    );
  }
}

class S2CAltersResponse {
  final List<Alter> alters;

  S2CAltersResponse({required this.alters});
}

class S2CAlterResponse implements ResponsePacket {
  @override
  String id;

  @override
  String path;

  @override
  String? reason;

  @override
  bool success;

  @override
  String type;

  Alter? data;

  S2CAlterResponse({
    required this.id,
    required this.path,
    required this.reason,
    required this.success,
    required this.type,
    required this.data,
  });

  Map<String, dynamic> encode() {
    return {
      "id": id,
      "path": path,
      "reason": reason,
      "success": success,
      "type": type,
      "data": data,
    };
  }

  factory S2CAlterResponse.decode(Map<String, dynamic> js) {
    return S2CAlterResponse(
      id: js['id'],
      path: js['path'],
      reason: js['reason'],
      success: js['success'],
      type: js['type'],
      data: Alter.decode(js['data'] ?? {}),
    );
  }
}

class S2CFieldResponse extends S2CLazyResponse {
  ServerField data;

  S2CFieldResponse({
    required super.id,
    required super.path,
    required super.reason,
    required super.success,
    required super.type,
    required this.data,
  });

  @override
  void _decode(Map<String, dynamic> js) {
    super._decode(js);

    data = ServerField.decode(js['data']);
  }

  @override
  Map<String, dynamic> encode() {
    Map<String, dynamic> enc = super.encode();

    enc.addAll({"data": data.encode()});

    return enc;
  }

  factory S2CFieldResponse.decode(Map<String, dynamic> js) {
    S2CFieldResponse sfr = S2CFieldResponse(
      id: UUID_ZERO,
      path: "path",
      reason: "reason",
      success: false,
      type: "type",
      data: ServerField(
        fieldID: UUID.ZERO,
        fieldName: "name",
        fieldType: ServerFieldType.Unknown,
        sortOrder: 0,
      ),
    );

    sfr._decode(js);

    return sfr;
  }
}

class Front {
  String alterId;
  int start;
  int end;

  Front({required this.alterId, required this.start, required this.end});

  Map<String, dynamic> toJson() {
    return {"alter": alterId, "start": start, "end": end};
  }

  factory Front.fromJson(Map<String, dynamic> js) {
    return Front(
      alterId: js['alter'] ?? UUID_ZERO,
      start: js['start'] ?? 0,
      end: js['end'] ?? 0, // Might be null at times
    );
  }

  bool get currentFronter => end == 0 && start > 0;
}

class Fronter {
  String id;
  Front front;

  Fronter({required this.id, required this.front});

  Map<String, dynamic> toJson() {
    var M = front.toJson();
    M["id"] = id.toString();

    return M;
  }

  factory Fronter.fromJson(Map<String, dynamic> js) {
    return Fronter(id: js['id'], front: Front.fromJson(js));
  }
}

class S2CFrontResponse extends S2CLazyResponse {
  Fronter data;
  S2CFrontResponse({
    required super.id,
    required super.path,
    required super.reason,
    required super.success,
    required super.type,
    required this.data,
  });

  @override
  Map<String, dynamic> encode() {
    var m = super.encode();
    m["data"] = data.toJson();

    return m;
  }

  @override
  void _decode(Map<String, dynamic> js) {
    super._decode(js);

    if (js.containsKey("data") && js['data'] != null) {
      data = Fronter.fromJson(js["data"]);
    }
  }

  factory S2CFrontResponse.fromJson(Map<String, dynamic> js) {
    S2CFrontResponse front = S2CFrontResponse(
      id: UUID_ZERO,
      path: "path",
      reason: "reason",
      success: false,
      type: "type",
      data: Fronter(
        id: UUID_ZERO,
        front: Front(alterId: UUID_ZERO, start: 0, end: 0),
      ),
    );

    front._decode(js);
    return front;
  }
}

class S2CFrontHistoryResponse extends S2CLazyResponse {
  List<Fronter> data;
  S2CFrontHistoryResponse({
    required super.id,
    required super.path,
    required super.reason,
    required super.success,
    required super.type,
    required this.data,
  });

  @override
  Map<String, dynamic> encode() {
    var m = super.encode();
    List<Map<String, dynamic>> dat = [];
    for (var fronter in data) {
      dat.add(fronter.toJson());
    }
    m["data"] = dat;

    return m;
  }

  @override
  void _decode(Map<String, dynamic> js) {
    super._decode(js);
    List<Map<String, dynamic>> datLst = js['data'] ?? [];

    data = [];
    for (var entry in datLst) {
      data.add(Fronter.fromJson(entry));
    }
  }

  factory S2CFrontHistoryResponse.fromJson(Map<String, dynamic> js) {
    S2CFrontHistoryResponse front = S2CFrontHistoryResponse(
      id: UUID_ZERO,
      path: "path",
      reason: "reason",
      success: false,
      type: "type",
      data: [],
    );

    front._decode(js);
    return front;
  }
}
