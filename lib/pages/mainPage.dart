import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:libacflutter/utils/colorHelpers.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/feedback.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/pages/editAlter.dart';
import 'package:switchboard/pages/elements.dart';
import 'package:switchboard/pages/navigation.dart';
import 'package:switchboard/pages/organize.dart';
import 'package:switchboard/pages/person.dart';
import 'package:switchboard/pages/profile.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/background.dart';
import 'package:switchboardd/network.dart';
import 'package:url_launcher/url_launcher_string.dart';

enum _Tab {
  alters(NavItem.alters),
  fronting(NavItem.fronting),
  history(NavItem.history),
  journal(NavItem.journal);

  const _Tab(this.item);
  final NavItem item;
  String get label => item.label;
  IconData get icon => item.icon;
}

/// Not a page: see [openFeedback].
const _feedback = "feedback";

/// Pages that both layouts lead to.
const _pages = [
  ("Friends", Icons.group, "/friends"),
  ("Settings", Icons.settings, "/settings"),
  ("Images", Icons.photo_library, "/images"),
  ("Folders", Icons.folder, "/organize"),
  ("Support Us", Icons.volunteer_activism, "/support"),
  ("Feedback", Icons.feedback, _feedback),
  ("About", Icons.info, "/about"),
  ("Privacy", Icons.privacy_tip, "/privacy"),
  ("Terms", Icons.gavel, "/tos"),
];

/// The system: who is in it, who fronts and who did.
///
/// On a phone it is a list with tabs below, made for a thumb: swipe to front,
/// hold for more. With room for it, it is a sidebar with folders, a grid and
/// the chosen alter next to it, made for a mouse: drag to sort or into a
/// folder, right click for more, and shortcuts.
class AccountPage extends StatefulWidget {
  const AccountPage({super.key});

  @override
  State<StatefulWidget> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();

  SystemData? _system;

  /// The same as [_system], for the profile that is open above this page.
  final _live = ValueNotifier<SystemData?>(null);
  String? _error;
  int _loading = 0;

  _Tab _tab = _Tab.alters;
  bool _singlet = false;

  /// The folder that is shown.
  String? _group;

  /// Where the last move between folders went: 1 is into one, -1 out of one,
  /// and 0 to somewhere else.
  int _step = 0;

  /// The alter next to the grid.
  String? _selected;

  /// Whether there is room for the alter next to the grid.
  bool _wide = false;

  /// Makes a new navigation bar when it changes.
  int _bars = 0;

  /// Sorting by hand, on a phone.
  bool _arranging = false;

  AlterSort get _sort => AlterSort.of(MemoryState.A.alterSort);

  @override
  void initState() {
    super.initState();
    systemChanged.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    systemChanged.removeListener(_load);
    _live.dispose();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// What is shown stays until there is something newer, or it would flicker.
  Future<void> _load() async {
    final turn = ++_loading;
    try {
      final singlet = await getSingletMode();
      final system = await SystemData.load(
        history:
            _tab == _Tab.history ||
            _sort == AlterSort.recent ||
            _sort == AlterSort.most,
      );
      if (!mounted || turn != _loading) return;
      setState(() {
        _singlet = singlet;
        _system = _live.value = system;
        _error = null;
        if (system.organization.find(_group) == null) _moveTo(null);
        if (singlet) _tab = _Tab.alters;
      });
    } catch (e) {
      if (!mounted || turn != _loading) return;
      if (_system != null) {
        showMessage(context, explain(e));
      } else {
        setState(() => _error = explain(e));
      }
    }
  }

  Future<void> _refresh() async {
    NetworkCaches.registry.clear();
    await _load();
  }

  /// Does something that changes the system, which then loads anew.
  Future<void> _do(Future<S2CLazyResponse> Function() action) async {
    try {
      final reply = await action();
      if (!reply.success) {
        throw Exception("That didn't work (${reply.reason}).");
      }
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
      unawaited(_refresh());
    }
  }

  /// Answers what the page did.
  Future<Object?> _open(String route, {Object? arguments}) async {
    if (route == _feedback) {
      await openFeedback(context);
      return null;
    }
    pageChanged();
    final result = await Navigator.pushNamed(
      context,
      route,
      arguments: arguments,
    );
    pageChanged();
    // Settings may have changed how things look.
    if (mounted) unawaited(_load());
    return result;
  }

  /// After saving, the alter is shown. [viewing] says that its profile is what
  /// the editor opens from. False if it was deleted.
  Future<bool> _edit(Alter alter, {bool viewing = false}) async {
    final result = await _open(
      "/editAlter",
      arguments: EditAlterArguments(
        instance: alter,
        onSaved: (editor, saved) {
          final id = saved.id.toString();
          _takeOver(saved);
          if (viewing || _wide) {
            if (_wide) setState(() => _selected = id);
            Navigator.pop(editor, true);
          } else {
            Navigator.pushReplacement(editor, _profile(id), result: true);
          }
        },
      ),
    );
    return result != false;
  }

  /// Shows what was saved right away. The server is asked soon after.
  void _takeOver(Alter saved) {
    final system = _system;
    if (system == null) return;
    final i = system.alters.indexWhere(
      (a) => a.id.toString() == saved.id.toString(),
    );
    setState(() {
      _system = _live.value = system.withAlters([
        for (final (n, a) in system.alters.indexed) n == i ? saved : a,
        if (i < 0) saved,
      ]);
    });
  }

  Future<void> _add() async {
    try {
      final made = await NetworkInterface.makeNewAlter(
        _singlet ? "Profile" : "New alter",
      );
      if (!made.success) throw Exception("Not added (${made.reason}).");
      final id = made.data!.id.toString();
      final group = _system?.organization.find(_group);
      if (group != null) await setInGroup(group, id, true);
      if (mounted) await _edit(made.data!);
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
  }

  Future<void> _delete(Alter alter) async {
    if (await confirm(
      context,
      title: "Delete ${alter.name}?",
      text: "This also deletes when they fronted. It can't be undone.",
      button: "Delete",
    )) {
      await _do(() => NetworkInterface.deleteAlter(alter.id.toString()));
    }
  }

  bool _fronts(Alter alter) =>
      _system!.fronting.containsKey(alter.id.toString());

  Future<void> _toggleFront(Alter alter) {
    HapticFeedback.mediumImpact();
    final id = alter.id.toString();
    return _do(
      () async => _fronts(alter)
          ? await NetworkInterface.unfrontFronter(id)
          : await NetworkInterface.setFronting(id),
    );
  }

  void _setSort(AlterSort sort) {
    MemoryState.A.alterSort = sort.name;
    setAppSettings();
    setState(() {});
    _load();
  }

  // --------------------------------------------------------------- browsing

  ListOptions get _options => ListOptions.chosen();

  /// Changes the folder, and remembers which way that was, for [_slide].
  void _moveTo(String? group) {
    if (group == _group) return;
    bool above(String? top, String? id) =>
        top == null ||
        (_system?.organization.path(id).any((g) => g.id == top) ?? false);
    _step = above(_group, group)
        ? 1
        : above(group, _group)
        ? -1
        : 0;
    _group = group;
  }

  /// Slides what is in one folder away while that of the next comes in: from
  /// the right on the way in, and from the left on the way out.
  Widget _slide(Widget child) {
    final here = ValueKey(_group);
    final step = _step.toDouble();
    return ClipRect(
      // Other tabs come right away.
      key: ValueKey(_tab),
      child: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 280),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) => Stack(
          fit: StackFit.expand,
          children: [
            for (final p in previous) IgnorePointer(child: p),
            ?current,
          ],
        ),
        transitionBuilder: (child, animation) => FadeTransition(
          // The old one is nearly gone when the new one shows, or their texts
          // would be on top of each other.
          opacity: animation.drive(CurveTween(curve: const Interval(.4, 1))),
          child: SlideTransition(
            position: Tween(
              begin: Offset((child.key == here ? step : -step) * .35, 0),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        child: KeyedSubtree(key: here, child: child),
      ),
    );
  }

  /// Goes into a folder, or to the top.
  void _enter(String? group) => setState(() {
    _moveTo(group);
    _arranging = false;
    // What was searched for is found now.
    _search.clear();
  });

  /// Whether there is somewhere to go back to from here.
  bool get _inFolder =>
      _tab == _Tab.alters && _group != null && _options.folders;

  /// The folder that this one is in, or null at the top.
  AlterGroup? get _above {
    final path = _system?.organization.path(_group) ?? const [];
    return path.length > 1 ? path[path.length - 2] : null;
  }

  void _up() => _enter(_above?.id);

  /// Out of this folder. It is the first in the list, above everything.
  Widget _upTile() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: UpTile(to: _above?.name ?? "Everyone", onTap: _up),
  );

  /// Where in the folders this is, to go back to any of them. Phones have
  /// [_upTile] instead of [arrow].
  Widget _path({bool arrow = false}) {
    final all = _system!.organization;
    if (all.folders.isEmpty) return const SizedBox();
    final path = all.path(_group);
    Widget step(IconData icon, Color? color, String text, String? id) {
      final here = id == _group;
      return TextButton.icon(
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          foregroundColor: Theme.of(context).colorScheme.onSurface,
          disabledForegroundColor: Theme.of(context).colorScheme.onSurface,
        ),
        onPressed: here ? null : () => _enter(id),
        icon: Icon(icon, size: 18, color: color),
        label: Text(
          text,
          style: here ? const TextStyle(fontWeight: FontWeight.bold) : null,
        ),
      );
    }

    return Semantics(
      label: "Where you are",
      container: true,
      explicitChildNodes: true,
      child: SizedBox(
        height: 44,
        child: AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 200),
          child: Align(
            key: ValueKey(_group),
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
              // The end of a long path is what matters.
              scrollDirection: Axis.horizontal,
              reverse: true,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  if (arrow && path.isNotEmpty)
                    IconButton(
                      tooltip: "Up a level",
                      visualDensity: VisualDensity.compact,
                      onPressed: _up,
                      icon: const Icon(Icons.arrow_back),
                    ),
                  step(Icons.home, null, "Everyone", null),
                  for (final g in path) ...[
                    const Icon(Icons.chevron_right, size: 18),
                    step(Icons.folder, groupColor(g), g.name, g.id),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// A folder in the list. Alters can be dropped on it.
  Widget _groupTile(AlterGroup g) => _dropOn(
    g,
    (over) => GroupTile(
      group: g,
      folders: _system!.organization.inside(g.id).length,
      over: over,
      onTap: () => _enter(g.id),
    ),
  );

  Widget _dropOn(AlterGroup g, Widget Function(bool over) child) =>
      DragTarget<Alter>(
        onWillAcceptWithDetails: (d) =>
            !g.alters.contains(d.data.id.toString()),
        onAcceptWithDetails: (d) async {
          try {
            await setInGroup(g, d.data.id.toString(), true);
            if (mounted) showMessage(context, "${d.data.name} is in ${g.name}");
          } catch (e) {
            if (mounted) showMessage(context, explain(e));
          }
        },
        builder: (_, over, _) => child(over.isNotEmpty),
      );

  // ---------------------------------------------------------------- sorting

  /// Everyone in this place in its own order, whatever the list shows.
  List<Alter> get _inOrder =>
      _system!.show(group: _group, below: !_options.folders);

  /// Whether the order of this place can be changed: only if it is what is
  /// shown, and nobody is from a folder below.
  bool get _canArrange {
    if (_singlet ||
        _tab != _Tab.alters ||
        _sort != AlterSort.custom ||
        _search.text.trim().isNotEmpty) {
      return false;
    }
    final group = _system!.organization.find(_group);
    return _inOrder.length ==
        (group == null ? _system!.alters.length : group.alters.length);
  }

  Future<void> _arrange(int from, int to) async {
    if (from == to) return;
    final ids = [for (final a in _inOrder) a.id.toString()];
    ids.insert(to, ids.removeAt(from));
    final group = _system!.organization.find(_group);
    // Shown right away, and again once the server has it.
    setState(() {
      final byId = {for (final a in _system!.alters) a.id.toString(): a};
      if (group == null) {
        _system!.alters.setAll(0, [for (final id in ids) byId[id]!]);
      } else {
        group.alters.setAll(0, ids);
      }
    });
    await _do(
      () => group == null
          ? NetworkInterface.orderAlters(ids)
          : NetworkInterface.setGroupAlters(group.kind, group.id, ids),
    );
  }

  // ----------------------------------------------------------------- shared

  /// Alters, and folders to go into.
  List<Object> get _shown {
    if (_singlet) return _system!.show().take(1).toList();
    if (_tab == _Tab.fronting) {
      return _system!.show(
        query: _search.text,
        sort: _sort,
        frontingOnly: true,
      );
    }
    return _system!.browse(
      group: _group,
      query: _search.text,
      sort: _sort,
      options: _options,
    );
  }

  Color? _color(Alter alter) {
    final c = _system!.color(alter);
    return c == null ? null : ColorFromList(c);
  }

  /// Shows a menu at [position], and does what is chosen.
  Future<void> _showMenu(
    Offset position,
    List<(IconData, String, Future<void> Function())> options,
  ) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final action = await showMenu<Future<void> Function()>(
      context: context,
      position: RelativeRect.fromRect(
        position & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        for (final (icon, text, action) in options)
          PopupMenuItem(
            value: action,
            child: ListTile(leading: Icon(icon), title: Text(text)),
          ),
      ],
    );
    await action?.call();
  }

  Future<void> _menu(Alter alter, Offset position) {
    final fronts = _fronts(alter);
    return _showMenu(position, [
      (
        fronts ? Icons.download : Icons.upload,
        fronts ? "Take out of front" : "Set as fronting",
        () => _toggleFront(alter),
      ),
      (Icons.more_time, "Add missing fronting time", () => _addFront(alter)),
      (Icons.edit, "Edit", () => _edit(alter)),
      (Icons.delete, "Delete alter", () => _delete(alter)),
    ]);
  }

  /// For one time that somebody fronted, or still does. [alter] is null if they
  /// were deleted.
  Future<void> _frontMenu(Fronter fronter, Alter? alter, Offset position) {
    final name = alter?.name ?? "Somebody deleted";
    return _showMenu(position, [
      if (alter != null && fronter.front.end == 0)
        (Icons.download, "Take out of front", () => _toggleFront(alter)),
      (
        Icons.schedule,
        "Correct fronting time",
        () => _correctFront(fronter, name),
      ),
      if (_tab == _Tab.history)
        (
          Icons.delete,
          "Remove from history",
          () => _removeFront(fronter, name),
        ),
      if (alter != null && _tab == _Tab.fronting)
        (Icons.edit, "Edit alter", () => _edit(alter)),
    ]);
  }

  Future<void> _correctFront(Fronter fronter, String name) async {
    final Front(:start, :end) = fronter.front;
    final times = await showDialog<(int, int?)>(
      context: context,
      builder: (_) => _FrontTimeDialog(
        name: name,
        start: start,
        end: end == 0 ? null : end,
      ),
    );
    if (times == null || times == (start, end == 0 ? null : end)) return;
    await _do(
      () => NetworkInterface.correctFront(fronter.id, times.$1, times.$2),
    );
  }

  /// Adds a time to the history that nobody wrote down.
  Future<void> _addFront(Alter alter) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final times = await showDialog<(int, int?)>(
      context: context,
      builder: (_) =>
          _FrontTimeDialog(name: alter.name, start: now - 3600, end: now),
    );
    if (times == null) return;
    await _do(() async {
      final reply = await NetworkInterface.insertFronter(
        Front(alterId: alter.id.toString(), start: times.$1, end: times.$2!),
      );
      if (reply.success && mounted) {
        showMessage(context, "Added to the history");
      }
      return reply;
    });
  }

  Future<void> _removeFront(Fronter fronter, String name) async {
    if (await confirm(
      context,
      title: "Remove from history?",
      text:
          "This time that $name fronted is forgotten"
          "${fronter.front.end == 0 ? ", and they are out of front" : ""}. "
          "It can't be undone.",
      button: "Remove",
    )) {
      await _do(() => NetworkInterface.deleteFronter(fronter.id));
    }
  }

  Widget _card(
    Alter alter, {
    void Function()? onTap,
    bool menu = true,
    Widget? trailing,
  }) {
    final fronter = _system!.fronting[alter.id.toString()];
    return AlterWidget(
      name: alter.name,
      pronouns: _system!.pronouns(alter),
      image: alter.avatarAddress,
      color: _color(alter),
      frontStart: fronter?.front.start ?? 0,
      selected: _selected == alter.id.toString(),
      onTap: onTap,
      onMenu: !menu
          ? null
          : _tab == _Tab.fronting && fronter != null
          ? (at) => _frontMenu(fronter, alter, at)
          : (at) => _menu(alter, at),
      trailing: trailing,
    );
  }

  Widget _sortButton({required bool phone}) => PopupMenuButton<void Function()>(
    tooltip: "Sort",
    icon: const Icon(Icons.sort),
    onSelected: (action) => action(),
    itemBuilder: (_) => [
      for (final sort in AlterSort.values)
        CheckedPopupMenuItem(
          value: () => _setSort(sort),
          checked: sort == _sort,
          child: Text(sort.label),
        ),
      const PopupMenuDivider(),
      if (phone)
        PopupMenuItem(
          value: () => setState(() => _arranging = true),
          enabled: _canArrange,
          child: const ListTile(
            leading: Icon(Icons.swap_vert),
            title: Text("Rearrange"),
          ),
        ),
      PopupMenuItem(
        value: () => _open("/settings/list"),
        child: const ListTile(
          leading: Icon(Icons.view_list),
          title: Text("List settings"),
        ),
      ),
    ],
  );

  /// Hides folders from the list, or shows them again.
  Widget _foldersButton() {
    final all = _system!.organization;
    if (all.folders.isEmpty) return const SizedBox();
    final hidden = MemoryState.A.foldersHidden;
    return IconButton(
      tooltip: hidden ? "Show folders" : "Hide folders",
      icon: Icon(hidden ? Icons.folder_off : Icons.folder),
      onPressed: () {
        setState(() {
          MemoryState.A.foldersHidden = !hidden;
          _moveTo(null);
        });
        setAppSettings();
      },
    );
  }

  Widget _searchField({bool short = false}) => TextField(
    controller: _search,
    focusNode: _searchFocus,
    textInputAction: TextInputAction.search,
    decoration: InputDecoration(
      hintText: short ? "Search" : "Search names, text or #folders",
      prefixIcon: const Icon(Icons.search),
      isDense: true,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(32)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(32),
        borderSide: BorderSide.none,
      ),
      suffixIcon: _search.text.isEmpty
          ? null
          : IconButton(
              tooltip: "Clear",
              onPressed: () => setState(_search.clear),
              icon: const Icon(Icons.close),
            ),
    ),
    onTapOutside: (_) => _searchFocus.unfocus(),
    onChanged: (_) => setState(() {}),
  );

  Widget _nobody() {
    if (_search.text.trim().isNotEmpty) {
      return const Notice(icon: Icons.search_off, text: "Nobody matches that.");
    }
    if (_tab == _Tab.fronting) {
      return const Notice(
        icon: Icons.person_off,
        text: "Nobody is fronting right now.",
      );
    }
    if (_group != null) {
      return const Notice(icon: Icons.folder_open, text: "Nobody is in here.");
    }
    return Notice(
      icon: Icons.people_outline,
      text: _singlet
          ? "You have no profile yet."
          : "Nobody is here yet. Add your first alter, or import your system "
                "in the account settings.",
      button: _singlet ? "Make one" : "Add an alter",
      onPressed: _add,
    );
  }

  Widget _history() {
    final past = [..._system!.history]
      ..sort((a, b) => b.front.start.compareTo(a.front.start));
    if (past.isEmpty) {
      return const Notice(icon: Icons.history, text: "Nobody fronted yet.");
    }
    final byId = {for (final a in _system!.alters) a.id.toString(): a};
    final words = MaterialLocalizations.of(context);
    DateTime at(int t) => DateTime.fromMillisecondsSinceEpoch(t * 1000);
    String time(DateTime d) => words.formatTimeOfDay(TimeOfDay.fromDateTime(d));
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
          itemCount: past.length,
          itemBuilder: (context, i) {
            final front = past[i].front;
            final start = at(front.start);
            final alter = byId[front.alterId];
            final newDay =
                i == 0 ||
                !DateUtils.isSameDay(start, at(past[i - 1].front.start));
            final end = front.end == 0 ? null : at(front.end);
            final until = end == null
                ? "now"
                : DateUtils.isSameDay(start, end)
                ? time(end)
                : "${words.formatShortMonthDay(end)}, ${time(end)}";
            final span = formatSpan(
              (front.end == 0
                      ? DateTime.now().millisecondsSinceEpoch ~/ 1000
                      : front.end) -
                  front.start,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (newDay)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
                    child: Text(
                      words.formatFullDate(start),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AlterWidget(
                    name: alter?.name ?? "Somebody deleted",
                    image: alter?.avatarAddress,
                    color: alter == null ? null : _color(alter),
                    note: "${time(start)} to $until · $span",
                    onMenu: (at) => _frontMenu(past[i], alter, at),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  static const _journal = Notice(
    icon: Icons.book_outlined,
    text: "The journal isn't ready yet.",
  );

  Widget? _notReady() {
    if (_error != null) {
      return Notice(
        icon: Icons.cloud_off,
        text: _error!,
        button: "Try again",
        onPressed: _refresh,
      );
    }
    return _system == null
        ? const Center(child: CircularProgressIndicator())
        : null;
  }

  void _goTo(_Tab tab) {
    pageChanged();
    setState(() {
      _tab = tab;
      _arranging = false;
    });
    if (tab == _Tab.history) _load();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      _wide = size.maxWidth >= 900 && !_singlet;
      return _wide ? _desktop(size.maxWidth) : _phone();
    },
  );

  // ------------------------------------------------------------------ phone

  Widget _phone() {
    final notReady = _notReady();
    final shown = notReady == null ? _shown : const <Object>[];
    final list = _tab == _Tab.alters || _tab == _Tab.fronting;
    return PopScope(
      canPop: !_arranging && !_inFolder,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        _arranging ? setState(() => _arranging = false) : _up();
      },
      child: Scaffold(
        extendBody: isGlass,
        appBar: AppBar(
          title: _arranging
              ? const Text("Drag to rearrange")
              : _tab == _Tab.alters && !_singlet
              ? _searchField(short: true)
              : Text(_singlet ? "Switchboard" : _tab.label),
          actions: [
            if (_arranging)
              TextButton(
                onPressed: () => setState(() => _arranging = false),
                child: const Text("Done"),
              )
            else if (_tab == _Tab.alters && !_singlet && notReady == null) ...[
              _foldersButton(),
              _sortButton(phone: true),
            ],
          ],
        ),
        drawer: Drawer(
          child: SafeArea(
            child: ListView(
              children: [
                _who(before: () => Navigator.pop(context)),
                const Divider(),
                if (!_singlet)
                  for (final t in _Tab.values)
                    if (!NavItem.shown.contains(t.item))
                      ListTile(
                        leading: Icon(t.icon),
                        title: Text(t.label),
                        selected: t == _tab,
                        onTap: () {
                          Navigator.pop(context);
                          _goTo(t);
                        },
                      ),
                for (final (text, icon, route) in _pages)
                  ListTile(
                    leading: Icon(icon),
                    title: Text(text),
                    onTap: () {
                      Navigator.pop(context);
                      _open(route);
                    },
                  ),
                _source(),
              ],
            ),
          ),
        ),
        floatingActionButton:
            _tab == _Tab.alters &&
                !_arranging &&
                notReady == null &&
                (shown.isNotEmpty || _inFolder) &&
                !_singlet
            ? FloatingButton(
                tooltip: "Add an alter",
                onPressed: _add,
                icon: const Icon(Icons.add),
              )
            : null,
        bottomNavigationBar: _singlet ? null : _bottomBar(),
        body: BesideCamera(
          child:
              notReady ??
              switch (_tab) {
                _Tab.history => _history(),
                _Tab.journal => _journal,
                _ => Column(
                  children: [
                    if (list && _tab == _Tab.alters && !_singlet && !_arranging)
                      if (MemoryState.A.foldersHidden)
                        // Only if a folder was chosen when there was a sidebar.
                        _group == null ? const SizedBox() : _path()
                      else
                        _options.folders ? _path() : _chips(),
                    Expanded(
                      child: _arranging && _canArrange
                          ? _arrangeList(_inOrder)
                          : _slide(_swipeList(shown)),
                    ),
                  ],
                ),
              },
        ),
      ),
    );
  }

  /// Null if there is none.
  Widget? _bottomBar() {
    final items = NavItem.shown;
    if (items.isEmpty) return null;
    Future<void> go(int i) async {
      final item = items[i];
      if (item.route case final route?) {
        await _open(route);
        // The bar went along to it, but this page didn't.
        if (mounted) setState(() => _bars++);
      } else {
        _goTo(_Tab.values.firstWhere((t) => t.item == item));
      }
    }

    final at = items.indexOf(_tab.item);
    return BottomBar(
      key: ValueKey((_bars, items.length)),
      items: [for (final t in items) (t.label, t.icon)],
      // What the menu opened may not be on the bar.
      selected: at < 0 ? null : at,
      onTap: go,
    );
  }

  /// Folders to look into, in a row to swipe through.
  Widget _chips() {
    final all = _system!.organization;
    if (all.folders.isEmpty) return const SizedBox();
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          for (final g in [null, for (final (f, _) in all.tree()) f])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Tag(
                g?.name ?? "Everyone",
                icon: g == null ? null : Icons.folder,
                iconColor: g == null ? null : groupColor(g),
                checkmark: false,
                selected: _group == g?.id,
                onTap: () => setState(() => _moveTo(g?.id)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _swipeList(List<Object> shown) {
    // Made here, as this list stays for a moment when another folder opens.
    final up = _inFolder ? _upTile() : null;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: shown.isEmpty
          ? ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 140),
              children: [?up, const SizedBox(height: 80), _nobody()],
            )
          : ListView.builder(
              // Where it was scrolled to is still there on the way back.
              key: PageStorageKey("$_tab $_group"),
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 140),
              itemCount: shown.length + (up == null ? 0 : 1),
              itemBuilder: (context, i) {
                if (up != null) {
                  if (i == 0) return up;
                  i--;
                }
                final item = shown[i];
                if (item is AlterGroup) {
                  return Padding(
                    key: ValueKey(item.id),
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: _groupTile(item),
                  );
                }
                final alter = item as Alter;
                final fronts = _fronts(alter);
                Widget hint(Alignment side, IconData icon, String text) =>
                    Align(
                      alignment: side,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 8,
                          children: [Icon(icon), Text(text)],
                        ),
                      ),
                    );
                return Padding(
                  padding: EdgeInsets.symmetric(vertical: fronts ? 10 : 5),
                  child: Dismissible(
                    key: ValueKey(alter.id.toString()),
                    // Right to front out, left to front in.
                    direction: fronts
                        ? DismissDirection.startToEnd
                        : DismissDirection.endToStart,
                    background: hint(
                      fronts ? Alignment.centerLeft : Alignment.centerRight,
                      fronts ? Icons.download : Icons.upload,
                      fronts ? "Take out of front" : "Set as fronting",
                    ),
                    confirmDismiss: (_) async {
                      await _toggleFront(alter);
                      return false;
                    },
                    child: _card(alter, onTap: () => _showProfile(alter)),
                  ),
                );
              },
            ),
    );
  }

  Widget _arrangeList(List<Alter> shown) => ReorderableListView.builder(
    buildDefaultDragHandles: false,
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 140),
    itemCount: shown.length,
    onReorderItem: _arrange,
    itemBuilder: (_, i) => ReorderableDragStartListener(
      key: ValueKey(shown[i].id.toString()),
      index: i,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: _fronts(shown[i]) ? 10 : 5),
        child: _card(
          shown[i],
          menu: false,
          trailing: const Padding(
            padding: EdgeInsets.all(16),
            child: Icon(Icons.drag_handle),
          ),
        ),
      ),
    ),
  );

  Future<void> _showProfile(Alter alter) =>
      Navigator.push(context, _profile(alter.id.toString()));

  /// The page about an alter. It keeps up with changes.
  Route<void> _profile(String id) => MaterialPageRoute(
    builder: (page) => ValueListenableBuilder(
      valueListenable: _live,
      builder: (_, system, _) {
        final alter = system?.alters
            .where((a) => a.id.toString() == id)
            .firstOrNull;
        if (alter == null) {
          return const SimplePage(
            title: "",
            children: [
              Notice(icon: Icons.person_off, text: "This alter is gone."),
            ],
          );
        }
        return SimplePage(
          title: "",
          background: alter.shownBackground,
          actions: [
            IconButton(
              tooltip: "Edit",
              onPressed: () async {
                if (!await _edit(alter, viewing: true) && page.mounted) {
                  Navigator.pop(page);
                }
              },
              icon: const Icon(Icons.edit),
            ),
          ],
          children: [
            AlterProfile(
              alter: alter,
              system: system!,
              actions: _frontButton(alter, then: () => Navigator.pop(page)),
            ),
          ],
        );
      },
    ),
  );

  Widget _frontButton(Alter alter, {void Function()? then}) =>
      FilledButton.tonalIcon(
        style: tonalStyle,
        onPressed: () {
          _toggleFront(alter);
          then?.call();
        },
        icon: Icon(_fronts(alter) ? Icons.download : Icons.upload),
        label: Text(_fronts(alter) ? "Take out of front" : "Set as fronting"),
      );

  Widget _who({void Function()? before}) => ListTile(
    leading: const OwnImage(size: 36),
    title: const AccountName(),
    subtitle: const Text("Account"),
    onTap: () {
      before?.call();
      _open("/settings/account");
    },
  );

  Widget _source() => ListTile(
    leading: const Icon(Icons.code),
    title: const Text("Source code"),
    onTap: () => launchUrlString("https://git.zontreck.com/Astara/Switchboard"),
  );

  // ---------------------------------------------------------------- desktop

  Widget _desktop(double width) {
    final notReady = _notReady();
    final shown = notReady == null ? _shown : const <Object>[];
    final selected = notReady != null || _tab == _Tab.history
        ? null
        : _system!.alters
              .where((a) => a.id.toString() == _selected)
              .firstOrNull;
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    SingleActivator key(LogicalKeyboardKey k) =>
        SingleActivator(k, meta: mac, control: !mac);
    return CallbackShortcuts(
      bindings: {
        key(LogicalKeyboardKey.keyF): () {
          if (_tab != _Tab.alters) _goTo(_Tab.alters);
          _searchFocus.requestFocus();
        },
        key(LogicalKeyboardKey.keyN): _add,
        key(LogicalKeyboardKey.keyR): _refresh,
        key(LogicalKeyboardKey.comma): () => _open("/settings"),
        for (final (i, k) in const [
          LogicalKeyboardKey.digit1,
          LogicalKeyboardKey.digit2,
          LogicalKeyboardKey.digit3,
          LogicalKeyboardKey.digit4,
        ].indexed)
          key(k): () => _goTo(_Tab.values[i]),
        if (_selected != null)
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              setState(() => _selected = null)
        else if (_inFolder)
          const SingleActivator(LogicalKeyboardKey.escape): _up,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: 260, child: _sidebar()),
                Expanded(
                  child: Column(
                    children: [
                      _toolbar(notReady == null),
                      if (notReady == null &&
                          _tab == _Tab.alters &&
                          _options.folders)
                        _path(arrow: true),
                      Expanded(
                        child:
                            notReady ??
                            switch (_tab) {
                              _Tab.history => _history(),
                              _Tab.journal => _journal,
                              _ => _slide(_grid(shown)),
                            },
                      ),
                    ],
                  ),
                ),
                if (selected != null)
                  SizedBox(
                    width: width >= 1300 ? 420 : 340,
                    child: _detail(selected),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolbar(bool ready) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    child: LayoutBuilder(
      builder: (context, size) {
        // Next to a profile there may be little left.
        final tight = size.maxWidth < 400;
        return Row(
          spacing: tight ? 2 : 8,
          children: [
            Expanded(
              child: _tab == _Tab.alters
                  ? _searchField(short: tight)
                  : Text(
                      _tab.label,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
            ),
            if (_tab == _Tab.alters && ready) ...[
              if (!tight) _foldersButton(),
              _sortButton(phone: false),
              if (tight)
                IconButton.filled(
                  style: isGlass ? glassButton(glassAccent) : null,
                  tooltip: "New alter",
                  onPressed: _add,
                  icon: const Icon(Icons.add),
                )
              else
                FilledButton.icon(
                  onPressed: _add,
                  icon: const Icon(Icons.add),
                  label: const Text("New alter"),
                ),
            ],
            if (!tight)
              IconButton(
                tooltip: "Refresh",
                onPressed: _refresh,
                icon: const Icon(Icons.refresh),
              ),
          ],
        );
      },
    ),
  );

  Widget _sidebar() {
    final all = _system?.organization ?? Organization();
    final theme = Theme.of(context);
    Widget item({
      required IconData icon,
      required String text,
      required bool selected,
      required void Function() onTap,
      Color? color,
      double indent = 0,
      String? count,
    }) => Padding(
      padding: EdgeInsets.only(left: indent),
      child: ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        selected: selected,
        selectedTileColor: theme.colorScheme.primary.withValues(alpha: .18),
        selectedColor: getNavSelColor(),
        leading: Icon(icon, size: 20, color: color),
        title: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: count == null ? null : Text(count),
        onTap: onTap,
      ),
    );
    Widget title(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 4, 4),
      child: Row(
        children: [
          Expanded(child: Text(text, style: theme.textTheme.labelMedium)),
          IconButton(
            tooltip: "Edit folders",
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            onPressed: () => _open("/organize"),
            icon: const Icon(Icons.edit_note),
          ),
        ],
      ),
    );
    // Alters can be dropped on a folder to put them there.
    Widget group(AlterGroup g, [int depth = 0]) => _dropOn(
      g,
      (over) => item(
        icon: Icons.folder,
        color: groupColor(g),
        text: g.name,
        indent: 14.0 * depth,
        count: "${g.alters.length}",
        selected: over || _tab == _Tab.alters && _group == g.id,
        onTap: () {
          _goTo(_Tab.alters);
          setState(() => _moveTo(g.id));
        },
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 0, 12),
      child: Panel(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      "Switchboard",
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  for (final t in _Tab.values)
                    item(
                      icon: t.icon,
                      text: t.label,
                      count: t == _Tab.fronting && _system != null
                          ? "${_system!.fronting.length}"
                          : null,
                      selected:
                          _tab == t && (t != _Tab.alters || _group == null),
                      onTap: () {
                        _goTo(t);
                        setState(() => _moveTo(null));
                      },
                    ),
                  title("FOLDERS"),
                  for (final (f, depth) in all.tree()) group(f, depth),
                ],
              ),
            ),
            const Divider(),
            item(
              icon: Icons.group,
              text: "Friends",
              selected: false,
              onTap: () => _open("/friends"),
            ),
            item(
              icon: Icons.photo_library,
              text: "Images",
              selected: false,
              onTap: () => _open("/images"),
            ),
            item(
              icon: Icons.settings,
              text: "Settings",
              selected: false,
              onTap: () => _open("/settings"),
            ),
            Row(
              children: [
                Expanded(child: _who()),
                PopupMenuButton<String>(
                  tooltip: "More",
                  onSelected: _open,
                  itemBuilder: (_) => [
                    for (final (text, icon, route) in _pages.skip(4))
                      PopupMenuItem(
                        value: route,
                        child: ListTile(leading: Icon(icon), title: Text(text)),
                      ),
                    PopupMenuItem(
                      padding: EdgeInsets.zero,
                      enabled: false,
                      child: _source(),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _grid(List<Object> shown) {
    if (shown.isEmpty) return _nobody();
    final arrange = _canArrange;
    return GridView.builder(
      key: PageStorageKey("$_tab $_group"),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 380,
        mainAxisExtent: 96,
        mainAxisSpacing: 20,
        crossAxisSpacing: 20,
      ),
      itemCount: shown.length,
      itemBuilder: (context, i) {
        final item = shown[i];
        if (item is AlterGroup) return _groupTile(item);
        final alter = item as Alter;
        final id = alter.id.toString();
        final card = _card(
          alter,
          onTap: () => setState(() => _selected = _selected == id ? null : id),
        );
        final ghost = Material(
          type: MaterialType.transparency,
          child: Opacity(
            opacity: .85,
            child: Chip(
              avatar: AlterImage(address: alter.avatarAddress, size: 24),
              label: Text(alter.name),
            ),
          ),
        );
        // With a finger, a drag right away would keep one from scrolling.
        final touch = Capabilities.isMobile;
        final draggable = touch
            ? LongPressDraggable<Alter>(
                data: alter,
                feedback: ghost,
                dragAnchorStrategy: pointerDragAnchorStrategy,
                child: card,
              )
            : Draggable<Alter>(
                data: alter,
                feedback: ghost,
                dragAnchorStrategy: pointerDragAnchorStrategy,
                child: card,
              );
        return DragTarget<Alter>(
          onWillAcceptWithDetails: (d) => arrange && d.data.id.toString() != id,
          onAcceptWithDetails: (d) {
            final all = [for (final a in _inOrder) a.id.toString()];
            final from = all.indexOf(d.data.id.toString());
            final to = all.indexOf(id);
            if (from >= 0 && to >= 0) _arrange(from, to);
          },
          builder: (_, over, _) => AnimatedScale(
            scale: over.isEmpty ? 1 : .94,
            duration: const Duration(milliseconds: 120),
            child: draggable,
          ),
        );
      },
    );
  }

  Widget _detail(Alter alter) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 12, 12, 12),
    child: _DetailPanel(
      background: alter.shownBackground,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              const Spacer(),
              IconButton(
                tooltip: "Close",
                onPressed: () => setState(() => _selected = null),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          AlterProfile(
            alter: alter,
            system: _system!,
            actions: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _frontButton(alter),
                OutlinedButton.icon(
                  onPressed: () => _edit(alter),
                  icon: const Icon(Icons.edit),
                  label: const Text("Edit"),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Asks when somebody fronted. Answers with Unix times.
class _FrontTimeDialog extends StatefulWidget {
  final String name;
  final int start;

  /// Null if they still do.
  final int? end;
  const _FrontTimeDialog({
    required this.name,
    required this.start,
    required this.end,
  });

  @override
  State<StatefulWidget> createState() => _FrontTimeState();
}

class _FrontTimeState extends State<_FrontTimeDialog> {
  static DateTime _at(int time) =>
      DateTime.fromMillisecondsSinceEpoch(time * 1000);
  static int _unix(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

  late DateTime _start = _at(widget.start);
  late DateTime? _end = widget.end == null ? null : _at(widget.end!);

  Future<void> _pickDay(DateTime from, void Function(DateTime) set) async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: from.isAfter(now) ? now : from,
      firstDate: DateTime(1970, 1, 2),
      lastDate: now,
    );
    if (day == null || !mounted) return;
    setState(
      () => set(DateTime(day.year, day.month, day.day, from.hour, from.minute)),
    );
  }

  Future<void> _pickTime(DateTime from, void Function(DateTime) set) async {
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(from),
    );
    if (time == null || !mounted) return;
    setState(
      () => set(
        DateTime(from.year, from.month, from.day, time.hour, time.minute),
      ),
    );
  }

  List<Widget> _tiles(
    String title,
    DateTime value,
    void Function(DateTime) set,
  ) {
    final words = MaterialLocalizations.of(context);
    return [
      ListTile(
        leading: const Icon(Icons.event),
        title: Text("$title day"),
        subtitle: Text(words.formatFullDate(value)),
        onTap: () => _pickDay(value, set),
      ),
      ListTile(
        leading: const Icon(Icons.schedule),
        title: Text("$title time"),
        subtitle: Text(words.formatTimeOfDay(TimeOfDay.fromDateTime(value))),
        onTap: () => _pickTime(value, set),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final end = _end;
    final wrong = _start.isAfter(now) || (end?.isAfter(now) ?? false)
        ? "This is in the future"
        : end != null && end.isBefore(_start)
        ? "The end is before the start"
        : null;
    final span = formatSpan((end ?? now).difference(_start).inSeconds);
    return AlertDialog(
      title: Text(
        end == null
            ? "Since when has ${widget.name} been fronting?"
            : "When did ${widget.name} front?",
      ),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ..._tiles("Start", _start, (v) => _start = v),
            if (end != null) ..._tiles("End", end, (v) => _end = v),
            const SizedBox(height: 8),
            Text(
              wrong ??
                  (end == null ? "Fronting for $span" : "Fronted for $span"),
              style: wrong == null
                  ? null
                  : TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text("Cancel"),
        ),
        FilledButton(
          onPressed: wrong != null
              ? null
              : () => Navigator.pop(context, (
                  _unix(_start),
                  end == null ? null : _unix(end),
                )),
          child: const Text("Save"),
        ),
      ],
    );
  }
}

/// The panel at the side with an alter, in front of their own background if
/// they have one.
class _DetailPanel extends StatelessWidget {
  final Background? background;
  final Widget child;
  const _DetailPanel({required this.background, required this.child});

  @override
  Widget build(BuildContext context) => background == null
      ? Panel(padding: EdgeInsets.zero, child: child)
      : DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(RADIUS),
            border: isGlass ? Border.all(color: Colors.white24) : null,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(RADIUS),
            child: PageBackground(
              background: background,
              child: Material(type: MaterialType.transparency, child: child),
            ),
          ),
        );
}
