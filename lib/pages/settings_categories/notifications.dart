import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:switchboard/dart/friends.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/push.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';

/// What comes as notifications. For all phones of the account, so it can also be
/// changed on a computer.
class NotificationSettings extends StatefulWidget {
  const NotificationSettings({super.key});

  @override
  State<StatefulWidget> createState() => _NotificationState();
}

class _NotificationState extends State<NotificationSettings> {
  late final AppLifecycleListener _lifecycle;
  PushInfo? _info;
  bool _allowed = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    // They may come back from the phone's settings.
    _lifecycle = AppLifecycleListener(onResume: _load);
    _load();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      _allowed = await Push.A.allowed();
      _info = await NetworkInterface.getPush();
      _error = null;
    } catch (e) {
      _error = explain(e);
    }
    if (mounted) setState(() {});
    if (_info?.available != true || !_allowed || Push.A.signedUp) return;
    // This may ask for permission.
    await Push.A.signUp();
    _allowed = await Push.A.allowed();
    if (mounted) setState(() {});
  }

  Future<void> _turn(PushTopic topic, bool on) async {
    void show(bool on) => setState(() => _info = _info!.turned(topic, on));
    show(on);
    try {
      await NetworkInterface.setPush(topic, on);
    } catch (e) {
      if (!mounted) return;
      show(!on);
      showMessage(context, explain(e));
    }
  }

  Widget _toggle(PushTopic topic, IconData icon, String title, String text) =>
      Toggle(
        secondary: Icon(icon),
        title: Text(title),
        subtitle: Text(text),
        value: _info!.on.contains(topic),
        onChanged: (on) => _turn(topic, on),
      );

  @override
  Widget build(BuildContext context) {
    final info = _info;
    return SimplePage(
      title: "Notifications",
      children: [
        if (info == null && _error == null)
          const Center(child: CircularProgressIndicator())
        else if (info == null)
          Notice(
            icon: Icons.cloud_off,
            text: _error!,
            button: "Try again",
            onPressed: _load,
          )
        else if (!info.sends)
          const Notice(
            icon: Icons.notifications_off,
            text: "This Switchboard server doesn't send notifications.",
          )
        else ...[
          if (!Push.isPhone)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: Text(
                "Notifications come to iPhones, iPads and Android phones with "
                "the app. What you choose here is for all of yours.",
              ),
            )
          else if (!info.available)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: Text(
                "This Switchboard server can't send notifications to this kind "
                "of phone. What you choose here is for all others of yours.",
              ),
            )
          else if (!_allowed)
            const Section(
              title: "Not allowed",
              children: [
                ListTile(
                  leading: Icon(Icons.notifications_off),
                  title: Text("Your phone hides Switchboard's notifications"),
                  subtitle: Text("Tap to allow them in its settings"),
                  trailing: Icon(Icons.open_in_new, size: 18),
                  onTap: openAppSettings,
                ),
              ],
            ),
          Section(
            title: "Friends",
            children: [
              _toggle(
                PushTopic.requests,
                Icons.person_add,
                "Friend requests",
                "When somebody wants to be your friend",
              ),
              _toggle(
                PushTopic.fronts,
                Icons.swap_horiz,
                "Friends' front changes",
                "Only of the friends that you turn on",
              ),
              _toggle(
                PushTopic.shareFronts,
                Icons.share,
                "Tell friends about yours",
                "They hear when your front changes, if they want to",
              ),
              ListTile(
                leading: const Icon(Icons.people),
                title: const Text("Choose friends"),
                subtitle: const Text("Turn each one on or off, both ways"),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const FrontNewsPage(),
                  ),
                ),
              ),
            ],
          ),
          Section(
            title: "From Astara Studios",
            children: [
              _toggle(
                PushTopic.alerts,
                Icons.campaign,
                "System alerts",
                "News, maintenance and other messages from the admins",
              ),
              _toggle(
                PushTopic.updates,
                Icons.system_update,
                "App updates",
                "New versions of Switchboard and our other apps",
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Whose front changes come as notifications, and who hears of one's own.
class FrontNewsPage extends StatefulWidget {
  const FrontNewsPage({super.key});

  @override
  State<FrontNewsPage> createState() => _FrontNewsPageState();
}

class _FrontNewsPageState extends State<FrontNewsPage> {
  List<Person>? _friends;
  PushInfo? _info;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      _info = await NetworkInterface.getPush();
      _friends = (await NetworkInterface.getFriends())[FriendList.friends];
      _error = null;
    } catch (e) {
      _error = explain(e);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => SimplePage(
    title: "Front changes",
    children: [
      if (_error case final error?)
        Notice(
          icon: Icons.cloud_off,
          text: error,
          button: "Try again",
          onPressed: _load,
        )
      else if (_friends case final friends?) ...[
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Text(
            "A friend only hears about alters whose fronting your permission "
            "groups show them. It comes about a minute after the last change.",
          ),
        ),
        if (friends.isEmpty)
          const Notice(icon: Icons.people, text: "You have no friends yet."),
        for (final f in friends)
          Section(
            title: f.name,
            children: [FrontNewsToggles(friend: f, info: _info)],
          ),
      ] else
        const Center(child: CircularProgressIndicator()),
    ],
  );
}

/// The two toggles for one [friend].
class FrontNewsToggles extends StatefulWidget {
  final Person friend;

  /// To say so if it is turned off for everybody. Asked for if it isn't given.
  final PushInfo? info;
  const FrontNewsToggles({super.key, required this.friend, this.info});

  @override
  State<FrontNewsToggles> createState() => _FrontNewsTogglesState();
}

class _FrontNewsTogglesState extends State<FrontNewsToggles> {
  late bool _hear = widget.friend.hearFront ?? false;
  late bool _tell = widget.friend.tellFront ?? true;

  late PushInfo? _info = widget.info;

  @override
  void initState() {
    super.initState();
    if (_info == null) _look();
  }

  Future<void> _look() async {
    try {
      final info = await NetworkInterface.getPush();
      if (mounted) setState(() => _info = info);
    } catch (_) {
      // Then it just isn't said.
    }
  }

  Future<void> _save(
    VoidCallback change,
    VoidCallback back,
    bool on, {
    required bool hear,
  }) async {
    setState(change);
    try {
      await NetworkInterface.setFrontNews(
        widget.friend.id,
        hear: hear ? on : null,
        tell: hear ? null : on,
      );
    } catch (e) {
      if (!mounted) return;
      setState(back);
      showMessage(context, explain(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.friend.name;
    bool off(PushTopic topic) => _info?.on.contains(topic) == false;
    const nobody = "Turned off for all friends in Settings, Notifications";
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Toggle(
          secondary: const Icon(Icons.notifications),
          title: const Text("Tell me about their front"),
          subtitle: Text(
            off(PushTopic.fronts) ? nobody : "If $name shares it with you",
          ),
          value: _hear,
          onChanged: (on) =>
              _save(() => _hear = on, () => _hear = !on, on, hear: true),
        ),
        Toggle(
          secondary: const Icon(Icons.share),
          title: const Text("Tell them about mine"),
          subtitle: Text(
            off(PushTopic.shareFronts) ? nobody : "If $name wants to know",
          ),
          value: _tell,
          onChanged: (on) =>
              _save(() => _tell = on, () => _tell = !on, on, hear: false),
        ),
      ],
    );
  }
}
