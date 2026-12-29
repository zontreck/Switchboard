import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/backup.dart';
import 'package:switchboard/dart/codecs/any_format.dart';
import 'package:switchboard/dart/codecs/switchboard_format.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/file_picker.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/pages/settings_categories/progressDisplayPage.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/theme.dart';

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

  /// While something is going on: what, and how far along it is.
  (String, double?)? _busy;

  void _progress(String text, [double? done]) {
    if (mounted) setState(() => _busy = (text, done));
  }

  /// Shows what [job] answers, or what went wrong.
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

  Future<void> _choose() => _run(() async {
    final bytes = await widget.open();
    if (bytes == null) return null;
    _progress("Reading the file");
    _file = null;
    _file = await Backup.decode(bytes);
    return null;
  });

  Future<void> _import({required bool replace}) async {
    final file = _file!;
    if (replace &&
        !await confirm(
          context,
          title: "Replace everything?",
          text: switch (file) {
            SwitchboardImport() =>
              "All alters, front history, custom fields, folders and tags "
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
    await _run(
      () => switch (file) {
        SwitchboardImport(:final data) => _switchboard(data, replace),
        OtherImport(:final data) => _other(
          OctoconMigrationArguments(data: data),
          replace,
        ),
      },
    );
  }

  Future<String?> _switchboard(SwitchboardFormat file, bool replace) async {
    final result = await Backup.write(
      file,
      replace: replace,
      progress: _progress,
    );
    _file = null;
    final added = [
      for (final (kind, one) in const [
        ("alters", "alter"),
        ("fronting", "front"),
        ("fields", "custom field"),
        ("folders", "folder"),
        ("tags", "tag"),
      ])
        if (result.added[kind] case final n? when n > 0) howMany(n, one),
    ];
    final text = added.isEmpty
        ? "Everything in this file is there already."
        : "Imported ${added.join(", ")}.";
    return result.badImages == 0
        ? text
        : "$text ${howMany(result.badImages, "image")} couldn't be read.";
  }

  Future<String?> _other(OctoconMigrationArguments file, bool replace) async {
    if (replace) {
      _progress("Deleting what is there");
      final reply = await NetworkInterface.wipeAccount();
      if (!reply.success) {
        throw Exception("Nothing was imported (${reply.reason}).");
      }
    }
    if (!mounted) return null;
    pageChanged();
    await Navigator.pushNamed(context, "/settings/3p/migrate", arguments: file);
    pageChanged();
    _file = null;
    return null;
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
      howMany(data.count("folders"), "folder"),
      howMany(data.count("tags"), "tag"),
      howMany(data.images.length, "image"),
    ].join(", "),
    OtherImport(:final data) => [
      howMany(data.alters.length, "alter"),
      howMany(data.fronts.length, "front"),
      howMany(data.user.fields.length, "custom field"),
      howMany(data.tags.length, "tag"),
    ].join(", "),
  };

  String? _warning(ImportFile file) => switch (file) {
    SwitchboardImport(:final data)
        when data.images.isEmpty &&
            data.userID != MemoryState.A.currentUser.ID.toString() =>
      "This is from another account, and its images aren't in the file. They "
          "are only shown for as long as that account keeps them.",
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
