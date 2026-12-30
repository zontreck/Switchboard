import 'package:material_ui/material_ui.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/theme.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<StatefulWidget> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  Widget _link(IconData icon, String title, String text, String route) =>
      ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(text),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          pageChanged();
          await Navigator.pushNamed(context, route);
          pageChanged();
          if (mounted) setState(() {});
        },
      );

  @override
  Widget build(BuildContext context) => SimplePage(
    title: "Settings",
    children: [
      Section(
        title: "You",
        children: [
          _link(
            Icons.person,
            "Account",
            "Sign-in, access tokens, fields, Discord and your data",
            "/settings/account",
          ),
        ],
      ),
      Section(
        title: "App",
        children: [
          _link(
            Icons.palette,
            "Appearance",
            "Liquid Glass, glow, fonts and long names",
            "/settings/appearance",
          ),
          _link(
            Icons.accessibility_new,
            "Accessibility",
            "Turn off what moves",
            "/settings/accessibility",
          ),
          _link(
            Icons.view_list,
            "Alters list",
            "Folders, and who comes first",
            "/settings/list",
          ),
          _link(
            Icons.notifications,
            "Notifications",
            "Friends, alerts and updates",
            "/settings/notifications",
          ),
          _link(
            Icons.developer_board,
            "Developer",
            "Advanced settings, mostly only useful to developers",
            "/settings/developer",
          ),
        ],
      ),
    ],
  );
}
