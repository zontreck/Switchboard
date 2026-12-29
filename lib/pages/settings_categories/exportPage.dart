import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/backup.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/file_picker.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/theme.dart';

/// Everything of one's system as a file.
class ExportPage extends StatefulWidget {
  /// How the file is saved. Tests have their own.
  final Future<bool> Function(String name, Uint8List bytes, String type) save;

  const ExportPage({super.key, this.save = FileLoader.save});

  @override
  State<StatefulWidget> createState() => _ExportPageState();
}

class _ExportPageState extends State<ExportPage> {
  List<CdnImage>? _images;
  String? _imagesError;
  bool _withImages = true;

  /// While something is going on: what, and how far along it is.
  (String, double?)? _busy;

  @override
  void initState() {
    super.initState();
    _countImages();
  }

  int get _imageBytes => _images?.fold(0, (sum, i) => sum! + i.size) ?? 0;
  bool get _tooLarge => _imageBytes > Backup.mostImageBytes;

  Future<void> _countImages() async {
    try {
      _images = await Backup.allImages();
      _imagesError = null;
    } catch (e) {
      _imagesError = explain(e);
    }
    if (mounted) setState(() {});
  }

  void _progress(String text, [double? done]) {
    if (mounted) setState(() => _busy = (text, done));
  }

  Future<void> _run(Future<String?> Function() job) async {
    if (_busy != null) return;
    String? message;
    try {
      message = await job();
    } catch (e) {
      message = e is FormatException ? e.message : explain(e);
    }
    if (!mounted) return;
    setState(() => _busy = null);
    if (message != null) showMessage(context, message);
  }

  Future<void> _export(ExportKind kind) => _run(() async {
    var images = const <CdnImage>[];
    if (_withImages) {
      _progress("Looking for your images");
      images = _images = await Backup.allImages();
      if (_tooLarge) {
        return "Your images are too large for one file. Export without them.";
      }
    }
    final (data, missing) = await Backup.read(images, _progress);
    _progress("Writing the file");
    final bytes = await Backup.encode(data, kind);
    final name = "switchboard-${isoDate(data.exported)}.${kind.extension}";
    if (!await widget.save(name, bytes, kind.mimeType)) return null;
    return missing == 0
        ? "Exported, ${fileSize(bytes.length)}."
        : "Exported, but ${howMany(missing, "image")} couldn't be found.";
  });

  String get _imagesText {
    if (_images == null) return _imagesError ?? "Counting them…";
    final text =
        "${howMany(_images!.length, "image")}, ${fileSize(_imageBytes)} in all.";
    if (_tooLarge) {
      return "$text That is too much for one file, which can hold "
          "${fileSize(Backup.mostImageBytes)}.";
    }
    return _withImages
        ? text
        : "$text Without them, the file only says where they are.";
  }

  @override
  Widget build(BuildContext context) {
    final busy = _busy;
    return PopScope(
      canPop: busy == null,
      child: SimplePage(
        title: "Export",
        children: busy != null
            ? [Working(busy)]
            : [
                Section(
                  title: "A copy of everything",
                  children: [
                    const ListTile(
                      leading: Icon(Icons.inventory_2),
                      title: Text("Everything in one file"),
                      subtitle: Text(
                        "Alters, front history, fields, folders and tags. "
                        "Anybody who has the file can read it.",
                      ),
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.photo_library),
                      title: const Text("With images"),
                      subtitle: Text(_imagesText),
                      value: _withImages && !_tooLarge,
                      onChanged: _tooLarge
                          ? null
                          : (v) => setState(() => _withImages = v),
                    ),
                    ListTile(
                      leading: const Icon(Icons.data_object),
                      title: const Text("Export as JSON"),
                      subtitle: const Text(
                        "Readable, and for use with other programs",
                      ),
                      trailing: const Icon(Icons.download),
                      onTap: () => _export(ExportKind.json),
                    ),
                    ListTile(
                      leading: const Icon(Icons.compress),
                      title: const Text("Export for Switchboard"),
                      subtitle: const Text(
                        "Compressed NBT: the same in much less space, except for "
                        "images",
                      ),
                      trailing: const Icon(Icons.download),
                      onTap: () => _export(ExportKind.nbt),
                    ),
                  ],
                ),
              ],
      ),
    );
  }
}
