import 'package:libacflutter/utils/colorHelpers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/friends.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/elements.dart';
import 'package:switchboard/pages/person.dart';
import 'package:switchboard/pages/profile.dart';
import 'package:switchboard/pages/settings_categories/notifications.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/background.dart';

/// The profile of somebody, as far as they show it. With [groups], it is one's
/// own, as somebody with these sees it.
class SharedSystemPage extends StatefulWidget {
  final Person person;
  final List<String>? groups;

  /// At the top, such as for whom this is.
  final String? note;
  const SharedSystemPage({
    super.key,
    required this.person,
    this.groups,
    this.note,
  });

  @override
  State<StatefulWidget> createState() => _SharedSystemState();
}

class _SharedSystemState extends State<SharedSystemPage> {
  /// Also for the page with the alters, which can load it again.
  final _shared = ValueNotifier<SharedSystem?>(null);
  String? _error;

  @override
  void initState() {
    super.initState();
    _shared.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _shared.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final shared = await NetworkInterface.getShared(
        widget.person.id,
        groups: widget.groups,
      );
      if (!mounted) return;
      _error = null;
      _shared.value = shared;
    } catch (e) {
      if (!mounted) return;
      if (_shared.value != null) {
        showMessage(context, explain(e));
      } else {
        setState(() => _error = explain(e));
      }
    }
  }

  void _open({required bool fronting}) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => _SharedAltersPage(
        shared: _shared,
        preview: widget.groups != null,
        fronting: fronting,
        reload: _load,
      ),
    ),
  );

  /// The first few of them.
  static String _names(List<Alter> alters) {
    const most = 3;
    final names = alters.take(most).map((a) => a.name).join(", ");
    return alters.length > most
        ? "$names and ${alters.length - most} more"
        : names;
  }

  @override
  Widget build(BuildContext context) {
    final shared = _shared.value;
    if (shared == null) {
      return SimplePage(
        title: widget.person.name,
        children: [
          if (_error != null)
            Notice(
              icon: Icons.cloud_off,
              text: _error!,
              button: "Try again",
              onPressed: _load,
            )
          else
            const Center(child: CircularProgressIndicator()),
        ],
      );
    }
    final system = shared.system;
    final fronting = _fronting(system);
    final count = shared.count;
    final preview = widget.groups != null;
    const go = Icon(Icons.chevron_right);
    return SimplePage(
      title: "Profile",
      background: _background(shared, preview),
      actions: [
        IconButton(
          tooltip: "Refresh",
          onPressed: _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
      children: [
        if (widget.note case final note?)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(note, textAlign: TextAlign.center),
          ),
        Center(child: PersonImage.of(shared.id, name: shared.name, size: 104)),
        const SizedBox(height: 12),
        DefaultTextStyle.merge(
          style: Theme.of(context).textTheme.headlineSmall,
          textAlign: TextAlign.center,
          child: PersonName(shared.name, employee: shared.employee),
        ),
        if (count != null)
          Text(howMany(count, "alter"), textAlign: TextAlign.center),
        const SizedBox(height: 24),
        if (shared.bio case final bio?)
          Section(
            title: "About",
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                child: MarkdownText(bio),
              ),
            ],
          ),
        if (widget.person.hearFront != null)
          Section(
            title: "Notifications",
            children: [FrontNewsToggles(friend: widget.person)],
          ),
        Section(
          title: "System",
          children: [
            ListTile(
              leading: const Icon(Icons.person_pin),
              title: const Text("Who's fronting"),
              subtitle: Text(
                fronting.isEmpty
                    ? preview
                          ? "Nobody that they can see"
                          : "Nobody that you can see"
                    : _names(fronting),
              ),
              trailing: go,
              onTap: () => _open(fronting: true),
            ),
            ListTile(
              leading: const Icon(Icons.people),
              title: const Text("View alters"),
              subtitle: system.alters.isEmpty
                  ? Text(
                      preview
                          ? "They see no alters"
                          : "${shared.name} doesn't show you any",
                    )
                  : null,
              trailing: go,
              onTap: () => _open(fronting: false),
            ),
          ],
        ),
      ],
    );
  }
}

/// Without one, it is one's own; but a preview mustn't look as if others saw
/// that.
Background? _background(SharedSystem shared, bool preview) =>
    shared.background ?? (preview ? usualBackground : null);

/// Only those whose fronting is shown.
List<Alter> _fronting(SystemData system) => [
  for (final a in system.alters)
    if (system.fronting.containsKey(a.id.toString())) a,
];

/// The alters of somebody that are shown, or only those who front.
class _SharedAltersPage extends StatefulWidget {
  final ValueNotifier<SharedSystem?> shared;
  final bool preview;
  final bool fronting;
  final Future<void> Function() reload;
  const _SharedAltersPage({
    required this.shared,
    required this.preview,
    required this.fronting,
    required this.reload,
  });

  @override
  State<StatefulWidget> createState() => _SharedAltersState();
}

class _SharedAltersState extends State<_SharedAltersPage> {
  String _query = "";

  void _show(Alter alter, SharedSystem shared) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => SimplePage(
        title: alter.name,
        background:
            alter.shownBackground ?? _background(shared, widget.preview),
        children: [AlterProfile(alter: alter, system: shared.system)],
      ),
    ),
  );

  Widget _alter(Alter alter, SharedSystem shared) {
    final system = shared.system;
    final color = system.color(alter);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AlterWidget(
        name: alter.name,
        pronouns: system.pronouns(alter),
        image: alter.avatarAddress,
        color: color == null ? null : ColorFromList(color),
        frontStart: system.fronting[alter.id.toString()]?.front.start ?? 0,
        onTap: () => _show(alter, shared),
      ),
    );
  }

  /// What is said if the list is empty.
  String _nobody(SharedSystem shared) {
    if (widget.fronting) {
      return widget.preview
          ? "They see nobody fronting."
          : "Nobody that you can see is fronting.";
    }
    if (shared.system.alters.isNotEmpty) return "Nobody here is called that.";
    return widget.preview
        ? "They see no alters."
        : "${shared.name} doesn't show you any alters.";
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.shared,
    builder: (context, value, _) {
      final shared = value!;
      final system = shared.system;
      final words = _query.trim().toLowerCase();
      bool found(Alter a) =>
          words.isEmpty ||
          (!shared.nameless.contains(a.id.toString()) &&
              a.name.toLowerCase().contains(words));
      final fronting = _fronting(system).where(found).toList();
      final others = [
        if (!widget.fronting)
          for (final a in system.alters)
            if (found(a) && !system.fronting.containsKey(a.id.toString())) a,
      ];
      // Whoever fronts comes first. Without anybody, nothing is said about it,
      // as it may only not be shown.
      final list = <Object>[
        if (fronting.isNotEmpty && !widget.fronting) "Fronting",
        ...fronting,
        if (fronting.isNotEmpty && others.isNotEmpty) "Other alters",
        ...others,
      ];
      return PageBackground(
        background: _background(shared, widget.preview),
        child: Scaffold(
          appBar: AppBar(
            title: Text(widget.fronting ? "Who's fronting" : "Alters"),
          ),
          body: BesideCamera(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: RefreshIndicator(
                  onRefresh: widget.reload,
                  child: ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                    itemCount: list.length + 1,
                    itemBuilder: (_, i) => i > 0
                        ? switch (list[i - 1]) {
                            final Alter a => _alter(a, shared),
                            final title => Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                              child: Text(
                                "$title",
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                          }
                        : Column(
                            children: [
                              if (widget.fronting)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 16),
                                  child: Text(
                                    widget.preview
                                        ? "Alters whose fronting they may not "
                                              "see aren't listed."
                                        : "Alters whose fronting you may not "
                                              "see aren't listed.",
                                    textAlign: TextAlign.center,
                                  ),
                                )
                              else if (system.alters.length > 5)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 16),
                                  child: TextField(
                                    decoration: const InputDecoration(
                                      labelText: "Search",
                                      prefixIcon: Icon(Icons.search),
                                    ),
                                    onChanged: (v) =>
                                        setState(() => _query = v),
                                  ),
                                ),
                              if (list.isEmpty)
                                Notice(
                                  icon: widget.fronting
                                      ? Icons.person_off
                                      : Icons.visibility_off,
                                  text: _nobody(shared),
                                ),
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
