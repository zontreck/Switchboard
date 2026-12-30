import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libacflutter/utils/colorHelpers.dart';
import 'package:switchboard/dart/friends.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/background.dart';
import 'package:switchboard/pages/color_list.dart';
import 'package:switchboard/pages/images.dart';
import 'package:switchboardd/background.dart';
import 'package:switchboard/pages/navigation.dart';
import 'package:switchboard/pages/organize.dart';
import 'package:switchboard/pages/permissions.dart';
import 'package:switchboard/pages/profile.dart';
import 'package:switchboard/pages/progress_bar.dart';
import 'package:switchboard/pages/seal_field.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/funcs.dart';
import 'package:switchboardd/payloads.dart';

class EditAlterArguments {
  final Alter instance;

  /// Leaves the editor after saving. Without it, that goes back to where it was
  /// opened. The page answers with true if it saved, and false if it deleted.
  final void Function(BuildContext editor, Alter saved)? onSaved;
  const EditAlterArguments({required this.instance, this.onSaved});
}

/// The parts of the page to edit an alter.
enum _Part {
  bio("Bio", Icons.person),
  fields("Custom fields", Icons.list_alt),
  folders("Folders", Icons.folder);

  const _Part(this.label, this.icon);
  final String label;
  final IconData icon;
}

class EditAlterPage extends StatefulWidget {
  const EditAlterPage({super.key});

  @override
  State<StatefulWidget> createState() => _EditAlterState();
}

class _EditAlterState extends State<EditAlterPage> {
  /// A copy, so that nothing shows elsewhere before it is saved.
  late Alter _alter;
  late String _before;
  bool _ready = false;

  final _name = TextEditingController();
  final _proxyName = TextEditingController();
  final _proxies = TextEditingController();

  SystemData? _system;
  Set<String> _groups = {};
  Set<String> _groupsBefore = {};

  /// The permission groups that there are, and those that they are in. Without
  /// them, everything else can still be edited.
  List<AccessGroup>? _access;
  String? _accessError;
  Set<String> _shownIn = {};
  Set<String> _shownInBefore = {};
  String? _error;
  bool _preview = false;
  _Part _part = _Part.bio;

  /// Folders that are collapsed in the tree.
  final _collapsed = <String>{};
  bool _saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    final args =
        ModalRoute.of(context)!.settings.arguments! as EditAlterArguments;
    _alter = Alter.decode(
      typeCorrectJsonDecode(json.encode(args.instance.encode())),
    );
    _name.text = _alter.name;
    _proxyName.text = _alter.proxyName;
    _proxies.text = _alter.proxies.join("\n");
    _before = _state();
    _load();
    _loadAccess();
  }

  @override
  void dispose() {
    _name.dispose();
    _proxyName.dispose();
    _proxies.dispose();
    super.dispose();
  }

  /// Goes to where fields or folders are made, and shows them after that.
  Future<void> _manage(String route) async {
    await Navigator.pushNamed(context, route);
    if (!mounted) return;
    try {
      final system = await SystemData.load();
      if (mounted) setState(() => _system = system);
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
  }

  Future<void> _load() async {
    try {
      final system = await SystemData.load();
      _groups = {
        for (final g in system.organization.containing(_alter.id.toString()))
          g.id,
      };
      _groupsBefore = {..._groups};
      _system = system;
      _error = null;
    } catch (e) {
      _error = explain(e);
    }
    if (mounted) setState(() {});
  }

  Future<void> _loadAccess() async {
    try {
      final access = await NetworkInterface.getAccessGroups();
      final id = _alter.id.toString();
      _shownIn = {
        for (final g in access)
          if (g.shows(id)) g.id,
      };
      _shownInBefore = {..._shownIn};
      _access = access;
      _accessError = null;
    } catch (e) {
      _accessError = explain(e);
    }
    if (mounted) setState(() {});
  }

  Future<void> _saveAccess() async {
    if (_same(_shownIn, _shownInBefore)) return;
    final id = _alter.id.toString();
    // As they are now, as they may have been changed elsewhere.
    for (final g in await NetworkInterface.getAccessGroups()) {
      final inside = _shownIn.contains(g.id);
      if (inside == _shownInBefore.contains(g.id) || inside == g.shows(id)) {
        continue;
      }
      await NetworkInterface.changeAccessGroup(g.id, {
        "alters": {id: g.putting(id, inside)},
      });
    }
  }

  static bool _same(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  /// Takes over what was typed. The proxies are one for each line.
  void _collect() {
    _alter.name = _name.text.trim();
    _alter.proxyName = _proxyName.text.trim();
    _alter.proxies = [
      for (final line in _proxies.text.split("\n"))
        if (line.trim().isNotEmpty) line.trim(),
    ];
  }

  String _state() {
    _collect();
    return json.encode(_alter.encode());
  }

  bool get _changed =>
      _state() != _before ||
      !_same(_groups, _groupsBefore) ||
      !_same(_shownIn, _shownInBefore);

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    _collect();
    if (_alter.name.isEmpty) {
      showMessage(context, "An alter needs a name.");
      return;
    }
    setState(() => _saving = true);
    try {
      final reply = await NetworkInterface.updateAlter(_alter);
      if (!reply.success) {
        throw Exception(
          reply.reason == ServerErrorCodes.error_payload_too_large
              ? "Not saved, as this is too long. An alter can have about a million characters in all."
              : "Not saved (${reply.reason}).",
        );
      }
      final organization = await NetworkInterface.getOrganization();
      for (final g in organization.folders) {
        if (_groups.contains(g.id) != _groupsBefore.contains(g.id)) {
          await setInGroup(g, _alter.id.toString(), _groups.contains(g.id));
        }
      }
      await _saveAccess();
      if (mounted) {
        setState(() {
          _before = _state();
          _groupsBefore = {..._groups};
          _shownInBefore = {..._shownIn};
        });
        final args =
            ModalRoute.of(context)!.settings.arguments! as EditAlterArguments;
        args.onSaved == null
            ? Navigator.pop(context, true)
            : args.onSaved!(context, _alter);
      }
    } catch (e) {
      if (mounted) {
        showMessage(context, explain(e));
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _delete() async {
    if (!await confirm(
      context,
      title: "Delete ${_alter.name}?",
      text:
          "This also deletes when they fronted. It can't be undone. Their "
          "images stay until you delete them.",
      button: "Delete",
    )) {
      return;
    }
    try {
      final reply = await NetworkInterface.deleteAlter(_alter.id.toString());
      if (!reply.success) throw Exception("Not deleted (${reply.reason}).");
      if (mounted) {
        setState(() {
          _before = _state();
          _groups = {..._groupsBefore};
          _shownIn = {..._shownInBefore};
        });
        Navigator.pop(context, false);
      }
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
  }

  /// [current] is what is set now, and [set] takes what refers to another image.
  Future<void> _imageMenu(
    ImageCollection collection,
    String title,
    String? current,
    void Function(String image) set,
  ) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            for (final (id, icon, text) in [
              ("pick", Icons.photo_library, "Choose or upload an image"),
              ("url", Icons.link, "Copy one from a web address"),
              if (current != null) ("copy", Icons.copy, "Copy its link"),
              if (current != null) ("clear", Icons.hide_image, "Remove"),
            ])
              ListTile(
                leading: Icon(icon),
                title: Text(text),
                onTap: () => Navigator.pop(sheet, id),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case "pick":
        final image = await pickImage(context, collection);
        if (image != null) setState(() => set(image.reference));
      case "url":
        final name = await imageFromWeb(context, collection);
        if (name != null && mounted) setState(() => set(name));
      case "copy":
        await Clipboard.setData(ClipboardData(text: current!));
        if (mounted) showMessage(context, "Link copied");
      case "clear":
        setState(() => set(""));
    }
  }

  @override
  Widget build(BuildContext context) {
    final system = _system;
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (popped, _) async {
        if (popped) return;
        final navigator = Navigator.of(context);
        if (await confirm(
          context,
          title: "Leave without saving?",
          text: "Your changes to ${_alter.name} are lost.",
          button: "Leave",
        )) {
          setState(() {
            _before = _state();
            _groups = {..._groupsBefore};
            _shownIn = {..._shownInBefore};
          });
          // After this frame, when leaving is allowed.
          WidgetsBinding.instance.addPostFrameCallback((_) => navigator.pop());
        }
      },
      child: SimplePage(
        title: _preview ? "Preview" : "Edit",
        background: _alter.shownBackground,
        part: _preview ? "preview" : _part,
        slivers: [
          if (_part == _Part.folders && !_preview && system != null)
            FolderChecks(
              organization: system.organization,
              chosen: _groups,
              collapsed: _collapsed,
              onChanged: () => setState(() {}),
            ),
        ],
        bar: _preview || system == null
            ? null
            : BottomBar(
                items: [for (final p in _Part.values) (p.label, p.icon)],
                selected: _part.index,
                onTap: (i) {
                  FocusManager.instance.primaryFocus?.unfocus();
                  setState(() => _part = _Part.values[i]);
                },
              ),
        actions: [
          IconButton(
            tooltip: _preview ? "Back to editing" : "Preview",
            onPressed: () => setState(() {
              _collect();
              _preview = !_preview;
            }),
            icon: Icon(_preview ? Icons.edit : Icons.visibility),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: _saving || system == null ? null : _save,
              child: Text(_saving ? "Saving…" : "Save"),
            ),
          ),
        ],
        children: [
          if (_error != null)
            Notice(
              icon: Icons.cloud_off,
              text: _error!,
              button: "Try again",
              onPressed: _load,
            )
          else if (system == null)
            const Center(child: CircularProgressIndicator())
          else if (_preview)
            AlterProfile(alter: _alter, system: system, groups: _groups)
          else
            ...switch (_part) {
              _Part.bio => _bio(system),
              _Part.fields => _customFields(system),
              _Part.folders => _folders(system),
            },
        ],
      ),
    );
  }

  /// The permission groups that they are in.
  Widget _accessSection() {
    final access = _access;
    return Section(
      title: "Permission groups",
      children: [
        if (_accessError != null)
          ListTile(
            leading: const Icon(Icons.cloud_off),
            title: Text(_accessError!),
            subtitle: const Text("Tap to try again"),
            onTap: _loadAccess,
          )
        else if (access == null)
          const ListTile(title: Text("Loading…"))
        else ...[
          ListTile(
            title: Text(
              _shownIn.isEmpty
                  ? "Nobody else can see this alter."
                  : "People with one of these can see this alter. What they "
                        "see is set in the group.",
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final g in access)
                  if (_shownIn.contains(g.id))
                    Tag(
                      g.name,
                      icon: accessIcon(g),
                      onRemoved: () => setState(() => _shownIn.remove(g.id)),
                    ),
                Tag(
                  "Add",
                  icon: Icons.add,
                  tooltip: "Add permission groups",
                  onTap: () => chooseAccess(
                    context,
                    access,
                    _shownIn,
                    () => setState(() {}),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  /// The ones that everybody has, or only those that somebody made.
  List<Widget> _fields(SystemData system, {required bool custom}) => [
    for (final field in [
      for (final f in system.fields)
        if (f.fieldType.value() >= 0 == custom &&
            // Only for employees.
            (f.fieldType != ServerFieldType.Seal || Atlantis.A.isEmployee))
          f,
    ]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)))
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: AlterFieldData(
          key: ValueKey(field.fieldID.toString()),
          field: field,
          alter: _alter,
          onChanged: () => setState(() {}),
        ),
      ),
  ];

  List<Widget> _customFields(SystemData system) {
    final fields = _fields(system, custom: true);
    return [
      if (fields.isEmpty)
        Notice(
          icon: Icons.list_alt,
          text: "You have no custom fields yet.",
          button: "Add some",
          onPressed: () => _manage("/settings/account/fields"),
        )
      else ...[
        ...fields,
        Align(
          child: TextButton.icon(
            onPressed: () => _manage("/settings/account/fields"),
            icon: const Icon(Icons.edit_note),
            label: const Text("Add or arrange fields"),
          ),
        ),
      ],
    ];
  }

  List<Widget> _folders(SystemData system) {
    final all = system.organization;
    if (all.folders.isEmpty) {
      return [
        Notice(
          icon: Icons.folder,
          text: "You have no folders yet.",
          button: "Make one",
          onPressed: () => _manage("/organize"),
        ),
      ];
    }
    return [
      Align(
        child: TextButton.icon(
          onPressed: () => _manage("/organize"),
          icon: const Icon(Icons.edit_note),
          label: const Text("Make or change folders"),
        ),
      ),
      const SizedBox(height: 8),
    ];
  }

  List<Widget> _bio(SystemData system) {
    final all = system.organization;
    return [
      ProfileHeader(
        avatar: _alter.avatarAddress,
        banner: _alter.bannerAddress,
        onAvatar: () => _imageMenu(
          ImageCollection.avatars,
          "Avatar",
          _alter.avatarAddress,
          (v) => _alter.avatarUrl = v,
        ),
        onBanner: () => _imageMenu(
          ImageCollection.images,
          "Banner",
          _alter.bannerAddress,
          (v) => _alter.bannerUrl = v,
        ),
      ),
      const SizedBox(height: 16),
      Panel(
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: const Icon(Icons.wallpaper),
          title: const Text("Background"),
          subtitle: Text(switch (_alter.background?.type) {
            null => "The one of the app",
            BackgroundType.color => "A color",
            BackgroundType.gradient => "A gradient",
            BackgroundType.image => "An image",
          }),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => BackgroundPage(
                title: "Background",
                initial: _alter.background,
                none: "As the app",
                usual: appBackground,
                hint:
                    "Behind the page of ${_name.text}. Others see it too, if a "
                    "permission group allows it.",
                button: "Use it",
                onDone: (chosen) async =>
                    setState(() => _alter.background = chosen),
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: 24),
      WrappingField(
        controller: _name,
        decoration: const InputDecoration(labelText: "Name"),
        // Whether leaving needs a question depends on it.
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 24),
      ..._fields(system, custom: false),
      const SizedBox(height: 8),
      _accessSection(),
      Section(
        title: "Discord proxying",
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              spacing: 16,
              children: [
                WrappingField(
                  controller: _proxyName,
                  decoration: InputDecoration(
                    labelText: "Name on Discord",
                    hintText: _name.text,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                TextField(
                  controller: _proxies,
                  minLines: 2,
                  maxLines: null,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: "Proxy tags, one for each line",
                    hintText: "A: text",
                    helperText:
                        "Write “text” where the message goes, as in “A: text” "
                        "or “[text]”",
                    helperMaxLines: 2,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ],
            ),
          ),
        ],
      ),
      Section(
        title: "More",
        children: [
          Toggle(
            secondary: const Icon(Icons.numbers),
            title: const Text("In the alter count that others see"),
            subtitle: all.leavesOut(_groups)
                ? const Text("A folder that they are in keeps them out")
                : null,
            value: _alter.flags & ALTER_NOT_COUNTED == 0,
            onChanged: (v) => setState(
              () => _alter.flags = v
                  ? _alter.flags & ~ALTER_NOT_COUNTED
                  : _alter.flags | ALTER_NOT_COUNTED,
            ),
          ),
          ListTile(
            leading: const Icon(Icons.fingerprint),
            title: const Text("Alter ID"),
            subtitle: Text(_alter.id.toString()),
            trailing: const Icon(Icons.copy, size: 18),
            onTap: () async {
              await Clipboard.setData(
                ClipboardData(text: _alter.id.toString()),
              );
              if (mounted) showMessage(context, "Copied");
            },
          ),
          ListTile(
            leading: Icon(
              Icons.delete,
              color: Theme.of(context).colorScheme.error,
            ),
            title: const Text("Delete"),
            onTap: _delete,
          ),
        ],
      ),
    ];
  }
}

/// Asks for the web address of an image, and copies it to the CDN. Null if there
/// is none in the end, which the person was told about.
Future<String?> imageFromWeb(
  BuildContext context,
  ImageCollection collection,
) async {
  final url = await askText(
    context,
    title: "Web address of the image",
    button: "Copy it",
  );
  if (url == null || url.isEmpty) return null;
  try {
    final name = await NetworkInterface.migrateImage(collection, url);
    if (name == null && context.mounted) {
      showMessage(context, "There is no image that can be used there.");
    }
    return name;
  } on ImageLimitException catch (e) {
    if (context.mounted) await showImageLimit(context, e);
    return null;
  }
}

/// Asks for one line of text. Null if the person changed their mind.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String button,
}) {
  final controller = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        autocorrect: false,
        onSubmitted: (v) => Navigator.pop(dialog, v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text("Cancel"),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, controller.text.trim()),
          child: Text(button),
        ),
      ],
    ),
  );
}

abstract class FieldStorage {
  Map<String, dynamic> toJson() {
    return {"type": dataType.id};
  }

  static FieldStorage fromJson(Map<String, dynamic> js) {
    FieldStorageType type = FieldStorageType.valueOf(js['type']);
    var store = type.init();
    store.decode(js);

    return store;
  }

  void decode(Map<String, dynamic> js);

  FieldStorageType get dataType;
}

enum FieldStorageType {
  Text(0),
  Color(1),
  Date(2),
  Number(3),
  Boolean(4),
  ColorList(5),
  ProgressBar(6),
  Seal(7);

  const FieldStorageType(int id) : _id = id;

  final int _id;

  int get id => _id;
  static FieldStorageType valueOf(int id) {
    return values.where((x) => x.id == id).firstOrNull ?? FieldStorageType.Text;
  }

  FieldStorage init() {
    if (this == Text) {
      return TextFieldStorage();
    } else if (this == Color) {
      return ColorFieldStorage();
    } else if (this == Date) {
      return DateFieldStorage();
    } else if (this == Number) {
      return NumberFieldStorage();
    } else if (this == ColorList) {
      return ColorListFieldStorage();
    } else if (this == ProgressBar) {
      return ProgressFieldStorage();
    } else if (this == Seal) {
      return SealFieldStorage();
    } else {
      return BooleanFieldStorage();
    }
  }
}

/// For text that is one line, but may be too long to be shown as one. It wraps
/// and the box grows, while Enter doesn't start a new line.
class WrappingField extends StatelessWidget {
  final TextEditingController controller;
  final InputDecoration decoration;
  final ValueChanged<String> onChanged;
  const WrappingField({
    super.key,
    required this.controller,
    required this.decoration,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    maxLines: null,
    keyboardType: TextInputType.text,
    textInputAction: TextInputAction.done,
    inputFormatters: [
      // Pasted text can have some.
      FilteringTextInputFormatter.deny(
        RegExp(r"[\r\n]+"),
        replacementString: " ",
      ),
    ],
    decoration: decoration,
    onChanged: onChanged,
  );
}

class TextFieldStorage extends FieldStorage {
  String _data = "";
  TextEditingController controller = TextEditingController();
  String get data => controller.text;

  @override
  FieldStorageType get dataType => FieldStorageType.Text;

  @override
  Map<String, dynamic> toJson() {
    var m = super.toJson();
    _data = controller.text;
    m.addAll({"data": _data});

    return m;
  }

  @override
  void decode(Map<String, dynamic> js) {
    _data = "${js['data'] ?? ""}";
    controller.text = _data;
  }
}

class BooleanFieldStorage extends FieldStorage {
  bool data = false;

  @override
  FieldStorageType get dataType => FieldStorageType.Boolean;

  @override
  Map<String, dynamic> toJson() {
    var m = super.toJson();
    m.addAll({"data": data});

    return m;
  }

  @override
  void decode(Map<String, dynamic> js) {
    data = js['data'];
  }
}

class DateFieldStorage extends FieldStorage {
  int date = 0;
  TextEditingController controller = TextEditingController();
  String get data => controller.text;
  String get formattedDate => _getFormatted();

  String _getFormatted() {
    List<String> parts = controller.text.split('/');

    String formatted =
        "${parts[2]}-${parts[0].padLeft(2, '0')}-${parts[1].padLeft(2, '0')}";

    return formatted;
  }

  @override
  FieldStorageType get dataType => FieldStorageType.Date;

  @override
  void decode(Map<String, dynamic> js) {
    date = js['data'];

    DateTime dt = TimeUtils.parseTimestamp(date);
    controller.text = "${dt.month}/${dt.day}/${dt.year}";
  }

  @override
  Map<String, dynamic> toJson() {
    var m = super.toJson();
    String formatted = formattedDate;

    DateTime dt = DateTime.parse(formatted);
    int ret = (dt.millisecondsSinceEpoch / 1000).round();
    date = ret;

    m.addAll({"data": date});

    return m;
  }
}

class NumberFieldStorage extends FieldStorage {
  TextEditingController controller = TextEditingController();
  String get text => controller.text;
  int get data => int.tryParse(text) ?? 0;

  @override
  FieldStorageType get dataType => FieldStorageType.Number;

  @override
  void decode(Map<String, dynamic> js) {
    controller.text = "${js['data'] ?? 0}";
  }

  @override
  Map<String, dynamic> toJson() {
    var m = super.toJson();
    m.addAll({"data": data});

    return m;
  }
}

class ColorFieldStorage extends FieldStorage {
  Color data = Color.fromARGB(0, 0, 0, 0);

  @override
  FieldStorageType get dataType => FieldStorageType.Color;

  @override
  Map<String, dynamic> toJson() {
    var m = super.toJson();
    m.addAll({"data": Color2List(data)});

    return m;
  }

  @override
  void decode(Map<String, dynamic> js) {
    data = ColorFromList(js['data']);
  }
}

class ColorListFieldStorage extends FieldStorage {
  ColorList data = ColorList();

  @override
  FieldStorageType get dataType => FieldStorageType.ColorList;

  @override
  Map<String, dynamic> toJson() => {...super.toJson(), ...data.toJson()};

  @override
  void decode(Map<String, dynamic> js) => data = ColorList.read(js);
}

class ProgressFieldStorage extends FieldStorage {
  Progress data = Progress();

  @override
  FieldStorageType get dataType => FieldStorageType.ProgressBar;

  @override
  Map<String, dynamic> toJson() => {...super.toJson(), "data": data.toJson()};

  @override
  void decode(Map<String, dynamic> js) => data = Progress.read(js['data']);
}

class SealFieldStorage extends FieldStorage {
  SealLook data = SealLook();

  @override
  FieldStorageType get dataType => FieldStorageType.Seal;

  @override
  Map<String, dynamic> toJson() => {...super.toJson(), "data": data.toJson()};

  @override
  void decode(Map<String, dynamic> js) => data = SealLook.read(js['data']);
}

/// For a long text, with Markdown and images.
class MarkdownField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final VoidCallback onChanged;

  /// Null if nothing is wrong.
  final String? error;
  final String? counter;
  final String? helper;
  const MarkdownField({
    super.key,
    required this.label,
    required this.controller,
    required this.onChanged,
    this.error,
    this.counter,
    this.helper,
  });

  Future<void> _insertImage(BuildContext context) async {
    final image = await pickImage(context, ImageCollection.images);
    if (image == null || !context.mounted) return;
    final text = controller.text;
    final at = controller.selection.isValid
        ? controller.selection
        : TextSelection.collapsed(offset: text.length);
    final markdown = "![](${image.url})";
    controller.value = TextEditingValue(
      text: text.replaceRange(at.start, at.end, markdown),
      selection: TextSelection.collapsed(offset: at.start + markdown.length),
    );
    onChanged();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    minLines: 5,
    maxLines: null,
    keyboardType: TextInputType.multiline,
    decoration: InputDecoration(
      labelText: label,
      alignLabelWithHint: true,
      helperText: helper,
      errorText: error,
      counterText: counter,
      suffixIcon: IconButton(
        tooltip: "Insert an image",
        onPressed: () => _insertImage(context),
        icon: const Icon(Icons.add_photo_alternate),
      ),
    ),
    onChanged: (_) => onChanged(),
  );
}

/// Edits what [alter] has in [field], right in [alter].
class AlterFieldData extends StatefulWidget {
  final ServerField field;
  final Alter alter;
  final void Function() onChanged;

  const AlterFieldData({
    super.key,
    required this.field,
    required this.alter,
    required this.onChanged,
  });

  @override
  State<StatefulWidget> createState() => _AlterFieldState();
}

class _AlterFieldState extends State<AlterFieldData> {
  late final FieldStorage _store = _read();

  FieldStorage _read() {
    final type = switch (widget.field.fieldType) {
      ServerFieldType.Color ||
      ServerFieldType.ColorSys => FieldStorageType.Color,
      ServerFieldType.ColorList => FieldStorageType.ColorList,
      ServerFieldType.ProgressBar => FieldStorageType.ProgressBar,
      ServerFieldType.Seal => FieldStorageType.Seal,
      ServerFieldType.Date => FieldStorageType.Date,
      ServerFieldType.Number => FieldStorageType.Number,
      ServerFieldType.Boolean => FieldStorageType.Boolean,
      _ => FieldStorageType.Text,
    };
    final data = widget.alter.getDataByFieldID(widget.field.fieldID).data;
    // What is there may be of another type, if that of the field was changed.
    if (data["type"] == type.id && data["data"] != null) {
      return FieldStorage.fromJson(data);
    }
    if (type == FieldStorageType.ColorList &&
        data["type"] == FieldStorageType.Color.id) {
      return ColorListFieldStorage()..decode(data);
    }
    return type.init();
  }

  void _write() {
    widget.alter.addOrUpdateField(
      ServerFieldData(id: widget.field.fieldID, data: _store.toJson()),
    );
    setState(() {});
    widget.onChanged();
  }

  Future<void> _pickDate(DateFieldStorage store) async {
    final date = await showDatePicker(
      context: context,
      initialDate: store.controller.text.isEmpty
          ? DateTime.now()
          : DateTime.tryParse(store.formattedDate),
      firstDate: DateTime(1),
      lastDate: DateTime(2500),
    );
    if (date == null) return;
    store.controller.text = "${date.month}/${date.day}/${date.year}";
    _write();
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.field.fieldName;
    switch (_store) {
      case final TextFieldStorage store:
        final long =
            widget.field.fieldType == ServerFieldType.Markdown ||
            widget.field.fieldType == ServerFieldType.Description;
        return long
            ? MarkdownField(
                label: name,
                controller: store.controller,
                onChanged: _write,
              )
            : WrappingField(
                controller: store.controller,
                decoration: InputDecoration(labelText: name),
                onChanged: (_) => _write(),
              );
      case final NumberFieldStorage store:
        return TextField(
          controller: store.controller,
          keyboardType: const TextInputType.numberWithOptions(signed: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'^-?\d{0,15}')),
          ],
          decoration: InputDecoration(labelText: name),
          onChanged: (_) => _write(),
        );
      case final ColorFieldStorage store:
        return Panel(
          padding: EdgeInsets.zero,
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: store.data.a == 0 ? Colors.white12 : store.data,
            ),
            title: Text(name),
            subtitle: Text(
              store.data.a == 0 ? "None chosen" : colorCode(store.data),
            ),
            onTap: () async {
              final picked = await pickColor(context, name, store.data);
              if (picked == null || !mounted) return;
              store.data = picked;
              _write();
            },
          ),
        );
      case final ProgressFieldStorage store:
        return ProgressField(
          label: name,
          progress: store.data,
          onChanged: _write,
        );
      case final SealFieldStorage store:
        return SealField(look: store.data, onChanged: _write);
      case final ColorListFieldStorage store:
        return ColorListField(
          label: name,
          colors: store.data,
          onChanged: _write,
        );
      case final DateFieldStorage store:
        return Panel(
          padding: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(Icons.event),
            title: Text(name),
            subtitle: Text(
              store.controller.text.isEmpty
                  ? "None chosen"
                  : store.controller.text,
            ),
            onTap: () => _pickDate(store),
          ),
        );
      case final BooleanFieldStorage store:
        return Panel(
          padding: EdgeInsets.zero,
          child: Toggle(
            title: Text(name),
            value: store.data,
            onChanged: (v) {
              store.data = v;
              _write();
            },
          ),
        );
      default:
        return const SizedBox();
    }
  }
}
