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
}
