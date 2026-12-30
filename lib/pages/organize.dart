import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/elements.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';

/// The color of a folder, or null if it has none.
Color? groupColor(AlterGroup group) {
  final value = int.tryParse(group.color, radix: 16);
  return value == null ? null : Color(value);
}

/// A folder to go into, in the list of alters.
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
      icon: Icons.folder,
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

/// Makes a folder, or changes [group]. True if something was saved.
Future<bool> editGroup(
  BuildContext context,
  Organization organization, [
  AlterGroup? group,
]) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _EditGroup(organization, group),
    ) ??
    false;

class _EditGroup extends StatefulWidget {
  final Organization organization;
  final AlterGroup? group;
  const _EditGroup(this.organization, this.group);

  @override
  State<StatefulWidget> createState() => _EditGroupState();
}

class _EditGroupState extends State<_EditGroup> {
  late final _name = TextEditingController(text: widget.group?.name);
  late final _desc = TextEditingController(text: widget.group?.desc);
  late String? _parent = widget.group?.parent;
  late Color? _color = widget.group == null ? null : groupColor(widget.group!);
  late bool? _counted = widget.group?.counted;
  bool _busy = false;
  String? _error;

  GroupKind get _kind => widget.group?.kind ?? GroupKind.folder;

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
    final isFolder = _kind == GroupKind.folder;
    try {
      if (widget.group == null) {
        await NetworkInterface.newGroup(
          _kind,
          name,
          parent: _parent,
          color: color,
          desc: _desc.text.trim(),
          counted: _counted,
        );
      } else {
        _check(
          await NetworkInterface.updateGroup(_kind, widget.group!.id, {
            "name": name,
            "color": color,
            "counted": _counted,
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
      title: Text(group == null ? "New folder" : "Change folder"),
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
              if (_kind == GroupKind.folder) ...[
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
                DropdownButtonFormField<bool?>(
                  initialValue: _counted,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: "In the alter count that others see",
                    helperText: "Also for the folders inside of this one",
                  ),
                  items: const [
                    DropdownMenuItem(child: Text("As in the folder above")),
                    DropdownMenuItem(value: true, child: Text("Count them")),
                    DropdownMenuItem(
                      value: false,
                      child: Text("Don't count them"),
                    ),
                  ],
                  onChanged: (v) => _counted = v,
                ),
              ] else
                Toggle(
                  contentPadding: EdgeInsets.zero,
                  title: const Text("Count these alters"),
                  subtitle: const Text("In the alter count that others see"),
                  value: _counted != false,
                  onChanged: (v) => setState(() => _counted = v ? null : false),
                ),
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
                  Tag(
                    "Other color",
                    onTap: () => showDialog<void>(
                      context: context,
                      builder: (dialog) => AlertDialog(
                        content: SingleChildScrollView(
                          child: ColorChooser(
                            color: _color ?? Colors.deepPurple,
                            onChanged: (c) => setState(() => _color = c),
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

/// All folders as a tree, each with a check box. What is ticked goes into
/// [chosen] at once, and [onChanged] is called. This is a sliver.
///
/// While the list scrolls, the folders that one is in stay at the top, each on
/// the one that it is in. So there is no need to indent them much. An arrow
/// collapses a folder, which then says how many inside are ticked.
class FolderChecks extends StatefulWidget {
  final Organization organization;
  final Set<String> chosen;
  final VoidCallback onChanged;

  /// The folders that are collapsed, which changes along.
  final Set<String> collapsed;
  const FolderChecks({
    super.key,
    required this.organization,
    required this.chosen,
    required this.collapsed,
    required this.onChanged,
  });

  @override
  State<StatefulWidget> createState() => _FolderChecksState();
}

class _FolderChecksState extends State<FolderChecks> {
  /// How many levels stay at the top. More would cover a small screen.
  static const _maxPinned = 4;

  /// Further in, folders aren't moved more to the right.
  static const _maxIndent = 8;
  static const _indent = 10.0;

  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _tick(AlterGroup g) {
    setState(
      () => widget.chosen.contains(g.id)
          ? widget.chosen.remove(g.id)
          : widget.chosen.add(g.id),
    );
    widget.onChanged();
  }

  /// Of each folder that can be collapsed.
  final _rows = <String, GlobalKey>{};

  void _fold(AlterGroup g, int depth) {
    final closing = !widget.collapsed.remove(g.id);
    if (closing) widget.collapsed.add(g.id);
    setState(() {});
    if (!closing) return;
    // What was inside took the room, so the folder may be above the top now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _rows[g.id]?.currentContext;
      if (row == null || !row.mounted) return;
      final list = Scrollable.of(row).context.findRenderObject()!;
      final box = row.findRenderObject()! as RenderBox;
      final y = box.localToGlobal(Offset.zero, ancestor: list).dy;
      if (y < box.size.height * min(depth, _maxPinned)) {
        Scrollable.ensureVisible(row, alignment: .4);
      }
    });
  }

  /// [below] are the IDs of what is inside, if it can be collapsed.
  Widget _row(
    AlterGroup g, {
    int depth = 0,
    String inside = "",
    bool pinned = false,
    List<String> below = const [],
  }) {
    final closed = widget.collapsed.contains(g.id);
    final hidden = closed ? below.where(widget.chosen.contains).length : 0;
    final note = hidden > 0
        ? "$hidden ticked inside"
        : inside.isEmpty
        ? ""
        : "in $inside";
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final lines = [
      // A line for each of the folders that it is in.
      for (var i = 0; i < min(depth, _maxIndent); i++)
        Container(
          width: _indent,
          alignment: Alignment.centerRight,
          child: VerticalDivider(
            width: 1.5,
            thickness: 1.5,
            color: colors.onSurface.withValues(alpha: .25),
          ),
        ),
    ];
    final content = [
      Expanded(
        child: MergeSemantics(
          child: Row(
            children: [
              Center(
                child: Checkbox(
                  value: widget.chosen.contains(g.id),
                  onChanged: (_) => _tick(g),
                ),
              ),
              Icon(Icons.folder, color: groupColor(g)),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        g.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: depth == 0 ? FontWeight.w600 : null,
                        ),
                      ),
                      if (note.isNotEmpty)
                        Text(
                          note,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      if (below.isNotEmpty)
        IconButton(
          tooltip: "${closed ? "Expand" : "Collapse"} ${g.name}",
          onPressed: () => _fold(g, depth),
          icon: AnimatedRotation(
            turns: closed ? -.25 : 0,
            duration: const Duration(milliseconds: 150),
            child: const Icon(Icons.expand_more),
          ),
        ),
      const SizedBox(width: 8),
    ];
    return KeyedSubtree(
      key: below.isEmpty
          ? ValueKey(g.id)
          : _rows.putIfAbsent(g.id, GlobalKey.new),
      child: isGlass
          ? IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...lines,
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Panel(
                        padding: EdgeInsets.zero,
                        radius: 14,
                        child: InkWell(
                          onTap: () => _tick(g),
                          child: Row(children: content),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          : Material(
              // Others scroll below it, so they mustn't shine through.
              color: Color.alphaBlend(
                colors.primary.withValues(alpha: .04 * min(depth, _maxIndent)),
                colors.surfaceContainerHigh,
              ),
              elevation: pinned ? 3 : 0,
              shape: Border(
                top: BorderSide(color: colors.onSurface.withValues(alpha: .08)),
              ),
              child: InkWell(
                onTap: () => _tick(g),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [...lines, ...content],
                  ),
                ),
              ),
            ),
    );
  }

  /// The folders in [all] from [at] on that are [depth] or further in, each
  /// with those inside of it.
  List<Widget> _tree(List<(AlterGroup, int)> all, int at, int depth) {
    final result = <Widget>[];
    while (at < all.length && all[at].$2 >= depth) {
      final (g, _) = all[at];
      var end = at + 1;
      while (end < all.length && all[end].$2 > depth) {
        end++;
      }
      final open = end > at + 1 && !widget.collapsed.contains(g.id);
      final pinned = open && depth < _maxPinned;
      final row = _row(
        g,
        depth: depth,
        pinned: pinned,
        below: [for (final (f, _) in all.getRange(at + 1, end)) f.id],
      );
      if (!open) {
        result.add(SliverToBoxAdapter(child: row));
      } else {
        result.add(
          SliverMainAxisGroup(
            slivers: [
              pinned
                  ? PinnedHeaderSliver(child: row)
                  : SliverToBoxAdapter(child: row),
              if (pinned && isGlass)
                // Glass is see-through, so what is inside ends below the row.
                SliverClipRect(
                  sliver: SliverMainAxisGroup(
                    slivers: _tree(all, at + 1, depth + 1),
                  ),
                )
              else
                ..._tree(all, at + 1, depth + 1),
            ],
          ),
        );
      }
      at = end;
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.organization.tree();
    final query = _search.text.trim();
    final found = <Widget>[];
    if (query.isNotEmpty) {
      for (final (g, _) in all) {
        final inside = [
          for (final f in widget.organization.path(g.id))
            if (f.id != g.id) f.name,
        ].join(" / ");
        // There is no tree in what was found, so it says where it is.
        if (g.matches(query, inside)) found.add(_row(g, inside: inside));
      }
    }
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: "Search folders",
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
          ),
        ),
        if (query.isEmpty)
          ..._tree(all, 0, 0)
        else if (found.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text("Nothing matches that.", textAlign: TextAlign.center),
            ),
          )
        else
          SliverList.list(children: found),
      ],
    );
  }
}

/// Folders: making, changing, sorting and filling them.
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
      for (final g in _all!.folders)
        if (g.parent == group.parent && g.kind == group.kind) g,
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
      text: "The alters in it stay. Folders inside it are deleted too.",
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
      leading: Icon(Icons.folder, color: groupColor(group)),
      title: Text(group.name),
      subtitle: Text(
        [
          "${group.alters.length} alter${group.alters.length == 1 ? "" : "s"}",
          if (group.counted == false) "not counted",
          if (group.counted == true) "counted",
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
              if (await editGroup(context, _all!, group)) {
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
      title: "Folders",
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
          Section(
            title: "Your folders",
            children: [
              for (final (group, depth) in all.tree()) _tile(group, depth),
              ListTile(
                leading: const Icon(Icons.add),
                title: const Text("New folder"),
                onTap: () async {
                  if (await editGroup(context, all)) await _load();
                },
              ),
            ],
          ),
      ],
    );
  }
}

/// Which alters are in a folder, and in what order.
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
