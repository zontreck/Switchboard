import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/payloads.dart';
import 'package:switchboardd/server/atlantis.dart';
import 'package:switchboardd/server/push.dart';

/// Shared, long-lived server state handed to every route.
class ServerState {
  final MySQLConnectionPool pool;
  final Atlantis atlantis;

  /// Where images are, without a slash at the end.
  final String cdnUrl;

  /// How phones are notified. With [PushConfig.none], they aren't.
  final PushConfig push;

  ServerState({
    required this.pool,
    required this.atlantis,
    required this.cdnUrl,
    this.push = PushConfig.none,
  });
}

/// Thrown by routes to end a request with a JSON error reply.
class RequestError implements Exception {
  final String reason;
  final int status;
  RequestError(this.reason, {this.status = HttpStatus.ok});
}

/// Per-request state and reply helpers.
class RequestContext {
  final HttpRequest request;
  final ServerState state;
  final UUID rayID;
  final String path;
  final String method;

  /// Raw request body.
  final Uint8List bodyBytes;

  /// JSON body, or an empty map when the body is absent or not a JSON object.
  final Map<String, dynamic> body;

  /// Who makes this request, if they sent a valid token.
  final Identity? auth;

  bool _replied = false;

  RequestContext({
    required this.request,
    required this.state,
    required this.rayID,
    required this.bodyBytes,
    required this.body,
    required this.auth,
  }) : path = request.uri.path,
       method = request.method;

  MySQLConnectionPool get pool => state.pool;
  bool get loggedIn => auth != null;
  bool get replied => _replied;
  Map<String, String> get query => request.uri.queryParameters;

  /// Path segments, without empty entries. `/alter/abc` -> `["alter", "abc"]`.
  List<String> get segments =>
      path.split('/').where((s) => s.isNotEmpty).toList();

  /// The path segment after the route name, e.g. the `abc` in `/alter/abc`.
  String? get pathArg => segments.length > 1 ? segments[1] : null;

  /// Returns who is signed in, or throws a not-logged-in error.
  Identity requireLogin() {
    final a = auth;
    if (a == null) {
      throw RequestError(ServerErrorCodes.error_authentication_failed);
    }
    return a;
  }

  /// Requires administrative access, such as the Discord bot has.
  Identity requireAdmin() {
    final a = requireLogin();
    if (!a.isAdmin) {
      throw RequestError(ServerErrorCodes.error_insufficient_privileges);
    }
    return a;
  }

  void requireMethod(String wanted) {
    if (method != wanted) {
      throw RequestError(ServerErrorCodes.error_method_not_allowed);
    }
  }

  void _markReplied() {
    if (_replied) {
      throw StateError("A reply has already been sent for ${rayID.toString()}");
    }
    _replied = true;
  }

  void sendJson(BasicResponse response, {int status = HttpStatus.ok}) {
    _markReplied();
    final body = utf8.encode(json.encode(response.encode()));
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      // So that the app can show how much of it has arrived.
      ..contentLength = body.length
      ..add(body);
  }

  /// Replies with the standard envelope and an arbitrary `data` member.
  void sendData(dynamic data, {bool success = true, String reason = ""}) {
    sendJson(
      DataResponse(
        data: data,
        Success: success,
        Path: path,
        Method: method,
        ID: rayID,
        Reason: reason,
      ),
    );
  }

  void sendOk([String reason = ""]) {
    sendJson(
      BasicResponse(
        Success: true,
        Path: path,
        Method: method,
        ID: rayID,
        Reason: reason,
      ),
    );
  }

  void sendError(String reason, {int status = HttpStatus.ok}) {
    sendJson(
      BasicResponse(
        Success: false,
        Path: path,
        Method: method,
        ID: rayID,
        Reason: reason,
      ),
      status: status,
    );
  }

  void sendBytes(
    List<int> bytes,
    ContentType type, {
    Map<String, String> headers = const {},
  }) {
    _markReplied();
    request.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = type;
    headers.forEach((k, v) => request.response.headers.set(k, v));
    request.response.add(bytes);
  }
}

/// Reads a JSON value as a String, or null if it is not one.
String? jsString(dynamic v) => v is String ? v : null;

/// Reads a JSON value as an int, accepting numeric strings and bools.
int? jsInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is bool) return v ? 1 : 0;
  if (v is String) return int.tryParse(v);
  return null;
}

/// Reads a JSON value as a UUID, or null if it is not a well formed UUID string.
UUID? jsUUID(dynamic v) {
  if (v is! String || !UUID.validate(v)) return null;
  return UUID.parse(v);
}
