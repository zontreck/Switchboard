import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/file_picker.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';

/// Lets somebody choose one of their images of a collection, or upload one.
/// Null if they didn't.
Future<CdnImage?> pickImage(BuildContext context, ImageCollection collection) =>
    Navigator.push<CdnImage>(
      context,
      MaterialPageRoute(builder: (_) => ImagesPage(picking: collection)),
    );

/// Says that there is no room for more images, and what to do about it.
Future<void> showImageLimit(
  BuildContext context,
  ImageLimitException problem,
) async {
  if (await confirm(
        context,
        title: "No room for more images",
        text: "$problem",
        button: "Support Us",
      ) &&
      context.mounted) {
    await Navigator.pushNamed(context, "/support");
  }
}

class ImagesPage extends StatefulWidget {
  /// The collection to choose one of. Null shows all of them.
  final ImageCollection? picking;
  const ImagesPage({super.key, this.picking});

  @override
  State<StatefulWidget> createState() => _ImagesState();
}

class _ImagesState extends State<ImagesPage> {
  late ImageCollection _collection = widget.picking ?? ImageCollection.avatars;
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
    final collection = _collection;
    try {
      final images = await Images.list(collection);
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
            if (alter.background?.image.contains(image.name) ?? false)
              "background",
            if (text.contains(image.name)) "text",
          ];
          if (where.isNotEmpty) {
            (uses[image.name] ??= []).add(
              "${alter.name} (${where.join(", ")})",
            );
          }
        }
      }
      final bio = (await NetworkInterface.getUser("")).data?.bio ?? "";
      final behind = MemoryState.A.background.value?.image ?? "";
      for (final image in images) {
        if (behind.contains(image.name)) {
          (uses[image.name] ??= []).add("The background of the app");
        }
        if (bio.contains(image.name)) {
          (uses[image.name] ??= []).add("Your bio");
        }
      }
      // They may look at the other ones by now.
      if (collection != _collection) return;
      _images = images;
      _uses = uses;
      _error = null;
    } catch (e) {
      if (collection != _collection) return;
      _error = explain(e);
    }
    if (mounted) setState(() {});
  }

  void _switchTo(ImageCollection collection) {
    setState(() {
      _collection = collection;
      _images = null;
      _error = null;
    });
    _load();
  }

  Future<void> _upload() async {
    final collection = _collection;
    final bytes = await FileLoader.getFile(
      allowedExtensions: Images.extensions,
      photos: true,
    );
    if (bytes == null || !mounted) return;
    setState(() => _uploading = true);
    try {
      final image = await Images.upload(collection, bytes);
      if (!mounted) return;
      if (widget.picking != null) {
        Navigator.pop(context, image);
        return;
      }
      await _load();
    } on ImageLimitException catch (e) {
      if (mounted) await showImageLimit(context, e);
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
      await Images.delete(image);
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
    await _load();
  }

  Future<void> _show(CdnImage image) async {
    if (widget.picking != null) {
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
      title: Text(switch (widget.picking) {
        null => "Images",
        ImageCollection.avatars => "Choose an avatar",
        ImageCollection.images => "Choose an image",
      }),
      actions: [
        if ((_images, Images.limit) case (final images?, final limit?))
          Tooltip(
            message: "The subscriptions under Support Us raise this limit",
            child: Text(
              "${Images.thousands(images.length)} of "
              "${Images.thousands(limit)}",
            ),
          ),
        IconButton(
          tooltip: "Refresh",
          onPressed: _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    floatingActionButton: FloatingButton(
      tooltip: "To your ${_collection.name}",
      onPressed: _uploading ? null : _upload,
      icon: _uploading
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.upload),
      label: _uploading ? "Uploading…" : "Upload",
    ),
    body: BesideCamera(
      child: widget.picking != null
          ? _body()
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Chooser<ImageCollection>(
                    choices: [
                      for (final c in ImageCollection.values)
                        Choice(c, c.title),
                    ],
                    chosen: _collection,
                    // What is uploaded goes to the one that is shown.
                    onChanged: _uploading ? null : _switchTo,
                  ),
                ),
                Expanded(child: _body()),
              ],
            ),
    ),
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
      return Notice(
        icon: Icons.photo_library_outlined,
        text:
            "${_collection == ImageCollection.avatars ? "No avatars yet. Upload some for your alters." : "No images yet. Upload some to use as banners and in descriptions."}"
            "\nAnyone with the link to an image can see it.",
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
