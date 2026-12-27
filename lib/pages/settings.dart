import 'package:flutter/material.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/theme.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<StatefulWidget> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late Future<bool?> _ads = getAdsOptIn();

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
            Icons.developer_board,
            "Developer",
            "Advanced settings, mostly only useful to developers",
            "/settings/developer",
          ),
        ],
      ),
      Section(
        title: "Ads",
        children: [
          FutureBuilder(
            future: _ads,
            builder: (_, snap) => SwitchListTile(
              secondary: const Icon(Icons.volunteer_activism),
              title: const Text("Enable ads"),
              subtitle: const Text("When they show is up to you, below"),
              value: snap.data ?? false,
              onChanged: snap.connectionState == ConnectionState.done
                  ? (on) async {
                      await setAdsSupport(on);
                      if (mounted) setState(() => _ads = getAdsOptIn());
                    }
                  : null,
            ),
          ),
          _link(
            Icons.ad_units,
            "Ad settings",
            "How often ads show, and playing one yourself",
            "/settings/ads",
          ),
        ],
      ),
    ],
  );
}
