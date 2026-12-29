import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libacflutter/utils/colorHelpers.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/images.dart';
import 'package:switchboard/pages/organize.dart';
import 'package:switchboard/pages/profile.dart';
import 'package:switchboard/session.dart';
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
  String? _error;
  bool _preview = false;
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
  }

  @override
  void dispose() {
    _name.dispose();
    _proxyName.dispose();
    _proxies.dispose();
    super.dispose();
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
      _groups.length != _groupsBefore.length ||
      !_groups.containsAll(_groupsBefore);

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
      for (final g in [...organization.folders, ...organization.tags]) {
        if (_groups.contains(g.id) != _groupsBefore.contains(g.id)) {
          await setInGroup(g, _alter.id.toString(), _groups.contains(g.id));
        }
      }
      if (mounted) {
        setState(() {
          _before = _state();
          _groupsBefore = {..._groups};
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
        final url = await askText(
          context,
          title: "Web address of the image",
          button: "Copy it",
        );
        if (url == null || url.isEmpty) return;
        final String? name;
        try {
          name = await NetworkInterface.migrateImage(collection, url);
        } on ImageLimitException catch (e) {
          if (mounted) await showImageLimit(context, e);
          return;
        }
        if (!mounted) return;
        if (name == null) {
          showMessage(context, "There is no image that can be used there.");
        } else {
          setState(() => set(name!));
        }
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
          });
          // After this frame, when leaving is allowed.
          WidgetsBinding.instance.addPostFrameCallback((_) => navigator.pop());
        }
      },
      child: SimplePage(
        title: _preview ? "Preview" : "Edit",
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
            ..._form(system),
        ],
      ),
    );
  }

  List<Widget> _form(SystemData system) {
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
      const SizedBox(height: 24),
      TextField(
        controller: _name,
        decoration: const InputDecoration(labelText: "Name"),
        // Whether leaving needs a question depends on it.
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 24),
      for (final field in [
        ...system.fields,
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
      const SizedBox(height: 8),
      Section(
        title: "Folders and tags",
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final g in [
                  for (final (f, _) in all.tree()) f,
                  ...all.tags,
                ])
                  if (_groups.contains(g.id))
                    InputChip(
                      avatar: Icon(
                        groupIcon(g),
                        size: 18,
                        color: groupColor(g),
                      ),
                      label: Text(g.name),
                      deleteButtonTooltipMessage: "Remove",
                      onDeleted: () => setState(() => _groups.remove(g.id)),
                    ),
                if (all.folders.isEmpty && all.tags.isEmpty)
                  const Text(
                    "You have none yet. Make some under Folders and tags.",
                  )
                else
                  ActionChip(
                    avatar: const Icon(Icons.add, size: 18),
                    label: const Text("Add"),
                    tooltip: "Add folders and tags",
                    onPressed: () => chooseGroups(
                      context,
                      all,
                      _groups,
                      () => setState(() {}),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      Section(
        title: "Discord proxying",
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              spacing: 16,
              children: [
                TextField(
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
  Boolean(4);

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
    } else {
      return BooleanFieldStorage();
    }
  }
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
    return type.init();
  }

  void _write() {
    widget.alter.addOrUpdateField(
      ServerFieldData(id: widget.field.fieldID, data: _store.toJson()),
    );
    setState(() {});
    widget.onChanged();
  }

  Future<void> _insertImage(TextEditingController controller) async {
    final image = await pickImage(context, ImageCollection.images);
    if (image == null || !mounted) return;
    final text = controller.text;
    final at = controller.selection.isValid
        ? controller.selection
        : TextSelection.collapsed(offset: text.length);
    final markdown = "![](${image.url})";
    controller.value = TextEditingValue(
      text: text.replaceRange(at.start, at.end, markdown),
      selection: TextSelection.collapsed(offset: at.start + markdown.length),
    );
    _write();
  }

  Future<void> _pickColor(ColorFieldStorage store) async {
    var color = store.data.a == 0 ? Colors.deepPurple : store.data;
    final done = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(widget.field.fieldName),
        content: SingleChildScrollView(
          child: ColorPicker(
            pickerColor: color,
            hexInputBar: true,
            onColorChanged: (c) => color = c,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text("Cancel"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text("Choose"),
          ),
        ],
      ),
    );
    if (done != true) return;
    store.data = color;
    _write();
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
        return TextField(
          controller: store.controller,
          minLines: long ? 5 : 1,
          maxLines: long ? null : 1,
          keyboardType: long ? TextInputType.multiline : null,
          decoration: InputDecoration(
            labelText: name,
            alignLabelWithHint: true,
            helperText: long ? "Can have Markdown and images" : null,
            suffixIcon: long
                ? IconButton(
                    tooltip: "Insert an image",
                    onPressed: () => _insertImage(store.controller),
                    icon: const Icon(Icons.add_photo_alternate),
                  )
                : null,
          ),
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
              store.data.a == 0
                  ? "None chosen"
                  : "#${colorToHex(store.data).toUpperCase()}",
            ),
            onTap: () => _pickColor(store),
          ),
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
          child: SwitchListTile(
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
