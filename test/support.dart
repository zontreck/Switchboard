import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:switchboard/dart/atlantis.dart';

/// One request that the app made.
typedef Call = ({String method, Uri uri, dynamic body, String? token});

/// Answers requests in place of a server, and notes them.
class FakeServer implements HttpClientAdapter {
  final calls = <Call>[];

  /// The status and body to answer with: bytes, or what becomes JSON.
  (int, Object) Function(Call call) answer;

  FakeServer(this.answer);

  /// Answers as a Switchboard server did, with the system in
  /// `fixtures/system.json`. Every change is accepted, and changes nothing.
  factory FakeServer.system() {
    final js =
        json.decode(File("test/fixtures/system.json").readAsStringSync())
            as Map<String, dynamic>;
    return FakeServer((c) {
      var path = c.uri.hasQuery ? "${c.uri.path}?${c.uri.query}" : c.uri.path;
      if (path.startsWith("/alters?skip=0&")) path = "/alters";
      return (
        200,
        (c.method == "GET" ? js[path] : null) ??
            {
              "success": true,
              "path": path,
              "type": c.method,
              "id": "11111111-1111-4111-8111-111111111111",
              "reason": "",
            },
      );
    });
  }

  Dio get dio => Dio()..httpClientAdapter = this;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final call = (
      method: options.method,
      uri: options.uri,
      body: options.data,
      token: options.headers["Authorization"] as String?,
    );
    calls.add(call);
    final (status, body) = answer(call);
    if (body is Uint8List) return ResponseBody.fromBytes(body, status);
    return ResponseBody.fromString(
      json.encode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class MemoryStore implements SessionStore {
  String? token;
  MemoryStore([this.token]);

  @override
  Future<String?> read() async => token;

  @override
  Future<void> write(String? refreshToken) async => token = refreshToken;
}
