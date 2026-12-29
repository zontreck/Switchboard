import 'dart:convert';
import 'dart:typed_data';

import 'package:libac_dart/utils/uuid/UUID.dart';

/// Helpers for reading values out of `mysql_dart` result rows.
///
/// Rows from parameterised queries come back over the binary protocol (typed
/// values), while rows from parameter-less queries come back as text. These
/// helpers accept either form so callers don't need to care.

int dbInt(dynamic value, [int fallback = 0]) {
  if (value == null) return fallback;
  if (value is int) return value;
  if (value is BigInt) return value.toInt();
  if (value is num) return value.toInt();
  return int.tryParse(value.toString()) ?? fallback;
}

String dbString(dynamic value, [String fallback = ""]) {
  if (value == null) return fallback;
  if (value is String) return value;
  if (value is List<int>) return utf8.decode(value, allowMalformed: true);
  return value.toString();
}

String? dbStringOrNull(dynamic value) {
  if (value == null) return null;
  return dbString(value);
}

bool dbBool(dynamic value) {
  if (value == null) return false;
  if (value is bool) return value;
  return dbInt(value) != 0;
}

Uint8List dbBytes(dynamic value) {
  if (value == null) return Uint8List(0);
  if (value is Uint8List) return value;
  if (value is List<int>) return Uint8List.fromList(value);
  if (value is String) return Uint8List.fromList(latin1.encode(value));
  return Uint8List(0);
}

UUID dbUUID(dynamic value) {
  final str = dbString(value);
  if (str.isEmpty || !UUID.validate(str)) return UUID.ZERO;
  return UUID.parse(str);
}

/// Returns true when [value] is a well formed UUID string.
bool isUUID(dynamic value) => value is String && UUID.validate(value);
