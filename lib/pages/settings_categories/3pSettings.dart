import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/backup.dart';
import 'package:switchboard/dart/codecs/any_format.dart';
import 'package:switchboard/dart/codecs/switchboard_format.dart';
import 'package:switchboard/dart/job.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/file_picker.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/pages/settings_categories/progressDisplayPage.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/payloads.dart';

/// Imports a file from any app that there is a codec for. The person only
/// chooses the file; [ImportFile.decode] finds out what it is.
class ThirdPartyImport extends StatefulWidget {
  /// How the file is chosen. Tests have their own.
  final Future<Uint8List?> Function() open;
  const ThirdPartyImport({super.key, this.open = FileLoader.open});

  @override
  State<StatefulWidget> createState() => _3p();
}

class _3p extends State<ThirdPartyImport> {
  ImportFile? _file;

  /// While something is going on.
  Job? _busy;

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

  Future<void> _choose() async {
    final Uint8List? bytes;
    try {
      bytes = await widget.open();
    } catch (_) {
      if (mounted) showMessage(context, "This file can't be opened.");
      return;
    }
    if (bytes == null || !mounted) return;
    await _run(["Reading the file"], (job) async {
      _file = null;
      _file = await job.step("Reading the file", (step) {
        step.update(
          "${fileSize(bytes!.length)}, finding out which app it is from",
        );
        return Backup.decode(bytes);
      });
      return null;
    });
  }

  Future<void> _import({required bool replace}) async {
    final file = _file!;
    if (replace &&
        !await confirm(
          context,
          title: "Replace everything?",
          text: switch (file) {
            SwitchboardImport() =>
              "All alters, front history, custom fields and folders "
                  "that you have now are deleted, and those in the file take "
                  "their place. Export them first if you may want them back."
                  "\n\nImages and Discord links stay.",
            OtherImport() =>
              "Everything that you have now is deleted, including images and "
                  "Discord links, and what is in the file takes its place. "
                  "Export it first if you may want it back.",
          },
          button: "Replace everything",
        )) {
      return;
    }
    switch (file) {
      case SwitchboardImport(:final data):
        await _run(
          Backup.writeSteps(data),
          (job) => _switchboard(data, replace, job),
        );
      case OtherImport(:final data):
        await _run(
          [if (replace) "Deleting what is there"],
          (job) => _other(OctoconMigrationArguments(data: data), replace, job),
        );
    }
  }

  Future<String?> _switchboard(
    SwitchboardFormat file,
    bool replace,
    Job job,
  ) async {
    final result = await Backup.write(file, job, replace: replace);
    await readBackground();
    _file = null;
    final added = [
      for (final (kind, one) in const [
        ("alters", "alter"),
        ("fronting", "front"),
        ("fields", "custom field"),
        ("folders", "folder"),
        ("friends", "friend to ask again"),
      ])
        if ((result.added[kind] ?? 0) +
                (kind == "folders" ? result.added["tags"] ?? 0 : 0)
            case final n when n > 0) howMany(n, one, kind == "friends" ? "friends to ask again" : null),
    ];
    final text = added.isEmpty
        ? "Everything in this file is there already."
        : "Imported ${added.join(", ")}.";
    return result.badImages == 0
        ? text
        : "$text ${howMany(result.badImages, "image")} couldn't be read.";
  }

  Future<String?> _other(
    OctoconMigrationArguments file,
    bool replace,
    Job job,
  ) async {
    if (replace) {
      final reply = await job.step(
        "Deleting what is there",
        (_) => NetworkInterface.wipeAccount(),
      );
      if (!reply.success) {
        throw Exception("Nothing was imported (${reply.reason}).");
      }
      MemoryState.A.background.value = null;
    }
    await _bio(file.data.user.description ?? "");
    if (!mounted) return null;
    pageChanged();
    await Navigator.pushNamed(context, "/settings/3p/migrate", arguments: file);
    pageChanged();
    _file = null;
    return null;
  }

  /// Takes over what they wrote about their system, if there is nothing here.
  /// Everything else matters more, so this may fail.
  Future<void> _bio(String bio) async {
    if (bio.trim().isEmpty) return;
    try {
      final own = (await NetworkInterface.getUser("")).data;
      if (own == null || own.bio != null) return;
      await NetworkInterface.setBio(
        bio.length > maxBio ? bio.substring(0, maxBio) : bio,
      );
    } catch (e) {
      print("The bio wasn't imported: $e");
    }
  }

  String _name(ImportFile file) => switch (file) {
    SwitchboardImport(:final data) =>
      "Switchboard: ${data.userName}, ${isoDate(data.exported)}",
    OtherImport(:final app) => app,
  };

  String _contents(ImportFile file) => switch (file) {
    SwitchboardImport(:final data) => [
      howMany(data.count("alters"), "alter"),
      howMany(data.count("fronting"), "front"),
      howMany(
        (data.data["fields"] as List)
            .where((f) => f["type"] is int && f["type"] >= 0)
            .length,
        "custom field",
      ),
      howMany(data.count("folders") + data.count("tags"), "folder"),
      if (data.data["groups"] case final List groups)
        howMany(groups.length, "permission group"),
      if (data.data["friends"] case final List friends)
        howMany(friends.length, "friend"),
      howMany(data.embedded.length, "image"),
      if (data.images.length - data.embedded.length case final n when n > 0)
        howMany(n, "link to an image", "links to images"),
    ].join(", "),
    OtherImport(:final data) => [
      howMany(data.alters.length, "alter"),
      howMany(data.fronts.length, "front"),
      howMany(data.user.fields.length, "custom field"),
      howMany(data.tags.length, "folder"),
    ].join(", "),
  };

  String? _warning(ImportFile file) => switch (file) {
    SwitchboardImport(:final data)
        when data.userID != MemoryState.A.currentUser.ID.toString() &&
            (data.images.isEmpty ||
                data.images.length > data.embedded.length) =>
      "This is from another account, and not all of its images are in the "
          "file. Those are only shown for as long as that account keeps them. "
          "To copy them, export again with the avatars and images in the file.",
    SwitchboardImport() => null,
    OtherImport(app: "Octocon") =>
      "Only a full export has the front history. Importing the same file "
          "twice adds everything twice.",
    OtherImport(:final app) =>
      "Imports from $app are experimental, and some things may be missing. "
          "Importing the same file twice adds everything twice.",
  };

  Widget _options(ImportFile file) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Text(_contents(file)),
        if (_warning(file) case final text?) Text(text),
        if (file case OtherImport(
          :final app,
          :final lostAvatars,
        ) when app == "Octocon" || lostAvatars > 0)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Icon(
                Icons.warning_amber,
                color: Theme.of(context).colorScheme.error,
              ),
              Expanded(
                child: Text(
                  "Avatars from Octocon can't be imported, as the server they "
                  "were on is permanently offline."
                  "${lostAvatars == 0 ? "" : " ${howMany(lostAvatars, "alter")} will have none until you upload one."}",
                ),
              ),
            ],
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: () => _import(replace: false),
              icon: const Icon(Icons.add),
              label: Text(
                file is SwitchboardImport
                    ? "Add what's missing"
                    : "Add to my system",
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => _import(replace: true),
              icon: const Icon(Icons.restore),
              label: const Text("Replace everything"),
            ),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final busy = _busy;
    final file = _file;
    return PopScope(
      canPop: busy == null,
      child: SimplePage(
        title: "Import",
        children: [
          if (busy != null)
            Working(busy)
          else
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ListTile(
                    leading: const Icon(Icons.file_open),
                    title: Text(file == null ? "Choose a file" : _name(file)),
                    subtitle: Text(
                      file == null
                          ? "An export from Switchboard, Octocon, PluralKit "
                                "or Ourcana. You see what is in it before "
                                "anything changes."
                          : "Tap to choose another file",
                    ),
                    onTap: _choose,
                  ),
                  if (file != null) _options(file),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
