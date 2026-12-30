import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/friends.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/elements.dart';
import 'package:switchboard/pages/editAlter.dart';
import 'package:switchboard/pages/shared_system.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/payloads.dart';

/// Whoever is signed in, to look at one's own system as others see it.
Person get ownPerson => Person(
  id: MemoryState.A.currentUser.ID.toString(),
  name: MemoryState.A.currentUser.Name,
);

String _about(AccessGroup group) => switch (group.kind) {
  AccessKind.friends => "New friends get this one",
  AccessKind.everyone => "Everybody who is signed in, friends or not",
  AccessKind.custom => "For the friends that you give it to",
};

IconData accessIcon(AccessGroup group) => switch (group.kind) {
  AccessKind.friends => Icons.group,
  AccessKind.everyone => Icons.public,
  AccessKind.custom => Icons.shield,
};

/// Shows every permission group. What is ticked goes into [chosen] at once, and
/// [onChanged] is called.
Future<void> chooseAccess(
  BuildContext context,
  List<AccessGroup> groups,
  Set<String> chosen,
  VoidCallback onChanged,
) => showDialog<void>(
  context: context,
  builder: (dialog) => StatefulBuilder(
    builder: (_, setState) => AlertDialog(
      title: const Text("Permission groups"),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      content: SizedBox(
        width: 440,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final g in groups)
              CheckboxListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                secondary: Icon(accessIcon(g)),
                title: Text(g.name),
                subtitle: Text(_about(g)),
                value: chosen.contains(g.id),
                onChanged: (v) {
                  setState(() => v! ? chosen.add(g.id) : chosen.remove(g.id));
                  onChanged();
                },
              ),
          ],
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
);

/// All permission groups.
class AccessGroupsPage extends StatefulWidget {
  const AccessGroupsPage({super.key});

  @override
  State<StatefulWidget> createState() => _AccessGroupsState();
}

class _AccessGroupsState extends State<AccessGroupsPage> {
  List<AccessGroup>? _groups;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final groups = await NetworkInterface.getAccessGroups();
      if (mounted) {
        setState(() {
          _groups = groups;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = explain(e));
    }
  }

  Future<void> _open(String id) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => AccessGroupPage(id: id)),
    );
    await _load();
  }

  Future<void> _new([AccessGroup? copy]) async {
    final name = await askText(
      context,
      title: copy == null ? "New group" : "Copy of ${copy.name}",
      button: "Create",
    );
    if (name == null || name.isEmpty || !mounted) return;
    try {
      await _open(await NetworkInterface.newAccessGroup(name, copy: copy?.id));
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
  }

  Future<void> _delete(AccessGroup group) async {
    if (!await confirm(
      context,
      title: "Delete ${group.name}?",
      text:
          "Friends who have it lose it. What it kept from them is up to their "
          "other groups then.",
      button: "Delete",
    )) {
      return;
    }
    try {
      await NetworkInterface.deleteAccessGroup(group.id);
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) => SimplePage(
    title: "Permission groups",
    children: [
      if (_error != null)
        Notice(
          icon: Icons.cloud_off,
          text: _error!,
          button: "Try again",
          onPressed: _load,
        )
      else if (_groups case final groups?) ...[
        const Text(
          "A group says what the people in it can see of your system. A friend "
          "can have several, in the order that you give them. What none of "
          "them allows stays hidden.",
        ),
        const SizedBox(height: 24),
        Section(
          title: "Groups",
          children: [
            for (final g in groups)
              ListTile(
                leading: Icon(accessIcon(g)),
                title: Text(g.name),
                subtitle: Text(_about(g)),
                onTap: () => _open(g.id),
                trailing: PopupMenuButton<void Function()>(
                  tooltip: "Options",
                  onSelected: (action) => action(),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: () => _new(g),
                      child: const Text("Copy"),
                    ),
                    if (g.kind == AccessKind.custom)
                      PopupMenuItem(
                        value: () => _delete(g),
                        child: const Text("Delete"),
                      ),
                  ],
                ),
              ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text("New group"),
              onTap: _new,
            ),
          ],
        ),
      ] else
        const Center(child: CircularProgressIndicator()),
    ],
  );
}

/// Allow, leave open, or don't allow.
class _Choice extends StatelessWidget {
  final Permission permission;
  final bool? value;

  /// What it means to leave it open.
  final String open;
  final void Function(bool? value) onChanged;
  const _Choice({
    required this.permission,
    required this.value,
    required this.open,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(permission.label),
    subtitle: Text(
      [
        switch (value) {
          true => "Allowed",
          false => "Not allowed",
          null => open,
        },
        ?permission.hint,
      ].join(". "),
    ),
    trailing: Chooser<bool?>(
      width: 40,
      // Seen at a glance, and the check mark and the cross say it too.
      color: switch (value) {
        true => const Color(0x994CAF7A),
        false => const Color(0x99E0566A),
        null => null,
      },
      choices: [
        const Choice(false, "Don't allow", Icons.close),
        Choice(null, open, Icons.remove),
        const Choice(true, "Allow", Icons.check),
      ],
      chosen: value,
      onChanged: onChanged,
    ),
  );
}

/// What a group allows. Every change is saved at once.
class AccessGroupPage extends StatefulWidget {
  final String id;
  const AccessGroupPage({super.key, required this.id});

  @override
  State<StatefulWidget> createState() => _AccessGroupState();
}

class _AccessGroupState extends State<AccessGroupPage> {
  AccessGroup? _group;
  List<Permission> _all = const [];
  List<Alter> _alters = const [];
  String? _error;
  Future<void> _saving = Future.value();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final groups = await NetworkInterface.getAccessGroups();
      final List<ServerField> fields =
          (await NetworkInterface.getDataFields()).data;
      final alters = (await NetworkInterface.requestAltersList(null)).alters;
      if (!mounted) return;
      setState(() {
        _group = groups.firstWhere(
          (g) => g.id == widget.id,
          orElse: () => throw Exception("This group is gone."),
        );
        _all = Permission.all(fields);
        _alters = alters;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = explain(e));
    }
  }

  /// One after the other, so that what is shown in the end is the last one.
  Future<void> _change(Map<String, dynamic> changes) =>
      _saving = _saving.then((_) async {
        try {
          final group = await NetworkInterface.changeAccessGroup(
            widget.id,
            changes,
          );
          if (mounted) setState(() => _group = group);
        } catch (e) {
          if (!mounted) return;
          // Shows again what is still saved.
          setState(() {});
          showMessage(context, explain(e));
        }
      });

  Future<void> _rename() async {
    final name = await askText(context, title: "New name", button: "Rename");
    if (name != null && name.isNotEmpty) await _change({"name": name});
  }

  /// What [rules] come to, in a few words.
  String _summary(Rules rules) {
    for (final p in _presets) {
      if (p.rules case final preset? when _same(preset(_all), rules)) {
        return p.title;
      }
    }
    String names(bool value) => [
      for (final p in _all)
        if (rules[p.id] == value) p.label.toLowerCase(),
    ].join(", ");
    final yes = names(true), no = names(false);
    return [
      if (yes.isNotEmpty) "Allowed: $yes",
      if (no.isNotEmpty) "Not allowed: $no",
    ].join(". ");
  }

  Future<void> _edit(Alter alter) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => _AlterRulesPage(
        alter: alter,
        all: _all,
        group: _group!,
        change: (rules) async {
          await _change({
            "alters": {alter.id.toString(): rules},
          });
          return _group!;
        },
      ),
    ),
  );

  Future<void> _choose() async {
    final alter = await Navigator.push<Alter>(
      context,
      MaterialPageRoute(builder: (_) => _ChooseAlter(_alters)),
    );
    if (alter != null && mounted) await _edit(alter);
  }

  @override
  Widget build(BuildContext context) {
    final group = _group;
    return SimplePage(
      title: group?.name ?? "Permission group",
      actions: [
        if (group?.kind == AccessKind.custom)
          IconButton(
            tooltip: "Rename",
            onPressed: _rename,
            icon: const Icon(Icons.edit),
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
        else if (group == null)
          const Center(child: CircularProgressIndicator())
        else
          ..._editor(group),
      ],
    );
  }

  List<Widget> _editor(AccessGroup group) {
    final last = group.kind == AccessKind.everyone;
    final open = last ? "Hidden" : "Not set";
    Widget choice(Permission p) => _Choice(
      permission: p,
      value: group.all[p.id],
      open: open,
      onChanged: (v) => _change({
        "all": {p.id: v},
      }),
    );
    final special = [
      for (final a in _alters)
        if (group.alters.containsKey(a.id.toString())) a,
    ];
    return [
      Text(
        last
            ? "This is for everybody who is signed in to Switchboard, also if "
                  "they aren't your friends. For friends it comes last, after "
                  "their own groups."
            : "The cross doesn't allow something, the check mark does, and the "
                  "line leaves it to the next group of a friend. If no group "
                  "allows it, it stays hidden.",
      ),
      const SizedBox(height: 16),
      FilledButton.tonalIcon(
        style: tonalStyle,
        onPressed: () async {
          await _saving;
          if (!mounted) return;
          await Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => SharedSystemPage(
                person: ownPerson,
                groups: last ? const [] : [group.id],
                note: last
                    ? "This is what everybody sees."
                    : "This is what somebody with only ${group.name} sees.",
              ),
            ),
          );
        },
        icon: const Icon(Icons.visibility),
        label: const Text("See what they see"),
      ),
      const SizedBox(height: 24),
      Section(title: "All alters", children: [for (final p in _all) choice(p)]),
      Section(
        title: "The system",
        children: [for (final p in Permission.ofSystem) choice(p)],
      ),
      Section(
        title: "Single alters",
        children: [
          const ListTile(
            title: Text(
              "For those who shouldn't be shown like the others. In this group, "
              "it comes before what is above.",
            ),
          ),
          for (final a in special)
            ListTile(
              leading: AlterImage(address: a.avatarAddress, size: 40),
              title: Text(a.name),
              subtitle: Text(_summary(group.alters[a.id.toString()]!)),
              onTap: () => _edit(a),
              trailing: IconButton(
                tooltip: "Like the others again",
                onPressed: () => _change({
                  "alters": {a.id.toString(): null},
                }),
                icon: const Icon(Icons.close),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text("Choose an alter"),
            onTap: _choose,
          ),
        ],
      ),
    ];
  }
}

bool _same(Rules a, Rules b) =>
    a.length == b.length && a.keys.every((k) => a[k] == b[k]);

Rules _only(List<Permission> all, Set<String> allowed) => {
  for (final p in all) p.id: allowed.contains(p.id),
};

typedef _Preset = ({
  String title,
  IconData icon,
  Rules Function(List<Permission> all)? rules,
});

/// What most people want for a single alter. Without rules, it is as the others.
final List<_Preset> _presets = [
  (title: "Like the others", icon: Icons.group, rules: null),
  (
    title: "Everything",
    icon: Icons.visibility,
    rules: (all) => {for (final p in all) p.id: true},
  ),
  (
    title: "Only name and avatar",
    icon: Icons.badge,
    rules: (all) =>
        _only(all, {Permission.visible, Permission.name, Permission.avatar}),
  ),
  (
    title: "Only the avatar, without a name",
    icon: Icons.image,
    rules: (all) => _only(all, {Permission.visible, Permission.avatar}),
  ),
  (
    title: "Hidden completely",
    icon: Icons.visibility_off,
    rules: (_) => {Permission.visible: false},
  ),
];

/// What a group says about a single alter.
class _AlterRulesPage extends StatefulWidget {
  final Alter alter;
  final List<Permission> all;
  final AccessGroup group;

  /// Changes some, where null takes one away. Answers with how it is then.
  final Future<AccessGroup> Function(Map<String, bool?>? rules) change;
  const _AlterRulesPage({
    required this.alter,
    required this.all,
    required this.group,
    required this.change,
  });

  @override
  State<StatefulWidget> createState() => _AlterRulesState();
}

class _AlterRulesState extends State<_AlterRulesPage> {
  late AccessGroup _group = widget.group;

  Rules get _rules => _group.alters[widget.alter.id.toString()] ?? const {};

  Future<void> _change(Map<String, bool?>? rules) async {
    final group = await widget.change(rules);
    if (mounted) setState(() => _group = group);
  }

  @override
  Widget build(BuildContext context) {
    final rules = _rules;
    return SimplePage(
      title: widget.alter.name,
      children: [
        Section(
          title: "In ${_group.name}",
          children: [
            for (final p in _presets)
              ListTile(
                leading: Icon(p.icon),
                title: Text(p.title),
                trailing: _same(p.rules?.call(widget.all) ?? const {}, rules)
                    ? const Icon(Icons.check)
                    : null,
                onTap: () => _change(
                  p.rules == null
                      ? null
                      : {
                          for (final old in rules.keys) old: null,
                          ...p.rules!(widget.all),
                        },
                ),
              ),
          ],
        ),
        Section(
          title: "One by one",
          children: [
            for (final p in widget.all)
              _Choice(
                permission: p,
                value: rules[p.id],
                open: "Like the others",
                onChanged: (v) => _change({p.id: v}),
              ),
          ],
        ),
      ],
    );
  }
}

/// Lets somebody choose one of their alters.
class _ChooseAlter extends StatefulWidget {
  final List<Alter> alters;
  const _ChooseAlter(this.alters);

  @override
  State<StatefulWidget> createState() => _ChooseAlterState();
}

class _ChooseAlterState extends State<_ChooseAlter> {
  String _query = "";

  @override
  Widget build(BuildContext context) {
    final found = [
      for (final a in widget.alters)
        if (a.name.toLowerCase().contains(_query.trim().toLowerCase())) a,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text("Choose an alter")),
      body: BesideCamera(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: TextField(
                    decoration: const InputDecoration(
                      labelText: "Search",
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: found.length,
                    itemBuilder: (_, i) => ListTile(
                      leading: AlterImage(
                        address: found[i].avatarAddress,
                        size: 40,
                      ),
                      title: Text(found[i].name),
                      onTap: () => Navigator.pop(context, found[i]),
                    ),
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
