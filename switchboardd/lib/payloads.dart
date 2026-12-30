import 'dart:convert';

import 'package:switchboardd/background.dart';
import 'package:libac_dart/utils/Converter.dart';
import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboardd/funcs.dart';
import 'package:switchboardd/users.dart';

class BasicResponse {
  bool Success = false;
  String Path = "/";
  String Method = "GET";
  UUID ID = UUID.ZERO;
  String Reason = "";

  BasicResponse({
    required this.Success,
    required this.Path,
    required this.Method,
    required this.ID,
    required this.Reason,
  });

  /// Decode universal response fields.
  void decode(Map<String, dynamic> js) {
    Success = js['success'] ?? false;
    Path = js['path'] ?? "/";
    Method = js['type'] ?? "GET";
    ID = UUID.parse(js['id']);
    Reason = js['reason'] ?? "";
  }

  /// Encode universal response fields.
  Map<String, dynamic> encode() {
    return {
      "success": Success,
      "path": Path,
      "type": Method,
      "id": ID.toString(),
      "reason": Reason,
    };
  }
}

class LazyResponse extends BasicResponse {
  LazyResponse({
    required super.Success,
    required super.Path,
    required super.Method,
    required super.ID,
    required super.Reason,
  });

  LazyResponse.fromJson(Map<String, dynamic> js)
    : super(ID: UUID.ZERO, Success: false, Path: "", Method: "", Reason: "") {
    decode(js);
  }
}

class ServerVersionResponse extends BasicResponse {
  String product;
  String version;
  String backendVersion;

  ServerVersionResponse({
    required this.product,
    required this.version,
    required this.backendVersion,
    required super.Success,
    required super.Path,
    required super.Method,
    required super.ID,
    required super.Reason,
  });

  ServerVersionResponse.fromJson(Map<String, dynamic> js)
    : product = "",
      version = "",
      backendVersion = "",
      super(ID: UUID.ZERO, Success: true, Method: "", Reason: "", Path: "") {
    super.decode(js);

    product = js['product'] as String;
    version = js['version'] as String;
    backendVersion = js['backend'] as String;
  }

  @override
  Map<String, dynamic> encode() {
    var base = super.encode();
    base["data"] = {
      "product": product,
      "version": version,
      "backend": backendVersion,
    };

    return base;
  }
}

class ServerPolicyResponse extends BasicResponse {
  String termsOfService;
  String privacyPolicy;
  bool policiesEnabled;
  ServerPolicyResponse({
    required this.termsOfService,
    required this.privacyPolicy,
    required this.policiesEnabled,
    required super.Success,
    required super.Path,
    required super.Method,
    required super.ID,
    required super.Reason,
  });

  ServerPolicyResponse.fromJson(Map<String, dynamic> js)
    : termsOfService = "",
      privacyPolicy = "",
      policiesEnabled = false,
      super(ID: UUID.ZERO, Success: false, Path: "", Method: "", Reason: "") {
    super.decode(js);

    final data = js['data'];
    // Servers before 0.1.0 only said so if there were none.
    policiesEnabled = data is Map && data['enabled'] != false;
    if (!policiesEnabled) return;
    termsOfService = data['tos'];
    privacyPolicy = data['privacy'];
  }

  @override
  Map<String, dynamic> encode() {
    var js = super.encode();
    if (policiesEnabled) {
      js['data'] = {
        "enabled": true,
        "tos": termsOfService,
        "privacy": privacyPolicy,
      };
    } else {
      js['data'] = {"enabled": false};
    }

    return js;
  }
}

/// How long what somebody writes about their system can be. Dart, JavaScript and
/// C# all count like this.
const int maxBio = 10000;

class ServerUserResponse extends BasicResponse {
  String user;
  String displayName;
  int alterCount;

  /// How many of them others are told about. Only in one's own profile.
  int? countedAlters;

  /// Behind the app. Only in one's own profile.
  Background? background;

  /// About the whole system, in Markdown. Only in one's own profile. For others,
  /// `/shared` has it.
  String? bio;
  int accountLevel;

  /// Works for Astara Studios.
  bool employee;
  UUID id;
  List<ServerField> fields;

  ServerUserResponse({
    this.employee = false,
    this.countedAlters,
    this.background,
    this.bio,
    required this.user,
    required this.displayName,
    required this.alterCount,
    required this.accountLevel,
    required this.id,
    required this.fields,
    required super.Success,
    required super.Path,
    required super.Method,
    required super.ID,
    required super.Reason,
  });

  ServerUserResponse.fromJson(Map<String, dynamic> js)
    : user = "",
      displayName = "",
      alterCount = 0,
      accountLevel = 0,
      employee = false,
      id = UUID.ZERO,
      fields = [],
      super(ID: UUID.ZERO, Path: "", Success: false, Method: "", Reason: "") {
    decode(js);

    // The user payload lives under `data`; fall back to the root for older replies.
    final Map<String, dynamic> d = js['data'] is Map<String, dynamic>
        ? js['data'] as Map<String, dynamic>
        : js;
    user = d['user'] ?? "";
    displayName = d['displayName'] ?? "";
    alterCount = d['alter_count'] ?? 0;
    countedAlters = d['counted_alters'];
    background = Background.read(d['background']);
    bio = d['bio'];
    accountLevel = d['level'] ?? 0;
    employee = d['employee'] == true;
    id = d['id'] == null ? UUID.ZERO : UUID.parse(d['id']);
    fields = [];
    for (var field in (d['fields'] as List? ?? const [])) {
      fields.add(ServerField.decode(field as Map<String, dynamic>));
    }
  }

  @override
  Map<String, dynamic> encode() {
    var base = super.encode();
    List<Map<String, dynamic>> lst = [];
    for (var field in fields) {
      lst.add(field.encode());
    }

    base["data"] = {
      "user": user,
      "displayName": displayName,
      "alter_count": alterCount,
      "counted_alters": ?countedAlters,
      "background": ?background?.toJson(),
      "bio": ?bio,
      "level": accountLevel,
      "employee": employee,
      "id": id.toString(),
      "fields": lst,
    };

    return base;
  }
}

class ClientUser {
  UUID ID;
  String Name;
  String DisplayName;
  int AccountLevel;
  int AlterCount;

  /// How many of them others are told about. Null if an old server didn't say.
  int? CountedAlters;

  /// Behind the app, or null for the usual one.
  Background? background;

  /// About the whole system.
  String? bio;
  int FetchTime;
  List<ServerField> Fields;

  factory ClientUser.NUL() {
    return ClientUser(
      ID: UUID.ZERO,
      Name: "N/A",
      DisplayName: "N/A",
      AccountLevel: 0,
      AlterCount: 0,
      Fields: [],
    );
  }

  ClientUser({
    required this.ID,
    required this.Name,
    required this.DisplayName,
    required this.AccountLevel,
    required this.AlterCount,
    this.CountedAlters,
    this.background,
    this.bio,
    required this.Fields,
  }) : FetchTime = TimeUtils.getUnixTimestamp();

  factory ClientUser.deserialize(Map<String, dynamic> js) {
    UUID idx = UUID.ZERO;
    if (js['id'] is String && UUID.validate(js['id'])) {
      idx = UUID.parse(js['id']);
    }

    String username = "";
    if (js.containsKey("user")) {
      username = js['user'];
    }

    String displayName = "";
    if (js.containsKey("displayName")) {
      displayName = js['displayName'];
    }

    int alterCount = 0;
    if (js.containsKey("alter_count")) {
      alterCount = js['alter_count'] as int;
    }

    int accountLevel = 0;
    if (js.containsKey("level")) {
      accountLevel = js['level'];
    }
    List<ServerField> fields = [];
    if (js.containsKey("fields")) {
      List<dynamic> jsFields = js['fields'];
      for (var field in jsFields) {
        fields.add(ServerField.decode(field));
      }
    }

    return ClientUser(
      ID: idx,
      Name: username,
      DisplayName: displayName,
      AccountLevel: accountLevel,
      AlterCount: alterCount,
      CountedAlters: js['counted_alters'] as int?,
      background: Background.read(js['background']),
      bio: js['bio'] as String?,
      Fields: fields,
    );
  }

  Map<String, dynamic> encode() {
    return {
      "id": ID.toString(),
      "user": Name,
      "displayName": DisplayName,
      "alter_count": AlterCount,
      "level": AccountLevel,
    };
  }
}

class ServerUser {
  String username;
  UUID userID;
  int accountLevel;
  int alterCount;

  String displayName;

  String getAccountLevelStr() {
    return getAccountLevel(accountLevel);
  }

  ServerUser({
    required this.username,
    required this.userID,
    required this.accountLevel,
    required this.alterCount,
    required this.displayName,
  });
}

enum ServerFieldType {
  Description(-1),
  ColorSys(-2),
  Pronouns(-3),
  Unknown(-9999),
  PlainText(0),
  Markdown(1),
  Color(2),
  Date(3),
  Number(4),
  Boolean(5),
  ColorList(6),
  ProgressBar(7),

  /// The Seal of Astara, only for employees. There is one at most, and it has no
  /// name of its own.
  Seal(8);

  static const sealName = "Seal of Astara";

  const ServerFieldType(int type) : _type = type;

  final int _type;

  static ServerFieldType valueOf(int type) {
    if (Description._type == type) return Description;
    if (ColorSys._type == type) return ColorSys;
    if (Pronouns._type == type) return Pronouns;
    if (PlainText._type == type) return PlainText;
    if (Markdown._type == type) return Markdown;
    if (Color._type == type) return Color;
    if (Date._type == type) return Date;
    if (Number._type == type) return Number;
    if (Boolean._type == type) return Boolean;
    if (ColorList._type == type) return ColorList;
    if (ProgressBar._type == type) return ProgressBar;
    if (Seal._type == type) return Seal;

    return Unknown;
  }

  int value() {
    return _type;
  }

  @override
  String toString() {
    switch (this) {
      case Description:
        return "Description (Markdown, System Field)";
      case ColorSys:
        return "Color (System Field)";
      case Pronouns:
        return "Pronouns (Plain Text, System Field)";
      case Unknown:
        return "Unknown Type";
      case PlainText:
        return "Plain Text";
      case Markdown:
        return "Text (Markdown)";
      case Color:
        return "Color";
      case Date:
        return "Date";
      case Number:
        return "Number";
      case Boolean:
        return "Boolean (Yes/No)";
      case ColorList:
        return "List of Colors";
      case ProgressBar:
        return "Progress Bar";
      case Seal:
        return sealName;
    }
  }
}

class ServerField {
  UUID fieldID;
  String fieldName;
  ServerFieldType fieldType;
  int sortOrder;

  ServerField({
    required this.fieldID,
    required this.fieldName,
    required this.fieldType,
    required this.sortOrder,
  });

  Map<String, dynamic> encode() {
    return {
      "id": fieldID.toString(),
      "name": fieldName,
      "type": fieldType.value(),
      "order": sortOrder,
    };
  }

  static ServerField decode(Map<String, dynamic> js) {
    return ServerField(
      fieldID: UUID.parse(js['id']),
      fieldName: js['name'],
      fieldType: ServerFieldType.valueOf(js['type']),
      sortOrder: js['order'],
    );
  }
}

class ServerFieldsResponse extends BasicResponse {
  List<ServerField> fields;

  ServerFieldsResponse({
    required this.fields,
    required super.Success,
    required super.Path,
    required super.Method,
    required super.ID,
    required super.Reason,
  });

  ServerFieldsResponse.fromJson(Map<String, dynamic> js)
    : fields = [],
      super(ID: UUID.ZERO, Reason: "", Success: false, Path: "", Method: "") {
    super.decode(js);

    fields = [];
    for (var entry in js['data']) {
      fields.add(ServerField.decode(entry));
    }
  }

  @override
  Map<String, dynamic> encode() {
    var ret = super.encode();
    List<Map<String, dynamic>> lst = [];
    for (var entry in fields) {
      lst.add(entry.encode());
    }

    ret['data'] = lst;

    return ret;
  }
}

class ServerFieldData {
  UUID id;
  Map<String, dynamic> data = {};

  ServerFieldData({required this.id, required this.data});

  Map<String, dynamic> toJson() {
    return {"id": id.toString(), "value": data};
  }

  static ServerFieldData decode(Map<String, dynamic> js) {
    return ServerFieldData(id: UUID.parse(js['id']), data: js['value']);
  }
}

/// In the flags of an alter: they aren't in the count that others see. 1 was
/// once meant for the opposite, but nobody could ever set it.
const int ALTER_NOT_COUNTED = 2;

class ServerAlter {
  UUID id;
  UUID user;
  String name;
  String avatarUrl;

  /// Like [avatarUrl]: empty, an https address, or the name of an image.
  String bannerUrl;

  /// Behind their page. Null for that of the account.
  Background? background;
  int sortOrder;
  int subid;
  UUID parent;
  int flags;
  List<ServerFieldData> fields;
  String proxyName;
  List<String> proxies;

  ServerAlter({
    required this.id,
    required this.user,
    required this.name,
    required this.avatarUrl,
    this.bannerUrl = "",
    this.background,
    this.sortOrder = 0,
    required this.subid,
    required this.parent,
    required this.flags,
    required this.fields,
    required this.proxyName,
    required this.proxies,
  });

  Map<String, dynamic> encode() {
    return {
      "id": id.toString(),
      "user": user.toString(),
      "name": name,
      "avatar_url": avatarUrl,
      "banner_url": bannerUrl,
      "background": background?.toJson(),
      "order": sortOrder,
      "subid": subid,
      "parent": parent.toString(),
      "flags": flags,
      "fields": base64Encoder.base64Enc(json.encode({"A": encodeFields()})),
      "proxy_name": proxyName,
      "proxies": proxies,
    };
  }

  static List<dynamic> parseFields(dynamic js) {
    List<dynamic> fieldsJs = [];
    try {
      var jsA = js;
      jsA ??= "eyJBIjogW119";

      var jsB = base64Encoder.base64Dec(jsA);
      var jsC = typeCorrectJsonDecode(jsB);
      fieldsJs = jsC["A"];
    } catch (A) {}

    return fieldsJs;
  }

  static ServerAlter decode(Map<String, dynamic> js) {
    var fieldsJs = parseFields(js['fields']);
    List<dynamic> proxies = js['proxies'] ?? [];

    var alter = ServerAlter(
      id: UUID.parse(js['id']),
      user: UUID.parse(js['user']),
      name: js['name'],
      avatarUrl: js['avatar_url'] ?? "",
      bannerUrl: js['banner_url'] ?? "",
      background: Background.read(js['background']),
      sortOrder: js['order'] ?? 0,
      subid: js['subid'],
      parent: UUID.validate(js['parent'] ?? "")
          ? UUID.parse(js['parent'])
          : UUID.ZERO,
      flags: js['flags'],
      fields: decodeFields(fieldsJs),
      proxyName: js['proxy_name'] ?? "",
      proxies: [for (final p in proxies) p.toString()],
    );

    return alter;
  }

  static List<ServerFieldData> decodeFields(List<dynamic> js) {
    List<ServerFieldData> fields = [];
    for (var entry in js) {
      fields.add(ServerFieldData.decode(entry));
    }

    return fields;
  }

  List<Map<String, dynamic>> encodeFields() {
    List<Map<String, dynamic>> ret = [];
    for (var entry in fields) {
      ret.add(entry.toJson());
    }

    return ret;
  }
}

class ServerAltersResponse extends BasicResponse {
  List<ServerAlter> alters = [];
  int alterCount;
  int totalAlters;
  bool done;

  ServerAltersResponse({
    required this.alters,
    required this.alterCount,
    required this.totalAlters,
    required this.done,
    required super.Success,
    required super.Path,
    required super.Method,
    required super.ID,
    required super.Reason,
  });

  ServerAltersResponse.fromJs(Map<String, dynamic> js)
    : alters = [],
      alterCount = 0,
      totalAlters = 0,
      done = false,
      super(ID: UUID.ZERO, Success: false, Path: "", Method: "", Reason: "") {
    alters = [];
    alterCount = js['data']['count'];
    totalAlters = js['data']['total'];
    done = js['data']['done'];
    super.decode(js);

    for (var entry in js['data']['alters']) {
      alters.add(ServerAlter.decode(entry));
    }
  }

  @override
  Map<String, dynamic> encode() {
    var js = super.encode();
    List<Map<String, dynamic>> alterLst = [];

    for (var alter in alters) {
      alterLst.add(alter.encode());
    }

    js['data'] = {
      "count": alterCount,
      "total": totalAlters,
      "alters": alterLst,
      "done": done,
    };

    return js;
  }
}

/// A response carrying an arbitrary JSON `data` member.
///
/// Used by endpoints ported from the legacy PHP API, whose `data` shapes are
/// kept identical so existing clients continue to decode them.
class DataResponse extends BasicResponse {
  dynamic data;

  DataResponse({
    required this.data,
    required super.Success,
    required super.Path,
    required super.Method,
    required super.ID,
    required super.Reason,
  });

  DataResponse.fromJson(Map<String, dynamic> js)
    : super(ID: UUID.ZERO, Success: false, Path: "", Method: "", Reason: "") {
    decode(js);
    data = js['data'];
  }

  @override
  Map<String, dynamic> encode() {
    var base = super.encode();
    base['data'] = data;
    return base;
  }
}
