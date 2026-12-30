import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboardd/audit.dart';
import 'package:switchboardd/dart/sbproj.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/funcs.dart';
import 'package:switchboardd/payloads.dart';
import 'package:switchboardd/server/atlantis.dart';
import 'package:switchboardd/server/context.dart';
import 'package:switchboardd/server/routes/alter.dart';
import 'package:switchboardd/server/routes/auth.dart';
import 'package:switchboardd/server/routes/discord.dart';
import 'package:switchboardd/server/routes/field.dart';
import 'package:switchboardd/server/routes/friends.dart';
import 'package:switchboardd/server/routes/import.dart';
import 'package:switchboardd/server/routes/organize.dart';
import 'package:switchboardd/server/routes/fronting.dart';
import 'package:switchboardd/server/routes/push.dart';
import 'package:switchboardd/server/routes/user.dart';

/// Largest request body accepted. Leaves room for the fields of an alter, which
/// are sent base64 encoded. Images go to the CDN instead.
const int MAX_BODY_BYTES = 2 * 1024 * 1024;

/// The same for a whole system, which only `/import` takes, and only from
/// somebody who is signed in.
const int MAX_IMPORT_BYTES = 32 * 1024 * 1024;

/// Largest request body stored verbatim in the audit log.
const int MAX_AUDITED_BODY = 4096;

typedef RouteHandler = Future<void> Function(RequestContext ctx);

/// Picks the handler for a path, or null if none matches.
RouteHandler? resolveRoute(String path) {
  final segments = path.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.isEmpty) return null;
  final head = segments.first;

  switch (head) {
    case "robots.txt":
      return (ctx) async {
        ctx.sendBytes(
          utf8.encode("User-Agent: *\nDisallow: /"),
          ContentType.text,
        );
      };
    case "version":
      return (ctx) async => ctx.sendJson(
        ServerVersionResponse(
          product: "Switchboard API Server (switchboardd)",
          version: SBProject.PUBSPEC_VERSION,
          backendVersion: SBProject.BACKEND_VERSION,
          Success: true,
          Path: ctx.path,
          Method: ctx.method,
          ID: ctx.rayID,
          Reason: "",
        ),
      );
    case "sync":
      if (segments.length != 2) return null;
      if (segments[1] == "policy") {
        return (ctx) async => ctx.sendJson(
          ServerPolicyResponse(
            termsOfService: SBProject.BACKEND_TOS,
            privacyPolicy: SBProject.BACKEND_PRIVACY,
            policiesEnabled: SBProject.BACKEND_POLICIES_ENABLED,
            Success: true,
            Path: ctx.path,
            Method: ctx.method,
            ID: ctx.rayID,
            Reason: "",
          ),
        );
      }
      return null;
    case "auth":
      return segments.length == 2 && segments[1] == "check"
          ? handleAuthCheck
          : null;
    case "push":
      return segments.length == 1
          ? handlePush
          : segments.length == 2 && segments[1] == "devices"
          ? handlePushDevices
          : null;
    case "discord":
      return segments.length <= 3 ? handleDiscord : null;
  }

  // Routes taking at most one argument: /name or /name/{arg}
  if (segments.length > 2) return null;
  switch (head) {
    case "user":
      return handleUser;
    case "alter":
      return handleAlter;
    case "alters":
      return handleAlters;
    case "friends":
      return handleFriends;
    case "groups":
      return handleGroups;
    case "shared":
      return segments.length == 1 ? handleShared : null;
    case "field":
      return handleField;
    case "folder" || "tag":
      return handleFolder;
    case "organize":
      return segments.length == 1 ? handleOrganize : null;
    case "fields":
      return segments.length == 1 ? handleFields : null;
    case "fronting":
      return segments.length == 1 ? handleFronting : null;
    case "feedback":
      return segments.length == 1 ? handleFeedback : null;
    case "import":
      return segments.length == 1 ? handleImport : null;
    case "background":
      return segments.length == 1 ? handleBackground : null;
    case "bio":
      return segments.length == 1 ? handleBio : null;
    case "wipe":
      return segments.length == 1 ? handleWipe : null;
  }
  return null;
}

/// Extracts the bearer token from `Authorization`, or the legacy `X-SB-Auth` header.
String? extractToken(HttpRequest request) {
  final header =
      request.headers.value(HttpHeaders.authorizationHeader) ??
      request.headers.value("x-sb-auth");
  if (header == null) return null;
  final trimmed = header.trim();
  if (trimmed.isEmpty) return null;
  final parts = trimmed.split(RegExp(r'\s+'));
  if (parts.length == 2 && parts[0].toLowerCase() == "bearer") return parts[1];
  return parts.length == 1 ? parts[0] : null;
}

/// Reads the body, refusing anything larger than [most].
Future<Uint8List?> _readBody(HttpRequest request, int most) async {
  if (request.contentLength > most) return null;
  final builder = BytesBuilder(copy: false);
  await for (final chunk in request) {
    builder.add(chunk);
    if (builder.length > most) return null;
  }
  return builder.takeBytes();
}

/// Removes credentials from what is written to the audit log.
String _auditHeaders(HttpRequest request) {
  final headers = <String, List<String>>{};
  request.headers.forEach((key, values) {
    const secret = {"authorization", "x-sb-auth", "cookie"};
    headers[key] = secret.contains(key.toLowerCase()) ? ["[REDACTED]"] : values;
  });
  return json.encode(headers);
}

String _auditBody(Uint8List bytes, Map<String, dynamic> body) {
  if (body.isNotEmpty) {
    final redacted = Map<String, dynamic>.from(body);
    for (final key in const ["auth", "password", "token", "code", "confirmation"]) {
      if (redacted.containsKey(key)) redacted[key] = "[REDACTED]";
    }
    final text = json.encode(redacted);
    return text.length > MAX_AUDITED_BODY
        ? "${text.substring(0, MAX_AUDITED_BODY)}…[truncated]"
        : text;
  }
  if (bytes.isEmpty) return "";
  return "[${bytes.length} bytes, not JSON]";
}

/// Handles one HTTP request end to end. Never throws.
Future<void> handleRequest(
  HttpRequest request,
  ServerState state,
  Auditor auditor,
) async {
  final rayID = UUID.v4();
  final response = request.response;
  response.headers
    ..set("Server", "Switchboard/v${SBProject.BACKEND_VERSION}")
    ..set(
      "Cache-Control",
      "max-age=0, no-store, no-cache, must-revalidate, proxy-revalidate",
    )
    ..set("X-SB-Ray", rayID.toString());
  response.headers.expires = DateTime.fromMillisecondsSinceEpoch(0);

  String requestIP = request.connectionInfo?.remoteAddress.address ?? "0.0.0.0";
  final forwarded = request.headers.value("x-forwarded-for");
  if (forwarded != null) requestIP = forwarded.split(',').first.trim();
  print("> [$requestIP] ${request.method}: ${request.uri.path}");

  try {
    // A token that can't be checked is not the same as a bad one: say so, or the
    // app would sign people out whenever Atlantis is away.
    final token = extractToken(request);
    Identity? auth;
    RequestError? refused;
    if (token != null) {
      try {
        auth = await state.atlantis.identify(token);
      } on BannedException {
        refused = RequestError(ServerErrorCodes.error_account_banned);
      } on AtlantisUnavailable catch (e) {
        print("[WARN] $rayID $e");
        refused = RequestError(
          ServerErrorCodes.error_auth_unavailable,
          status: HttpStatus.serviceUnavailable,
        );
      }
    }
    if (auth != null && !auth.canWrite && request.method != "GET") {
      refused = RequestError(ServerErrorCodes.error_insufficient_privileges);
    }

    final whole = request.uri.path == "/import" && auth != null;
    final bodyBytes = await _readBody(
      request,
      whole && refused == null ? MAX_IMPORT_BYTES : MAX_BODY_BYTES,
    );
    if (bodyBytes == null) {
      response
        ..statusCode = HttpStatus.requestEntityTooLarge
        ..headers.contentType = ContentType.json
        ..write(
          json.encode(
            BasicResponse(
              Success: false,
              Path: request.uri.path,
              Method: request.method,
              ID: rayID,
              Reason: ServerErrorCodes.error_payload_too_large,
            ).encode(),
          ),
        );
      return;
    }

    Map<String, dynamic> body = {};
    if (bodyBytes.isNotEmpty) {
      try {
        body = typeCorrectJsonDecode(utf8.decode(bodyBytes));
      } catch (_) {
        // No body, or not a JSON object.
      }
    }

    try {
      await auditor.log(
        rayID,
        request.uri.path,
        request.method,
        _auditHeaders(request),
        // A whole system has no place in the log.
        whole ? "[${bodyBytes.length} bytes]" : _auditBody(bodyBytes, body),
      );
    } catch (e) {
      print("[WARN] Audit logging failed for $rayID: $e");
    }

    final ctx = RequestContext(
      request: request,
      state: state,
      rayID: rayID,
      bodyBytes: bodyBytes,
      body: body,
      auth: auth,
    );

    final handler = resolveRoute(ctx.path);
    if (handler == null) {
      response
        ..statusCode = HttpStatus.badRequest
        ..headers.contentType = ContentType.text
        ..write("Invalid Request");
      return;
    }

    try {
      if (refused != null) throw refused;
      await handler(ctx);
    } on RequestError catch (e) {
      if (!ctx.replied) ctx.sendError(e.reason, status: e.status);
    }
    if (!ctx.replied) ctx.sendError(ServerErrorCodes.error_internal);
  } catch (e, stack) {
    print("[ERR] $rayID ${request.method} ${request.uri.path}: $e\n$stack");
    try {
      response
        ..statusCode = HttpStatus.internalServerError
        ..headers.contentType = ContentType.json
        ..write(
          json.encode(
            BasicResponse(
              Success: false,
              Path: request.uri.path,
              Method: request.method,
              ID: rayID,
              Reason: ServerErrorCodes.error_internal,
            ).encode(),
          ),
        );
    } catch (_) {
      // Headers already sent; nothing more can be done.
    }
  } finally {
    try {
      await response.close();
    } catch (_) {}
  }
}
