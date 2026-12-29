import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:switchboard/globalHelpers.dart';

class FileLoader {
  /// Lets somebody choose a file with one of [allowedExtensions]. Null if they
  /// cancelled. [photos] opens the photo library instead, where there is one.
  ///
  /// The system's own dialog gives access to what is chosen, so no permission is
  /// needed, for photos neither.
  static Future<Uint8List?> getFile({
    required List<String> allowedExtensions,
    bool photos = false,
  }) async {
    final library = photos && Capabilities.requiresMedia;
    final file = await FilePicker.pickFile(
      allowedExtensions: library ? null : allowedExtensions,
      type: library ? FileType.image : FileType.custom,
    );
    return file?.readAsBytes();
  }

  /// Lets somebody choose a font file. On Android any file can be chosen, as it
  /// often doesn't know what a font is and would not let people tap it.
  static Future<Uint8List?> font() => Capabilities.android
      ? open()
      : getFile(allowedExtensions: ["ttf", "otf"]);

  /// Lets somebody choose any file, whatever it is called. The system's own
  /// dialog gives access to it, so no permission is needed. Null if they
  /// cancelled.
  static Future<Uint8List?> open() async {
    final file = await FilePicker.pickFile();
    return file?.readAsBytes();
  }

  /// Lets somebody choose where to keep a file. In a browser, it goes to the
  /// downloads. Answers with whether it was saved.
  static Future<bool> save(
    String name,
    Uint8List bytes,
    String mimeType,
  ) async =>
      await FilePicker.saveFile(
        fileName: name,
        bytes: bytes,
        mimeType: mimeType,
      ) !=
      null;
}
