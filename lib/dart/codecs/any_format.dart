import 'dart:convert';
import 'dart:typed_data';

import 'package:switchboard/dart/codecs/octocon_format.dart';
import 'package:switchboard/dart/codecs/ourcana_format.dart';
import 'package:switchboard/dart/codecs/pluralkit_format.dart';
import 'package:switchboard/dart/codecs/switchboard_format.dart';
import 'package:switchboardd/funcs.dart';

/// A file to import, whatever app it is from.
sealed class ImportFile {
  const ImportFile();

  /// Tries one codec after another, Switchboard's own first. Throws a
  /// [FormatException] that can be shown to people if none of them can read it.
  static Future<ImportFile> decode(Uint8List bytes) async {
    try {
      return SwitchboardImport(SwitchboardFormat.decode(bytes));
    } on UnknownFormat catch (_) {
      // From another app. If it is from Switchboard but damaged, it stops here,
      // or one of the others could take it for its own.
    }
    try {
      return _other("Octocon", OctoconData.fromJson(utf8.decode(bytes)));
    } catch (_) {}
    try {
      final data = Ourcana.decode(bytes);
      return _other("Ourcana", Ourcana.convertToOctocon(data));
    } catch (_) {}
    try {
      final data = await PluralKit.decode(
        typeCorrectJsonDecode(utf8.decode(bytes)),
      );
      return _other("PluralKit", PluralKit.convertToOctocon(data));
    } catch (_) {}
    throw const FormatException(
      "This file can't be read. It has to be an export from Switchboard, "
      "Octocon, PluralKit or Ourcana.",
    );
  }

  /// Some codecs also accept what isn't theirs, and then find nothing in it.
  static ImportFile _other(String app, OctoconData data) => data.alters.isEmpty
      ? throw const FormatException()
      : OtherImport(app, data);
}

class SwitchboardImport extends ImportFile {
  final SwitchboardFormat data;
  const SwitchboardImport(this.data);
}

/// All others are converted to what Octocon has.
class OtherImport extends ImportFile {
  final String app;
  final OctoconData data;
  const OtherImport(this.app, this.data);
}
