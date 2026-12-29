import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:switchboard/globalHelpers.dart';

class FileLoader {
  /// Opens the appropriate file browser, then returns the contents of a selected file, or null if the user cancelled selection.
  static Future<Uint8List?> getFile({
    BuildContext? context,
    required List<String> allowedExtensions,
    required bool photos,
    required bool camera,
  }) async {
    bool perm = await checkStoragePermissions(camera: camera, photos: photos);
    if (!perm) {
      if (context != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "Storage permissions are denied currently. Please grant them before you can proceed.",
            ),
          ),
        );
      }
      return null;
    }

    FileType selType = FileType.custom;
    List<String>? exts = allowedExtensions;
    if (Capabilities.requiresMedia) {
      if (photos || camera) {
        selType = FileType.image;
        exts = null;
      }
    }

    final file = await FilePicker.pickFile(
      allowedExtensions: exts,
      type: selType,
    );
    return file?.readAsBytes();
  }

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
