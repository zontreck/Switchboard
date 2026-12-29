import 'package:material_ui/material_ui.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/elements.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/theme.dart';

/// The color of a folder or tag, or null if it has none.
Color? groupColor(AlterGroup group) {
  final value = int.tryParse(group.color, radix: 16);
  return value == null ? null : Color(value);
}

IconData groupIcon(AlterGroup group) =>
    group.kind == GroupKind.folder ? Icons.folder : Icons.label;

/// A folder or tag to go into, in the list of alters.
class GroupTile extends StatelessWidget {
  final AlterGroup group;

  /// How many folders are right inside of it.
  final int folders;

  /// Something is dragged over it.
  final bool over;
  final void Function() onTap;
  const GroupTile({
    super.key,
    required this.group,
    required this.onTap,
    this.folders = 0,
    this.over = false,
  });

  @override
  Widget build(BuildContext context) {
    String count(int n, String what) => "$n $what${n == 1 ? "" : "s"}";
    return _Tile(
      icon: groupIcon(group),
      color: groupColor(group),
      title: group.name,
      note: [
        if (folders > 0) count(folders, "folder"),
        count(group.alters.length, "alter"),
      ].join(", "),
      trailing: const Icon(Icons.chevron_right),
      over: over,
      onTap: onTap,
    );
  }
}

/// Out of the folder that is shown, in the list of alters.
class UpTile extends StatelessWidget {
  /// Where that goes.
  final String to;
  final void Function() onTap;
  const UpTile({super.key, required this.to, required this.onTap});

  @override
  Widget build(BuildContext context) => _Tile(
    icon: Icons.drive_folder_upload,
    title: "Go back",
    note: "To $to",
    onTap: onTap,
  );
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final Color? color;
  final String title;
  final String note;
  final Widget? trailing;
  final bool over;
  final void Function() onTap;
  const _Tile({
    required this.icon,
    required this.title,
    required this.note,
    required this.onTap,
    this.color,
    this.trailing,
    this.over = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final radius = MemoryState.A.roundedBorder ? RADIUS : 0.0;
    return Panel(
      radius: radius,
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: over
                ? Border.all(color: theme.colorScheme.primary, width: 2)
                : null,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Row(
              spacing: 20,
              children: [
                Icon(icon, size: 40, color: color),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge,
                      ),
                      Text(
                        note,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String kindName(GroupKind kind) => kind == GroupKind.folder ? "folder" : "tag";

void _check(S2CLazyResponse reply) {
  if (!reply.success) throw Exception("Not saved (${reply.reason}).");
}

/// Adds or takes away one alter, and keeps the others as they are.
Future<void> setInGroup(AlterGroup group, String alter, bool inside) async {
  if (group.alters.contains(alter) == inside) return;
  _check(
    await NetworkInterface.setGroupAlters(group.kind, group.id, [
      for (final a in group.alters)
        if (a != alter) a,
      if (inside) alter,
    ]),
  );
}

/// Makes a folder or tag, or changes [group]. True if something was saved.
Future<bool> editGroup(
  BuildContext context,
  GroupKind kind,
  Organization organization, [
  AlterGroup? group,
]) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _EditGroup(kind, organization, group),
    ) ??
    false;

class _EditGroup extends StatefulWidget {
  final GroupKind kind;
  final Organization organization;
  final AlterGroup? group;
  const _EditGroup(this.kind, this.organization, this.group);

  @override
  State<StatefulWidget> createState() => _EditGroupState();
}

class _EditGroupState extends State<_EditGroup> {
  late final _name = TextEditingController(text: widget.group?.name);
  late final _desc = TextEditingController(text: widget.group?.desc);
  late String? _parent = widget.group?.parent;
  late Color? _color = widget.group == null ? null : groupColor(widget.group!);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _desc.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = "Give it a name.");
      return;
    }
    setState(() => _busy = true);
    final color = _color == null
        ? ""
        : _color!.toARGB32().toRadixString(16).padLeft(8, "0").toUpperCase();
    final isFolder = widget.kind == GroupKind.folder;
    try {
      if (widget.group == null) {
        await NetworkInterface.newGroup(
          widget.kind,
          name,
          parent: _parent,
          color: color,
          desc: _desc.text.trim(),
        );
      } else {
        _check(
          await NetworkInterface.updateGroup(widget.kind, widget.group!.id, {
            "name": name,
            "color": color,
            if (isFolder) ...{"desc": _desc.text.trim(), "parent": _parent},
          }),
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = explain(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final own = group == null
        ? <String>{}
        : widget.organization.below(group.id);
    final parents = [
      for (final (f, depth) in widget.organization.tree())
        if (!own.contains(f.id)) (f, depth),
    ];
    return AlertDialog(
      title: Text(
        group == null
            ? "New ${kindName(widget.kind)}"
            : "Change ${kindName(widget.kind)}",
      ),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              const SizedBox.shrink(),
              TextField(
                controller: _name,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: "Name",
                  errorText: _error,
                ),
                onSubmitted: (_) => _save(),
              ),
              if (widget.kind == GroupKind.folder) ...[
                TextField(
                  controller: _desc,
                  maxLines: null,
                  decoration: const InputDecoration(labelText: "Description"),
                ),
                DropdownButtonFormField<String?>(
                  initialValue: parents.any((p) => p.$1.id == _parent)
                      ? _parent
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: "Inside"),
                  items: [
                    const DropdownMenuItem(child: Text("Nothing")),
                    for (final (f, depth) in parents)
                      DropdownMenuItem(
                        value: f.id,
                        child: Text(
                          "${"   " * depth}${f.name}",
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => _parent = v,
                ),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in <Color?>[
                    null,
                    ...Colors.primaries,
                    if (_color != null &&
                        !Colors.primaries.any(
                          (p) => p.toARGB32() == _color!.toARGB32(),
                        ))
                      _color,
                  ])
                    InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => setState(() => _color = c),
                      child: CircleAvatar(
                        radius: 16,
                        backgroundColor: c ?? Colors.white12,
                        child: c?.toARGB32() == _color?.toARGB32()
                            ? const Icon(
                                Icons.check,
                                size: 18,
                                color: Colors.white,
                              )
                            : c == null
                            ? const Icon(Icons.format_color_reset, size: 18)
                            : null,
                      ),
                    ),
                  ActionChip(
                    label: const Text("Other color"),
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (dialog) => AlertDialog(
                        content: SingleChildScrollView(
                          child: ColorPicker(
                            pickerColor: _color ?? Colors.deepPurple,
                            hexInputBar: true,
                            onColorChanged: (c) => setState(() => _color = c),
                          ),
                        ),
                        actions: [
                          FilledButton(
                            onPressed: () => Navigator.pop(dialog),
                            child: const Text("Done"),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text("Cancel"),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: const Text("Save"),
        ),
      ],
    );
  }
}

/// Shows every folder and tag, with a search. What is ticked goes into
/// [chosen] at once, and [onChanged] is called.
Future<void> chooseGroups(
  BuildContext context,
  Organization organization,
  Set<String> chosen,
  VoidCallback onChanged,
) => showDialog<void>(
  context: context,
  builder: (_) => _ChooseGroups(organization, chosen, onChanged),
);

class _ChooseGroups extends StatefulWidget {
  final Organization organization;
  final Set<String> chosen;
  final VoidCallback onChanged;
  const _ChooseGroups(this.organization, this.chosen, this.onChanged);

  @override
  State<StatefulWidget> createState() => _ChooseGroupsState();
}

class _ChooseGroupsState extends State<_ChooseGroups> {
  final _search = TextEditingController();

  /// Each with the names of the folders that it is in.
  late final List<(AlterGroup, String)> _all = [
    for (final (f, _) in widget.organization.tree())
      (
        f,
        [
          for (final g in widget.organization.path(f.id))
            if (g.id != f.id) g.name,
        ].join(" / "),
      ),
    for (final t in widget.organization.tags) (t, ""),
  ];

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final found = [
      for (final (g, inside) in _all)
        if (g.matches(_search.text, inside)) (g, inside),
    ];
    return AlertDialog(
      title: const Text("Folders and tags"),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      content: SizedBox(
        width: 440,
        height: 480,
        child: Column(
          spacing: 8,
          children: [
            TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: "Search folders and #tags",
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: "Clear",
                        onPressed: () => setState(_search.clear),
                        icon: const Icon(Icons.close),
                      ),
              ),
              onChanged: (_) => setState(() {}),
            ),
            Expanded(
              child: found.isEmpty
                  ? const Center(child: Text("Nothing matches that."))
                  : ListView.builder(
                      itemCount: found.length,
                      itemBuilder: (context, i) {
                        final (g, inside) = found[i];
                        return CheckboxListTile(
                          key: ValueKey(g.id),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                          ),
                          secondary: Icon(groupIcon(g), color: groupColor(g)),
                          title: Text(g.name),
                          subtitle: inside.isEmpty ? null : Text(inside),
                          value: widget.chosen.contains(g.id),
                          onChanged: (v) {
                            setState(
                              () => v!
                                  ? widget.chosen.add(g.id)
                                  : widget.chosen.remove(g.id),
                            );
                            widget.onChanged();
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text("Done"),
        ),
      ],
    );
  }
}

/// Folders and tags: making, changing, sorting and filling them.
class OrganizePage extends StatefulWidget {
  const OrganizePage({super.key});

  @override
  State<StatefulWidget> createState() => _OrganizeState();
}

class _OrganizeState extends State<OrganizePage> {
  Organization? _all;
  List<Alter> _alters = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      _all = await NetworkInterface.getOrganization();
      _alters = (await NetworkInterface.requestAltersList(null)).alters;
      _error = null;
    } catch (e) {
      _error = explain(e);
    }
    if (mounted) setState(() {});
  }

  Future<void> _do(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
    await _load();
  }

  /// Swaps places with the one next to it on the same level.
  Future<void> _move(AlterGroup group, int by) => _do(() async {
    final siblings = [
      for (final g in _all!.of(group.kind))
        if (g.parent == group.parent) g,
    ];
    final from = siblings.indexWhere((g) => g.id == group.id);
    final to = from + by;
    if (to < 0 || to >= siblings.length) return;
    siblings.insert(to, siblings.removeAt(from));
    for (final (i, g) in siblings.indexed) {
      if (g.order != i) {
        _check(await NetworkInterface.updateGroup(g.kind, g.id, {"order": i}));
      }
    }
  });

  Future<void> _choose(AlterGroup group) async {
    final chosen = await Navigator.push<List<String>>(
      context,
      MaterialPageRoute(builder: (_) => _GroupAlters(group, _alters)),
    );
    if (chosen == null) return;
    await _do(
      () async => _check(
        await NetworkInterface.setGroupAlters(group.kind, group.id, chosen),
      ),
    );
  }

  Future<void> _delete(AlterGroup group) async {
    if (await confirm(
      context,
      title: "Delete “${group.name}”?",
      text: group.kind == GroupKind.folder
          ? "The alters in it stay. Folders inside it are deleted too."
          : "The alters with it stay.",
      button: "Delete",
    )) {
      await _do(
        () async =>
            _check(await NetworkInterface.deleteGroup(group.kind, group.id)),
      );
    }
  }

  Widget _tile(AlterGroup group, int depth) => Padding(
    padding: EdgeInsets.only(left: 24.0 * depth),
    child: ListTile(
      leading: Icon(groupIcon(group), color: groupColor(group)),
      title: Text(group.name),
      subtitle: Text(
        [
          "${group.alters.length} alter${group.alters.length == 1 ? "" : "s"}",
          if (group.desc.isNotEmpty) group.desc,
        ].join(" · "),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () => _choose(group),
      trailing: PopupMenuButton<void Function()>(
        tooltip: "Options",
        onSelected: (action) => action(),
        itemBuilder: (_) => [
          PopupMenuItem(
            value: () => _choose(group),
            child: const Text("Choose alters"),
          ),
          PopupMenuItem(
            value: () async {
              if (await editGroup(context, group.kind, _all!, group)) {
                await _load();
              }
            },
            child: const Text("Change"),
          ),
          PopupMenuItem(
            value: () => _move(group, -1),
            child: const Text("Move up"),
          ),
          PopupMenuItem(
            value: () => _move(group, 1),
            child: const Text("Move down"),
          ),
          PopupMenuItem(
            value: () => _delete(group),
            child: const Text("Delete"),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final all = _all;
    return SimplePage(
      title: "Folders and tags",
      children: [
        if (_error != null)
          Notice(
            icon: Icons.cloud_off,
            text: _error!,
            button: "Try again",
            onPressed: _load,
          )
        else if (all == null)
          const Center(child: CircularProgressIndicator())
        else
          for (final kind in GroupKind.values)
            Section(
              title: kind == GroupKind.folder ? "Folders" : "Tags",
              children: [
                for (final (group, depth)
                    in kind == GroupKind.folder
                        ? all.tree()
                        : [for (final t in all.tags) (t, 0)])
                  _tile(group, depth),
                ListTile(
                  leading: const Icon(Icons.add),
                  title: Text("New ${kindName(kind)}"),
                  onTap: () async {
                    if (await editGroup(context, kind, all)) await _load();
                  },
                ),
              ],
            ),
      ],
    );
  }
}

/// Which alters are in a folder or tag, and in what order.
class _GroupAlters extends StatefulWidget {
  final AlterGroup group;
  final List<Alter> alters;
  const _GroupAlters(this.group, this.alters);

  @override
  State<StatefulWidget> createState() => _GroupAltersState();
}

class _GroupAltersState extends State<_GroupAlters> {
  late final Map<String, Alter> _byId = {
    for (final a in widget.alters) a.id.toString(): a,
  };
  late final List<String> _in = [
    for (final id in widget.group.alters)
      if (_byId.containsKey(id)) id,
  ];
  String _query = "";

  Widget _row(String id, {Widget? trailing, required void Function() onTap}) =>
      ListTile(
        key: ValueKey(id),
        leading: AlterImage(address: _byId[id]!.avatarAddress, size: 40),
        title: Text(_byId[id]!.name),
        trailing: trailing,
        onTap: onTap,
      );

  @override
  Widget build(BuildContext context) {
    final others = [
      for (final a in widget.alters)
        if (!_in.contains(a.id.toString()) &&
            a.name.toLowerCase().contains(_query.toLowerCase()))
          a.id.toString(),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.group.name),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: () => Navigator.pop(context, _in),
              child: const Text("Save"),
            ),
          ),
        ],
      ),
      body: BesideCamera(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: CustomScrollView(
              slivers: [
                const SliverPadding(
                  padding: EdgeInsets.all(16),
                  sliver: SliverToBoxAdapter(
                    child: Text("Inside. Tap to take out, drag to sort."),
                  ),
                ),
                SliverReorderableList(
                  itemCount: _in.length,
                  onReorderItem: (from, to) =>
                      setState(() => _in.insert(to, _in.removeAt(from))),
                  itemBuilder: (_, i) => Material(
                    key: ValueKey(_in[i]),
                    type: MaterialType.transparency,
                    child: _row(
                      _in[i],
                      onTap: () => setState(() => _in.removeAt(i)),
                      trailing: ReorderableDragStartListener(
                        index: i,
                        child: const Icon(Icons.drag_handle),
                      ),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.all(16),
                  sliver: SliverToBoxAdapter(
                    child: TextField(
                      decoration: const InputDecoration(
                        labelText: "Add alters",
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ),
                ),
                SliverList.builder(
                  itemCount: others.length,
                  itemBuilder: (_, i) => _row(
                    others[i],
                    onTap: () => setState(() => _in.add(others[i])),
                    trailing: const Icon(Icons.add),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
