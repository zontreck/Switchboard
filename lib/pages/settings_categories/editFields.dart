import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/payloads.dart';

/// How a type of field is called, and what it is for.
({IconData icon, String name, String text}) describeField(
  ServerFieldType type,
) => switch (type) {
  ServerFieldType.PlainText => (
    icon: Icons.short_text,
    name: "Short text",
    text: "One line, such as a role or a nickname",
  ),
  ServerFieldType.Markdown => (
    icon: Icons.notes,
    name: "Long text",
    text: "Several lines, with formatting and images",
  ),
  ServerFieldType.Color => (
    icon: Icons.palette,
    name: "Color",
    text: "A color to pick",
  ),
  ServerFieldType.ColorList => (
    icon: Icons.color_lens,
    name: "List of colors",
    text: "Several colors in a row, such as those of a flag",
  ),
  ServerFieldType.ProgressBar => (
    icon: Icons.linear_scale,
    name: "Progress bar",
    text: "How far something is, with a look for each alter",
  ),
  ServerFieldType.Seal => (
    icon: Icons.auto_awesome,
    name: ServerFieldType.sealName,
    text: "Only for employees. Without a title, with a size for each alter",
  ),
  ServerFieldType.Date => (
    icon: Icons.event,
    name: "Date",
    text: "A day, such as a birthday",
  ),
  ServerFieldType.Number => (
    icon: Icons.numbers,
    name: "Number",
    text: "A whole number, such as an age",
  ),
  ServerFieldType.Boolean => (
    icon: Icons.toggle_on,
    name: "Yes or no",
    text: "A switch",
  ),
  ServerFieldType.Description => (
    icon: Icons.notes,
    name: "Long text",
    text: "Several lines, with formatting and images",
  ),
  ServerFieldType.ColorSys => (
    icon: Icons.palette,
    name: "Color",
    text: "Also colors the alter in lists",
  ),
  ServerFieldType.Pronouns => (
    icon: Icons.short_text,
    name: "Short text",
    text: "Also shown below the name",
  ),
  ServerFieldType.Unknown => (
    icon: Icons.help_outline,
    name: "Unknown",
    text: "Made by a newer version of Switchboard",
  ),
};

/// Every alter has these fields. They can't be deleted.
bool _builtIn(ServerField field) => field.fieldType.value() < 0;

/// Whether what alters have in a field still fits after changing its type.
bool _fits(ServerFieldType from, ServerFieldType to) {
  const text = {ServerFieldType.PlainText, ServerFieldType.Markdown};
  return from == to ||
      text.contains(from) && text.contains(to) ||
      // It becomes the first of the list.
      from == ServerFieldType.Color && to == ServerFieldType.ColorList;
}

void _check(S2CLazyResponse reply) {
  if (!reply.success) throw Exception("Not saved (${reply.reason}).");
}

/// What can be filled in for each alter, and in what order.
class EditFieldsPage extends StatefulWidget {
  const EditFieldsPage({super.key});

  @override
  State<StatefulWidget> createState() => _EditFieldsState();
}

class _EditFieldsState extends State<EditFieldsPage> {
  List<ServerField>? _fields;
  String? _error;

  /// Orders are saved one after another, or an older one could win.
  Future<void> _saving = Future.value();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      _fields = [...(await NetworkInterface.getDataFields()).data]
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      _error = null;
    } catch (e) {
      _error = explain(e);
    }
    if (mounted) setState(() {});
  }

  void _move(int from, int to) {
    final fields = _fields!;
    if (from == to) return;
    setState(() => fields.insert(to, fields.removeAt(from)));
    final order = [...fields];
    _saving = _saving.then((_) async {
      try {
        for (final (i, field) in order.indexed) {
          if (field.sortOrder == i) continue;
          _check(
            await NetworkInterface.updateField(
              ServerField(
                fieldID: field.fieldID,
                fieldName: field.fieldName,
                fieldType: field.fieldType,
                sortOrder: i,
              ),
            ),
          );
          field.sortOrder = i;
        }
      } catch (e) {
        if (mounted) showMessage(context, explain(e));
        await _load();
      }
    });
  }

  Future<void> _edit([ServerField? field]) async {
    await _saving;
    if (!mounted) return;
    final orders = [-1, for (final f in _fields!) f.sortOrder];
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => EditFieldPage(
          field: field,
          order: orders.reduce((a, b) => a > b ? a : b) + 1,
          canHaveSeal:
              Atlantis.A.isEmployee &&
              !_fields!.any((f) => f.fieldType == ServerFieldType.Seal),
        ),
      ),
    );
    if (changed == true) await _load();
  }

  Widget _tile(ServerField field, int i) {
    final type = describeField(field.fieldType);
    return Padding(
      key: ValueKey(field.fieldID.toString()),
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Panel(
        padding: const EdgeInsets.symmetric(vertical: 4),
        // Side by side: only one listener at a time can start a drag.
        child: Row(
          children: [
            Expanded(
              child: ReorderableDelayedDragStartListener(
                index: i,
                child: ListTile(
                  leading: Icon(type.icon),
                  title: Text(
                    field.fieldName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    _builtIn(field) ? "${type.name} · Built in" : type.name,
                  ),
                  onTap: () => _edit(field),
                ),
              ),
            ),
            ReorderableDragStartListener(
              index: i,
              child: const MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Icon(Icons.drag_handle, semanticLabel: "Drag to move"),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fields = _fields;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Scaffold(
      appBar: AppBar(title: const Text("Fields")),
      floatingActionButton: fields == null || _error != null
          ? null
          : FloatingButton(
              onPressed: _edit,
              icon: const Icon(Icons.add),
              label: "New field",
            ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: _error != null
                ? Notice(
                    icon: Icons.cloud_off,
                    text: _error!,
                    button: "Try again",
                    onPressed: _load,
                  )
                : fields == null
                ? const Center(child: CircularProgressIndicator())
                : ReorderableListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                    buildDefaultDragHandles: false,
                    header: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                      child: Text(
                        "What you can fill in for each alter, in the order "
                        "their profile shows it. Tap a field to change it, or "
                        "drag it to move it.",
                        style: TextStyle(color: muted),
                      ),
                    ),
                    // The list would put a square card behind it.
                    proxyDecorator: (child, _, animation) => ScaleTransition(
                      scale: animation.drive(Tween(begin: 1, end: 1.03)),
                      child: Material(
                        type: MaterialType.transparency,
                        child: child,
                      ),
                    ),
                    itemCount: fields.length,
                    onReorderItem: _move,
                    itemBuilder: (_, i) => _tile(fields[i], i),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Makes a field, or changes [field]. Answers true if something was saved.
class EditFieldPage extends StatefulWidget {
  final ServerField? field;

  /// Where a new one goes.
  final int order;

  /// Whether a new one can be the Seal of Astara, of which there is only one.
  final bool canHaveSeal;
  const EditFieldPage({
    super.key,
    this.field,
    this.order = 999,
    this.canHaveSeal = false,
  });

  @override
  State<StatefulWidget> createState() => _EditFieldState();
}

class _EditFieldState extends State<EditFieldPage> {
  static const _types = [
    ServerFieldType.PlainText,
    ServerFieldType.Markdown,
    ServerFieldType.Number,
    ServerFieldType.Date,
    ServerFieldType.Color,
    ServerFieldType.ColorList,
    ServerFieldType.ProgressBar,
    ServerFieldType.Boolean,
  ];

  late final _name = TextEditingController(text: widget.field?.fieldName);
  late ServerFieldType _type =
      widget.field?.fieldType ?? ServerFieldType.PlainText;
  bool _busy = false;

  /// Saved or given up, so leaving needs no question.
  bool _done = false;

  bool get _isSeal => _type == ServerFieldType.Seal;

  bool get _changed =>
      _name.text.trim() != (widget.field?.fieldName ?? "") ||
      widget.field != null && _type != widget.field!.fieldType;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _leave([bool? result]) {
    final navigator = Navigator.of(context);
    setState(() => _done = true);
    // After this frame, when leaving is allowed.
    WidgetsBinding.instance.addPostFrameCallback((_) => navigator.pop(result));
  }

  Future<void> _do(Future<S2CLazyResponse> Function() action) async {
    setState(() => _busy = true);
    try {
      _check(await action());
      if (mounted) _leave(true);
    } catch (e) {
      if (!mounted) return;
      showMessage(context, explain(e));
      setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final name = _isSeal ? ServerFieldType.sealName : _name.text.trim();
    if (name.isEmpty) return showMessage(context, "A field needs a name.");
    final field = widget.field;
    if (field != null &&
        !_fits(field.fieldType, _type) &&
        !await confirm(
          context,
          title: "Change the type?",
          text:
              "What your alters have in “${field.fieldName}” now doesn't fit "
              "in ${describeField(_type).name.toLowerCase()}, so it would "
              "have to be filled in again.",
          button: "Change",
        )) {
      return;
    }
    await _do(
      () => field == null
          ? NetworkInterface.newField(name, type: _type, order: widget.order)
          : NetworkInterface.updateField(
              ServerField(
                fieldID: field.fieldID,
                fieldName: name,
                fieldType: _type,
                sortOrder: field.sortOrder,
              ),
            ),
    );
  }

  Future<void> _delete() async {
    final field = widget.field!;
    if (await confirm(
      context,
      title: "Delete “${field.fieldName}”?",
      text: "What your alters have in it is lost too. This can't be undone.",
      button: "Delete",
    )) {
      await _do(() => NetworkInterface.deleteField(field.fieldID.toString()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final field = widget.field;
    final builtIn = field != null && _builtIn(field);
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: _done || !_changed,
      onPopInvokedWithResult: (popped, _) async {
        if (popped) return;
        if (await confirm(
              context,
              title: "Leave without saving?",
              text: "Your changes to this field are lost.",
              button: "Leave",
            ) &&
            mounted) {
          _leave();
        }
      },
      child: SimplePage(
        title: field == null ? "New field" : "Edit field",
        actions: [
          // An existing seal has nothing to save here.
          if (field == null || !_isSeal)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                onPressed: _busy ? null : _save,
                child: Text(
                  _busy
                      ? "Saving…"
                      : field == null
                      ? "Add"
                      : "Save",
                ),
              ),
            ),
        ],
        children: [
          if (!_isSeal)
            TextField(
              controller: _name,
              autofocus: field == null,
              textCapitalization: TextCapitalization.sentences,
              inputFormatters: [LengthLimitingTextInputFormatter(255)],
              decoration: const InputDecoration(
                labelText: "Name",
                hintText: "Such as Role, Birthday or Likes",
              ),
              // Whether leaving needs a question depends on it.
              onChanged: (_) => setState(() {}),
            ),
          if (!_isSeal) const SizedBox(height: 24),
          if (builtIn || field != null && _isSeal)
            Section(
              title: "Type",
              children: [
                ListTile(
                  leading: Icon(describeField(_type).icon),
                  title: Text(describeField(_type).name),
                  subtitle: Text(describeField(_type).text),
                ),
                if (builtIn)
                  const ListTile(
                    leading: Icon(Icons.lock),
                    title: Text("Built in"),
                    subtitle: Text(
                      "Switchboard needs this field. You can rename and move it, "
                      "but not delete it or change its type.",
                    ),
                  ),
              ],
            )
          else
            Section(
              title: "Type",
              children: [
                for (final type in [
                  ..._types,
                  if (widget.canHaveSeal && field == null) ServerFieldType.Seal,
                ])
                  ListTile(
                    leading: Icon(describeField(type).icon),
                    title: Text(describeField(type).name),
                    subtitle: Text(describeField(type).text),
                    selected: type == _type,
                    selectedTileColor: scheme.primary.withValues(alpha: .18),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    trailing: type == _type ? const Icon(Icons.check) : null,
                    onTap: () => setState(() => _type = type),
                  ),
              ],
            ),
          if (field != null && !builtIn && !_fits(field.fieldType, _type))
            Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: Panel(
                child: ListTile(
                  leading: Icon(Icons.warning_amber, color: scheme.error),
                  title: const Text("What is filled in now won't fit"),
                  subtitle: const Text(
                    "Your alters would need to have this field filled in "
                    "again. Only short and long text can be swapped freely.",
                  ),
                ),
              ),
            ),
          if (field != null)
            Section(
              title: "More",
              children: [
                ListTile(
                  leading: const Icon(Icons.fingerprint),
                  title: const Text("Field ID"),
                  subtitle: Text(field.fieldID.toString()),
                  trailing: const Icon(Icons.copy, size: 18),
                  onTap: () async {
                    await Clipboard.setData(
                      ClipboardData(text: field.fieldID.toString()),
                    );
                    if (context.mounted) showMessage(context, "Copied");
                  },
                ),
                if (!builtIn)
                  ListTile(
                    leading: Icon(Icons.delete, color: scheme.error),
                    title: const Text("Delete"),
                    onTap: _busy ? null : _delete,
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
