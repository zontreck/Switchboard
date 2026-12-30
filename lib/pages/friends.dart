import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/friends.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/permissions.dart';
import 'package:switchboard/pages/person.dart';
import 'package:switchboard/pages/shared_system.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';

/// Friends, those who may become some, and what they can see.
class FriendsPage extends StatefulWidget {
  const FriendsPage({super.key});

  @override
  State<StatefulWidget> createState() => _FriendsState();
}

class _FriendsState extends State<FriendsPage> {
  final _search = TextEditingController();
  Friends? _friends;
  List<AccessGroup> _groups = const [];
  String? _error;

  /// Whoever was found, and what was looked for if it was nobody.
  Person? _found;
  String? _nobody;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final (friends, groups) = await (
        NetworkInterface.getFriends(),
        NetworkInterface.getAccessGroups(),
      ).wait;
      if (!mounted) return;
      setState(() {
        _friends = friends;
        _groups = groups;
        _error = null;
      });
    } on ParallelWaitError<dynamic, dynamic> catch (e) {
      final AsyncError? first = e.errors.$1 ?? e.errors.$2;
      if (mounted) setState(() => _error = explain(first?.error ?? e));
    }
  }

  /// Does something, and shows how things are then.
  Future<void> _do(Future<String?> Function() action) async {
    setState(() => _busy = true);
    try {
      final done = await action();
      if (mounted && done != null) showMessage(context, done);
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
    await _load();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _find() async {
    final name = _search.text.trim();
    if (name.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _found = _nobody = null;
    });
    try {
      final found = await NetworkInterface.findPerson(name);
      if (mounted) {
        setState(() {
          _found = found;
          _nobody = found == null ? name : null;
        });
      }
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _add(Person person, {bool byID = false}) => _do(() async {
    final friends = await NetworkInterface.addFriend(person, byID: byID);
    _found = null;
    _search.clear();
    return friends
        ? "You and ${person.name} are friends now."
        : "${person.name} has to accept it.";
  });

  Future<void> _drop(Person person, FriendList from) => _do(() async {
    await NetworkInterface.removeFriend(person, from);
    return null;
  });

  Future<void> _unfriend(Person person) async {
    if (await confirm(
      context,
      title: "Remove ${person.name}?",
      text:
          "Neither of you sees what the other shows to friends any more. "
          "${person.name} isn't told.",
      button: "Remove",
    )) {
      await _drop(person, FriendList.friends);
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => page),
    );
    await _load();
  }

  void _chooseGroups(Person person) =>
      _open(FriendGroupsPage(friend: person, groups: _groups));

  String _groupsOf(Person person) {
    final names = {for (final g in _groups) g.id: g.name};
    final own = [for (final g in person.groups) ?names[g]];
    return own.isEmpty ? "No groups" : own.join(", ");
  }

  Widget _person(
    Person person, {
    String? note,
    void Function()? onTap,
    required List<Widget> buttons,
  }) => ListTile(
    leading: PersonImage.of(person.id, name: person.name),
    title: PersonName(person.name, employee: person.employee),
    subtitle: note == null ? null : Text(note),
    onTap: onTap,
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: buttons,
    ),
  );

  /// What can be done with whoever was found.
  Widget _result(Person person, Friends friends) {
    bool on(FriendList list) => friends[list].any((p) => p.id == person.id);
    final you = person.id == MemoryState.A.currentUser.ID.toString();
    final note = you
        ? "That is you"
        : on(FriendList.friends)
        ? "Your friend"
        : on(FriendList.outgoing)
        ? "Hasn't answered yet"
        : null;
    return _person(
      person,
      note: note,
      buttons: [
        if (note == null)
          FilledButton(
            onPressed: _busy ? null : () => _add(person),
            child: Text(on(FriendList.incoming) ? "Accept" : "Send request"),
          ),
      ],
    );
  }

  /// Tapping shows their system, and swiping to the right removes them.
  Widget _friend(Person person) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      key: ValueKey(person.id),
      // Screen readers can't swipe a row.
      customSemanticsActions: {
        const CustomSemanticsAction(label: "Remove"): () => _unfriend(person),
      },
      child: Dismissible(
        key: ValueKey(person.id),
        direction: _busy ? DismissDirection.none : DismissDirection.startToEnd,
        background: ColoredBox(
          color: colors.errorContainer,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(
              spacing: 8,
              children: [
                Icon(Icons.person_remove, color: colors.onErrorContainer),
                Text(
                  "Remove",
                  style: TextStyle(color: colors.onErrorContainer),
                ),
              ],
            ),
          ),
        ),
        confirmDismiss: (_) async {
          await _unfriend(person);
          // The list is loaded again, without them if it worked.
          return false;
        },
        child: _person(
          person,
          note: _groupsOf(person),
          onTap: () => _open(SharedSystemPage(person: person)),
          buttons: [
            IconButton(
              tooltip: "What they can see",
              onPressed: () => _chooseGroups(person),
              icon: const Icon(Icons.shield),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _lists(Friends friends) {
    final words = _search.text.trim().toLowerCase();
    final shown = [
      for (final p in friends[FriendList.friends])
        if (p.name.toLowerCase().contains(words)) p,
    ];
    final incoming = friends[FriendList.incoming];
    final outgoing = friends[FriendList.outgoing];
    final imported = friends[FriendList.imported];
    return [
      TextField(
        controller: _search,
        autocorrect: false,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          labelText: "Username",
          helperText: "Finds your friends, and anybody by their full username",
          prefixIcon: const Icon(Icons.search),
          suffixIcon: Padding(
            padding: const EdgeInsets.all(4),
            child: TextButton(
              onPressed: _busy || words.isEmpty ? null : _find,
              child: const Text("Search"),
            ),
          ),
        ),
        onChanged: (_) => setState(() => _found = _nobody = null),
        onSubmitted: (_) => _find(),
      ),
      const SizedBox(height: 16),
      if (_found case final found?)
        Section(title: "Found", children: [_result(found, friends)])
      else if (_nobody case final name?)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Text("Nobody on Switchboard is called $name."),
        ),
      if (incoming.isNotEmpty)
        Section(
          title: "Want to be your friend",
          children: [
            for (final p in incoming)
              _person(
                p,
                buttons: [
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _drop(p, FriendList.incoming),
                    child: const Text("Decline"),
                  ),
                  FilledButton(
                    onPressed: _busy ? null : () => _add(p, byID: true),
                    child: const Text("Accept"),
                  ),
                ],
              ),
          ],
        ),
      Section(
        title: "Friends",
        children: [
          for (final p in shown) _friend(p),
          if (shown.isEmpty)
            ListTile(
              title: Text(
                friends[FriendList.friends].isEmpty
                    ? "Nobody yet. Search for a username to ask somebody."
                    : "None of your friends are called that.",
              ),
            ),
        ],
      ),
      if (outgoing.isNotEmpty)
        Section(
          title: "Waiting for an answer",
          children: [
            for (final p in outgoing)
              _person(
                p,
                buttons: [
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _drop(p, FriendList.outgoing),
                    child: const Text("Take back"),
                  ),
                ],
              ),
          ],
        ),
      if (imported.isNotEmpty)
        Section(
          title: "Friends Found In Import Data",
          children: [
            for (final p in imported)
              _person(
                p,
                note: _groupsOf(p),
                buttons: [
                  IconButton(
                    tooltip: "Remove",
                    onPressed: _busy
                        ? null
                        : () => _drop(p, FriendList.imported),
                    icon: const Icon(Icons.close),
                  ),
                  // Once it is sent, they stay here to keep their groups.
                  if (!outgoing.any((o) => o.id == p.id))
                    FilledButton(
                      onPressed: _busy ? null : () => _add(p, byID: true),
                      child: const Text("Send request"),
                    ),
                ],
              ),
          ],
        ),
      Section(
        title: "What people can see",
        children: [
          ListTile(
            leading: const Icon(Icons.shield),
            title: const Text("Permission groups"),
            subtitle: Text([for (final g in _groups) g.name].join(", ")),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(const AccessGroupsPage()),
          ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => SimplePage(
    title: "Friends",
    actions: [
      IconButton(
        tooltip: "Refresh",
        onPressed: _busy ? null : () => _do(() async => null),
        icon: const Icon(Icons.refresh),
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
      else if (_friends case final friends?)
        ..._lists(friends)
      else
        const Center(child: CircularProgressIndicator()),
    ],
  );
}

/// Which groups a friend has, and in what order.
class FriendGroupsPage extends StatefulWidget {
  final Person friend;
  final List<AccessGroup> groups;
  const FriendGroupsPage({
    super.key,
    required this.friend,
    required this.groups,
  });

  @override
  State<StatefulWidget> createState() => _FriendGroupsState();
}

class _FriendGroupsState extends State<FriendGroupsPage> {
  late final _byID = {
    for (final g in widget.groups)
      if (g.kind != AccessKind.everyone) g.id: g,
  };
  late List<String> _own = [
    for (final g in widget.friend.groups)
      if (_byID.containsKey(g)) g,
  ];
  Future<void> _saving = Future.value();

  /// Shows it at once, and goes back if the server doesn't take it.
  void _change(List<String> groups) {
    final before = _own;
    setState(() => _own = groups);
    // One after the other, so that the last one stays.
    _saving = _saving.then((_) async {
      try {
        await NetworkInterface.setFriendGroups(widget.friend.id, groups);
      } catch (e) {
        if (!mounted) return;
        if (_own == groups) setState(() => _own = before);
        showMessage(context, explain(e));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.friend.name;
    final others = [
      for (final g in _byID.values)
        if (!_own.contains(g.id)) g,
    ];
    return SimplePage(
      title: "What $name can see",
      children: [
        const Text(
          "Each group can allow something, not allow it, or leave it open. The "
          "highest group that doesn't leave it open decides. Drag to change "
          "the order.",
        ),
        const SizedBox(height: 24),
        Section(
          title: "Groups of $name",
          children: [
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: _own.length,
              onReorderItem: (from, to) {
                final groups = [..._own];
                groups.insert(to, groups.removeAt(from));
                _change(groups);
              },
              itemBuilder: (_, i) => ListTile(
                key: ValueKey(_own[i]),
                leading: ReorderableDragStartListener(
                  index: i,
                  child: const Icon(Icons.drag_handle),
                ),
                title: Text(_byID[_own[i]]!.name),
                trailing: IconButton(
                  tooltip: "Take away",
                  onPressed: () => _change([..._own]..removeAt(i)),
                  icon: const Icon(Icons.close),
                ),
              ),
            ),
            const ListTile(
              leading: Icon(Icons.public),
              title: Text("Everyone"),
              subtitle: Text("Always last"),
            ),
          ],
        ),
        if (others.isNotEmpty)
          Section(
            title: "Add a group",
            children: [
              for (final g in others)
                ListTile(
                  leading: const Icon(Icons.add),
                  title: Text(g.name),
                  onTap: () => _change([..._own, g.id]),
                ),
            ],
          ),
        FilledButton.tonalIcon(
          style: tonalStyle,
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => SharedSystemPage(
                person: ownPerson,
                groups: _own,
                note: "This is what $name sees.",
              ),
            ),
          ),
          icon: const Icon(Icons.visibility),
          label: Text("See what $name sees"),
        ),
      ],
    );
  }
}
