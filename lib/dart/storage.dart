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
import 'package:switchboard/dart/friends.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboardd/background.dart';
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

  /// What is turned on.
  final Set<PushTopic> on;

  const PushInfo({
    required this.ios,
    required this.android,
    this.on = const {},
  });

  PushInfo.fromJson(Map<String, dynamic> js)
    : ios = js['ios'] == true,
      android = (js['android'] as Map?)?.map((k, v) => MapEntry("$k", "$v")),
      on = {
        for (final t in PushTopic.values)
          if (js[t.key] == true) t,
      };

  PushInfo turned(PushTopic topic, bool to) => PushInfo(
    ios: ios,
    android: android,
    on: to ? {...on, topic} : ({...on}..remove(topic)),
  );

  /// To any kind of phone.
  bool get sends => ios || android != null;

  /// To this kind of phone.
  bool get available => switch (defaultTargetPlatform) {
    TargetPlatform.iOS => ios,
    TargetPlatform.android => android != null,
    _ => false,
  };
}

/// What can be turned on and off for the whole account.
enum PushTopic {
  /// Of Astara Studios, except for [updates].
  alerts("alerts"),
  updates("updates"),

  /// Somebody wants to be a friend.
  requests("requests"),

  /// The fronts of friends, and one's own for them. Each friend can be turned
  /// off, too: see [Person.hearFront] and [Person.tellFront].
  fronts("fronts"),
  shareFronts("share_fronts");

  /// Its name on the server.
  final String key;
  const PushTopic(this.key);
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
      if (reply.statusCode == 400 && "$js".trim() == "Invalid Request") {
        throw const NotOnServer();
      }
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

  /// Puts [background] behind the app, or the usual one for null.
  static Future<void> setBackground(Background? background) async {
    await _ask("PUT", "/background", data: {"background": background});
    // One's own profile has it.
    NetworkCaches.registry.clear();
  }

  /// Saves what somebody writes about their system. Empty for nothing.
  static Future<void> setBio(String bio) async {
    await _ask(
      "PUT",
      "/bio",
      data: {"bio": bio},
      errors: const {
        ServerErrorCodes.error_payload_too_large: "This is too long.",
      },
    );
    NetworkCaches.registry.clear();
  }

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
          "There would be too many alters, fields, folders or groups.",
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

  static Future<void> setPush(PushTopic topic, bool on) =>
      _ask("PUT", "/push", data: {topic.key: on});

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

  /// Corrects when somebody fronted. [front] is the ID of the front, and [end]
  /// is null for one that isn't over.
  static Future<S2CLazyResponse> correctFront(
    String front,
    int start,
    int? end,
  ) => _changed("PATCH", "/fronting", {
    "front": front,
    "start": start,
    "end": ?end,
  });

  // ------------------------------------------------------------------- folders

  static Future<Organization> getOrganization() async {
    final js = await _get("/organize");
    if (js['success'] != true) throw Exception("${js['reason']}");
    return Organization.fromJson(js['data']);
  }

  /// Makes a folder, and answers with its ID.
  static Future<String> newGroup(
    GroupKind kind,
    String name, {
    String? parent,
    String color = "",
    String desc = "",
    bool? counted,
  }) async {
    final js = await _change("POST", "/${kind.name}/new", {
      "name": name,
      "color": color,
      "counted": ?counted,
      if (kind == GroupKind.folder) ...{"parent": parent, "desc": desc},
    });
    if (js['success'] != true) throw Exception("${js['reason']}");
    return js['data']['id'] as String;
  }

  /// [changes] can have `name`, `color`, `order` and `counted`, and for folders `desc`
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

  // ---------------------------------------------------------------- friends

  /// Like [_call], for what doesn't change one's own system. [errors] are the
  /// texts for some of the server's reasons.
  static Future<dynamic> _ask(
    String method,
    String path, {
    Object? data,
    Map<String, String> errors = const {},
  }) async {
    final js = await _call(method, path, data: data);
    if (js['success'] == true) return js['data'];
    final reason = js['reason'];
    throw Exception(
      errors[reason] ?? "The Switchboard server said no ($reason).",
    );
  }

  static Future<Friends> getFriends() async =>
      Friends.fromJson(await _ask("GET", "/friends"));

  /// Who has [username], or null if nobody does.
  static Future<Person?> findPerson(String username) async {
    final js = await _call("GET", "/user/${Uri.encodeComponent(username)}");
    if (js['success'] != true) return null;
    return Person(
      id: js['data']['id'],
      name: js['data']['user'],
      employee: js['data']['employee'] == true,
    );
  }

  /// Asks [person], or accepts if they asked before. Answers with whether the
  /// two are friends now.
  static Future<bool> addFriend(Person person, {bool byID = false}) async {
    final js = await _ask(
      "POST",
      "/friends",
      data: byID ? {"id": person.id} : {"name": person.name},
      errors: {
        ServerErrorCodes.error_no_such_user:
            "${person.name} hasn't used Switchboard since the export, or "
            "deleted their account.",
        ServerErrorCodes.error_bad_request: "That is you.",
        ServerErrorCodes.error_too_many:
            "There are too many friends or requests. Take some back first.",
      },
    );
    return js['state'] == "friends";
  }

  static Future<void> removeFriend(Person person, FriendList from) =>
      _ask("DELETE", "/friends/${person.id}", data: {"from": from.name});

  /// Gives a friend exactly these groups. The first one counts most.
  static Future<void> setFriendGroups(String friend, List<String> groups) =>
      _ask("PATCH", "/friends/$friend", data: {"groups": groups});

  /// Whether a friend is told when one's front changes, and whether one is told
  /// of theirs. Null leaves it as it is.
  static Future<void> setFrontNews(String friend, {bool? tell, bool? hear}) =>
      _ask(
        "PATCH",
        "/friends/$friend",
        data: {"tell_front": ?tell, "hear_front": ?hear},
      );

  static Future<List<AccessGroup>> getAccessGroups() async => [
    for (final g in await _ask("GET", "/groups") as List)
      AccessGroup.fromJson(g),
  ];

  /// Answers with the ID of the new group, which can start as a [copy].
  static Future<String> newAccessGroup(String name, {String? copy}) async =>
      (await _ask(
        "POST",
        "/groups",
        data: {"name": name, "copy": ?copy},
        errors: const {
          ServerErrorCodes.error_too_many: "You have too many groups.",
          ServerErrorCodes.error_bad_request: "This name is too long.",
        },
      ))['id'];

  /// [changes] can have a `name`, and rules in `all` and `alters`, where null
  /// takes one away. What isn't in it stays.
  static Future<AccessGroup> changeAccessGroup(
    String id,
    Map<String, dynamic> changes,
  ) async => AccessGroup.fromJson(
    await _ask(
      "PATCH",
      "/groups/$id",
      data: changes,
      errors: const {
        ServerErrorCodes.error_bad_request:
            "This name is too long, or a field is gone.",
      },
    ),
  );

  static Future<void> deleteAccessGroup(String id) =>
      _ask("DELETE", "/groups/$id");

  /// What somebody shows to whoever is signed in. With one's own ID, it is what
  /// somebody with [groups] would see.
  static Future<SharedSystem> getShared(
    String id, {
    List<String>? groups,
  }) async {
    final pages = <Map<String, dynamic>>[];
    int? skip = 0;
    while (skip != null) {
      final query = Uri(
        queryParameters: {
          "id": id,
          "skip": "$skip",
          "count": "500",
          if (groups != null) "groups": groups.join(","),
        },
      ).query;
      final page = await _ask(
        "GET",
        "/shared?$query",
        errors: const {
          ServerErrorCodes.error_no_such_user: "This account is gone.",
        },
      );
      pages.add((page as Map).cast());
      final int? next = page['next'];
      // It always goes on, or this would never end.
      skip = next != null && next > skip ? next : null;
    }
    return SharedSystem.fromPages(pages);
  }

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

  static Future<DiscordSettings> getDiscordSettings() async {
    final js = await _call("GET", "/discord/settings");
    if (js['success'] != true) _noDiscordSettings(js['reason']);
    return DiscordSettings.fromJson(js['data']);
  }

  /// Changes what isn't null, and answers with what the settings are then.
  static Future<DiscordSettings> changeDiscordSettings({
    String? tag,
    bool? tagOn,
    bool? showPronouns,
  }) async {
    final js = await _call(
      "PATCH",
      "/discord/settings",
      data: {"tag": ?tag, "tag_on": ?tagOn, "show_pronouns": ?showPronouns},
    );
    if (js['success'] != true) _noDiscordSettings(js['reason']);
    return DiscordSettings.fromJson(js['data']);
  }

  /// An older server takes this for something that only the bot may do.
  static Never _noDiscordSettings(Object? reason) => throw switch (reason) {
    ServerErrorCodes.error_insufficient_privileges ||
    ServerErrorCodes.error_method_not_allowed => const NoDiscordSettings(),
    _ => Exception("The Switchboard server said no ($reason)."),
  };

  static Future<S2CLazyResponse> unlinkDiscord(String discordID) =>
      _changed("DELETE", "/discord", {"discord_id": discordID});
}

/// The server is too old for what was asked of it.
class NotOnServer implements Exception {
  const NotOnServer();

  @override
  String toString() =>
      "Exception: This Switchboard server is older than the app, and doesn't "
      "have this yet.";
}

/// The server is too old for them.
class NoDiscordSettings implements Exception {
  const NoDiscordSettings();

  @override
  String toString() =>
      "Exception: This Switchboard server doesn't have these settings yet.";
}

/// The most that a system tag can have, as on the server.
const int maxSystemTag = 60;

/// What the bot adds to names, for all Discord accounts of the system.
class DiscordSettings {
  final String tag;

  /// While this is off, the tag is only kept.
  final bool tagOn;
  final bool showPronouns;

  DiscordSettings.fromJson(Map<String, dynamic> js)
    : tag = js['tag'] as String,
      tagOn = js['tag_on'] as bool,
      showPronouns = js['show_pronouns'] as bool;

  Map<String, dynamic> toJson() => {
    "tag": tag,
    "tag_on": tagOn,
    "show_pronouns": showPronouns,
  };

  /// How a name looks, with [tag] instead of the one that is saved.
  String example({String? tag}) {
    final end = tagOn ? tag ?? this.tag : "";
    return "Tara${showPronouns ? " (She/they)" : ""}"
        "${end.isEmpty ? "" : " $end"}";
  }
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
    super.background,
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
      background: x.background,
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
      super.background = alter.background;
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

  /// [background] with the full address of its image.
  Background? get shownBackground => Images.behind(user.toString(), background);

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
