import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/backup.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/dart/job.dart';
import 'package:switchboard/file_picker.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';

/// Everything of one's system as a file, and all images as ZIP files.
class ExportPage extends StatefulWidget {
  /// How a file is saved. Tests have their own.
  final SaveFile save;

  const ExportPage({super.key, this.save = FileLoader.save});

  @override
  State<StatefulWidget> createState() => _ExportPageState();
}

class _ExportPageState extends State<ExportPage> {
  /// What there is, once that is known.
  Map<ImageCollection, List<CdnImage>>? _images;
  String? _imagesError;

  /// Whose images go into the file. The others are only links in it.
  final _embed = <ImageCollection>{};

  /// While something is going on.
  Job? _busy;

  @override
  void initState() {
    super.initState();
    _countImages();
  }

  bool get _tooLarge =>
      Backup.sizeOf([for (final c in _embed) ...?_images?[c]]) >
      Backup.mostImageBytes;

  Future<void> _countImages() async {
    try {
      _images = {
        for (final c in ImageCollection.values) c: await Images.list(c),
      };
      _imagesError = null;
    } catch (e) {
      _imagesError = explain(e);
    }
    if (mounted) setState(() {});
  }

  /// Shows what [work] answers, or what went wrong.
  Future<void> _run(
    List<String> plan,
    Future<String?> Function(Job job) work,
  ) async {
    if (_busy != null) return;
    final job = Job(plan);
    setState(() => _busy = job);
    String? message;
    try {
      message = await work(job);
    } catch (e) {
      message = e is FormatException ? e.message : explain(e);
    }
    job.dispose();
    if (!mounted) return;
    setState(() => _busy = null);
    if (message != null) showMessage(context, message);
  }

  Future<void> _export(ExportKind kind) {
    final embed = {
      for (final c in ImageCollection.values)
        if (_embed.contains(c)) c,
    };
    return _run([...Backup.readSteps(embed), "Writing the file", "Saving"], (
      job,
    ) async {
      final (data, missing) = await Backup.read(job, embed: embed);
      final bytes = await job.step("Writing the file", (step) async {
        step.update(kind == ExportKind.nbt ? "Compressed NBT" : "JSON");
        final bytes = await Backup.encode(data, kind);
        step.update(fileSize(bytes.length));
        return bytes;
      });
      final name = "switchboard-${isoDate(data.exported)}.${kind.extension}";
      final saved = await job.step("Saving", (step) {
        step.update("Choose where to keep it");
        return widget.save(name, bytes, kind.mimeType);
      });
      if (!saved) return null;
      return missing == 0
          ? "Exported, ${fileSize(bytes.length)}."
          : "Exported, but ${howMany(missing, "image")} couldn't be found.";
    });
  }

  Future<void> _saveImages(ImageCollection collection) =>
      _run(Backup.zipSteps(collection), (job) async {
        final result = await Backup.saveImages(
          collection,
          job,
          save: widget.save,
        );
        if (result == null) return null;
        if (result.images == 0) {
          return result.missing == 0
              ? "You have no ${collection.name} yet."
              : "None of your ${collection.name} could be found.";
        }
        final text =
            "Saved ${Backup.describe(collection, result.images)}"
            "${result.files == 1 ? "" : " in ${result.files} files"}";
        return result.missing == 0
            ? "$text."
            : "$text, but ${result.missing} couldn't be found.";
      });

  /// `3 avatars, 1.2 MB`, or why that isn't known.
  String _count(ImageCollection c) {
    final images = _images?[c];
    if (images == null) return _imagesError ?? "Counting them…";
    return "${Backup.describe(c, images.length)}, "
        "${fileSize(Backup.sizeOf(images))}";
  }

  Widget _embedSwitch(ImageCollection c) => Toggle(
    secondary: Icon(
      c == ImageCollection.avatars ? Icons.account_circle : Icons.photo_library,
    ),
    title: Text("Put ${c.name} into the file"),
    subtitle: Text(
      _embed.contains(c) ? _count(c) : "Off: the file has links to them",
    ),
    value: _embed.contains(c),
    onChanged: (v) => setState(() => v ? _embed.add(c) : _embed.remove(c)),
  );

  List<Widget> get _options => [
    Section(
      title: "A copy of everything",
      children: [
        const ListTile(
          leading: Icon(Icons.inventory_2),
          title: Text("Everything in one file"),
          subtitle: Text(
            "Alters, front history, fields and folders. Anybody who has "
            "the file can read it.",
          ),
        ),
        for (final c in ImageCollection.values) _embedSwitch(c),
        if (_tooLarge)
          ListTile(
            leading: const Icon(Icons.warning_amber),
            title: const Text("That is too much for one file"),
            subtitle: Text(
              "It can have ${fileSize(Backup.mostImageBytes)} of images. Save "
              "them as ZIP files instead.",
            ),
          ),
        ListTile(
          leading: const Icon(Icons.data_object),
          title: const Text("Export as JSON"),
          subtitle: const Text("Readable, and for use with other programs"),
          trailing: const Icon(Icons.download),
          enabled: !_tooLarge,
          onTap: () => _export(ExportKind.json),
        ),
        ListTile(
          leading: const Icon(Icons.compress),
          title: const Text("Export for Switchboard"),
          subtitle: const Text("Compressed NBT: the same in much less space"),
          trailing: const Icon(Icons.download),
          enabled: !_tooLarge,
          onTap: () => _export(ExportKind.nbt),
        ),
      ],
    ),
    Section(
      title: "Only the pictures",
      children: [
        for (final c in ImageCollection.values)
          ListTile(
            leading: const Icon(Icons.folder_zip),
            title: Text("Save all ${c.name} as ZIP"),
            subtitle: Text(_count(c)),
            trailing: const Icon(Icons.download),
            onTap: () => _saveImages(c),
          ),
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final busy = _busy;
    return PopScope(
      canPop: busy == null,
      child: SimplePage(
        title: "Export",
        children: busy != null ? [Working(busy)] : _options,
      ),
    );
  }
}
