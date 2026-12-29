import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/push.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/theme.dart';

/// Which announcements come as notifications. For all phones of the account.
class NotificationSettings extends StatefulWidget {
  const NotificationSettings({super.key});

  @override
  State<StatefulWidget> createState() => _NotificationState();
}

class _NotificationState extends State<NotificationSettings> {
  late final AppLifecycleListener _lifecycle;
  PushInfo? _info;
  bool _allowed = true;
  bool _busy = false;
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
    if (_info == null || !_allowed || Push.A.signedUp) return;
    // This may ask for permission.
    await Push.A.signUp();
    _allowed = await Push.A.allowed();
    if (mounted) setState(() {});
  }

  Future<void> _save({bool? switchboard, bool? system}) async {
    final before = _info!;
    setState(() {
      _busy = true;
      _info = before.copyWith(switchboard: switchboard, system: system);
    });
    try {
      final reply = await NetworkInterface.savePush(_info!);
      if (!reply.success) throw Exception("Not saved (${reply.reason}).");
    } catch (e) {
      _info = before;
      if (mounted) showMessage(context, explain(e));
    }
    if (mounted) setState(() => _busy = false);
  }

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
        else if (!info.available)
          const Notice(
            icon: Icons.notifications_off,
            text: "This Switchboard server doesn't send notifications.",
          )
        else ...[
          if (!_allowed)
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
            title: "Announcements from Astara Studios",
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.campaign),
                title: const Text("Switchboard"),
                subtitle: const Text("News, updates and maintenance"),
                value: info.switchboard,
                onChanged: _busy ? null : (on) => _save(switchboard: on),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.public),
                title: const Text("System-wide"),
                subtitle: const Text(
                  "For everyone, and about other Astara Studios apps",
                ),
                value: info.system,
                onChanged: _busy ? null : (on) => _save(system: on),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
