import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/file_picker.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/theme.dart';

/// Lets somebody choose one of their images, or upload one. Null if they
/// didn't.
Future<CdnImage?> pickImage(BuildContext context) => Navigator.push<CdnImage>(
  context,
  MaterialPageRoute(builder: (_) => const ImagesPage(picking: true)),
);

class ImagesPage extends StatefulWidget {
  final bool picking;
  const ImagesPage({super.key, this.picking = false});

  @override
  State<StatefulWidget> createState() => _ImagesState();
}

class _ImagesState extends State<ImagesPage> {
  List<CdnImage>? _images;

  /// What the names of images are used for.
  Map<String, List<String>> _uses = {};
  String? _error;
  bool _uploading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final images = await Images.list();
      final reply = await NetworkInterface.requestAltersList(null);
      final uses = <String, List<String>>{};
      for (final alter in reply.alters) {
        final text = [
          for (final f in alter.fields)
            if (f.data["data"] is String) f.data["data"],
        ].join("\n");
        for (final image in images) {
          final where = [
            if (alter.avatarUrl.contains(image.name)) "avatar",
            if (alter.bannerUrl.contains(image.name)) "banner",
            if (text.contains(image.name)) "text",
          ];
          if (where.isNotEmpty) {
            (uses[image.name] ??= []).add(
              "${alter.name} (${where.join(", ")})",
            );
          }
        }
      }
      _images = images;
      _uses = uses;
      _error = null;
    } catch (e) {
      _error = explain(e);
    }
    if (mounted) setState(() {});
  }

  Future<void> _upload() async {
    final bytes = await FileLoader.getFile(
      context: context,
      allowedExtensions: Images.extensions,
      photos: true,
      camera: false,
    );
    if (bytes == null || !mounted) return;
    setState(() => _uploading = true);
    try {
      final image = await Images.upload(bytes);
      if (!mounted) return;
      if (widget.picking) {
        Navigator.pop(context, image);
        return;
      }
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
    if (mounted) setState(() => _uploading = false);
  }

  Future<void> _delete(CdnImage image) async {
    final uses = _uses[image.name] ?? [];
    if (!await confirm(
      context,
      title: "Delete this image?",
      text: uses.isEmpty
          ? "It can't be brought back."
          : "It can't be brought back, and is used by:\n\n${uses.join("\n")}",
      button: "Delete",
    )) {
      return;
    }
    try {
      await Images.delete(image.name);
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
    await _load();
  }

  Future<void> _show(CdnImage image) async {
    if (widget.picking) {
      Navigator.pop(context, image);
      return;
    }
    final uses = _uses[image.name] ?? [];
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 16,
              children: [
                Image.network(image.url, errorBuilder: _broken),
                Text(
                  "${(image.size / 1024).ceil()} KB · "
                  "${uses.isEmpty ? "Not used by any alter" : uses.join(", ")}",
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialog);
              _delete(image);
            },
            child: const Text("Delete"),
          ),
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: image.url));
              if (dialog.mounted) Navigator.pop(dialog);
              if (mounted) showMessage(context, "Link copied");
            },
            child: const Text("Copy link"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text("Close"),
          ),
        ],
      ),
    );
  }

  static Widget _broken(BuildContext _, Object _, StackTrace? _) =>
      const Center(child: Icon(Icons.broken_image));

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.picking ? "Choose an image" : "Images"),
      actions: [
        IconButton(
          tooltip: "Refresh",
          onPressed: _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _uploading ? null : _upload,
      icon: _uploading
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.upload),
      label: Text(_uploading ? "Uploading…" : "Upload"),
    ),
    body: _body(),
  );

  Widget _body() {
    if (_error != null) {
      return Notice(
        icon: Icons.cloud_off,
        text: _error!,
        button: "Try again",
        onPressed: _load,
      );
    }
    final images = _images;
    if (images == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (images.isEmpty) {
      return const Notice(
        icon: Icons.photo_library_outlined,
        text:
            "No images yet. Upload some to use as avatars, banners and in "
            "descriptions.\nAnyone with the link to an image can see it.",
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 180,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
      ),
      itemCount: images.length,
      itemBuilder: (context, i) => Material(
        color: Colors.white10,
        borderRadius: BorderRadius.circular(RADIUS),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _show(images[i]),
          child: Ink.image(
            image: ResizeImage(
              NetworkImage(images[i].url),
              width: 360,
              policy: ResizeImagePolicy.fit,
            ),
            fit: BoxFit.cover,
            onImageError: (_, _) {},
          ),
        ),
      ),
    );
  }
}
