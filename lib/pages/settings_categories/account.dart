import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/dart/users.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/theme.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens a page of Atlantis in a browser that the person can see the address
/// of, as they sign in there.
Future<void> openAtlantis(BuildContext context, String page) async {
  final opened = await launchUrl(
    Uri.parse(page),
    mode: LaunchMode.externalApplication,
  ).catchError((_) => false);
  if (!opened && context.mounted) {
    showMessage(context, "No browser could be opened. The page is $page");
  }
}

class AccountSettings extends StatefulWidget {
  const AccountSettings({super.key});

  @override
  State<StatefulWidget> createState() => _AccountState();
}

class _AccountState extends State<AccountSettings> {
  bool _singlet = false;

  @override
  void initState() {
    super.initState();
    getSingletMode().then((v) {
      if (mounted) setState(() => _singlet = v);
    });
  }

  Future<void> _open(String route) async {
    pageChanged();
    await Navigator.pushNamed(context, route);
    pageChanged();
    if (mounted) setState(() {});
  }

  Future<void> _signOut() async {
    if (await confirm(
      context,
      title: "Sign out?",
      text: "Your system stays on the server. This device forgets it.",
      button: "Sign out",
    )) {
      await leaveAccount();
    }
  }

  Future<void> _wipe() async {
    final name = MemoryState.A.currentUser.Name;
    final typed = TextEditingController();
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text("Erase everything?"),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [
                const Text(
                  "All alters, front history, folders, tags, custom fields, "
                  "images and Discord links are erased. Nobody can bring them "
                  "back. Your Atlantis account stays.",
                ),
                Text("Type your username, $name, to go on."),
                TextField(
                  controller: typed,
                  autocorrect: false,
                  onChanged: (_) => setState(() {}),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text("Cancel"),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              onPressed: typed.text.trim() == name
                  ? () => Navigator.pop(context, true)
                  : null,
              child: const Text("Erase everything"),
            ),
          ],
        ),
      ),
    );
    if (sure != true || !mounted) return;
    try {
      final reply = await NetworkInterface.wipeAccount();
      if (!reply.success) throw Exception("Not erased (${reply.reason}).");
      if (mounted) showMessage(context, "Everything was erased.");
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = MemoryState.A.currentUser;
    final red = Theme.of(context).colorScheme.error;
    const go = Icon(Icons.chevron_right);
    const out = Icon(Icons.open_in_new, size: 18);
    return SimplePage(
      title: "Account",
      children: [
        Section(
          title: "You",
          children: [
            ListTile(
              leading: const Icon(Icons.person),
              title: const AccountName(),
              subtitle: Text(getAccountLevel(user.AccountLevel)),
            ),
            ListTile(
              leading: const Icon(Icons.fingerprint),
              title: const Text("Account ID"),
              subtitle: Text(user.ID.toString()),
              trailing: const Icon(Icons.copy, size: 18),
              onTap: () async {
                await Clipboard.setData(
                  ClipboardData(text: user.ID.toString()),
                );
                if (context.mounted) showMessage(context, "Copied");
              },
            ),
            SwitchListTile(
              secondary: Icon(_singlet ? Icons.person : Icons.people),
              title: const Text("Singlet mode"),
              subtitle: const Text("One profile, without the plural features"),
              value: _singlet,
              onChanged: (v) async {
                await setSingletMode(v);
                setState(() => _singlet = v);
              },
            ),
          ],
        ),
        Section(
          title: "Atlantis account",
          children: [
            ListTile(
              leading: const Icon(Icons.manage_accounts),
              title: const Text("Manage account"),
              subtitle: const Text("Name, email and sessions, on Atlantis"),
              trailing: out,
              onTap: () => openAtlantis(context, AtlantisPages.account),
            ),
            ListTile(
              leading: const Icon(Icons.password),
              title: const Text("Change password"),
              subtitle: const Text("Signs you out of every app"),
              trailing: out,
              onTap: () => openAtlantis(context, AtlantisPages.password),
            ),
            ListTile(
              leading: const Icon(Icons.security),
              title: const Text("Two-factor codes"),
              trailing: out,
              onTap: () => openAtlantis(context, AtlantisPages.twoFactor),
            ),
            ListTile(
              leading: const Icon(Icons.key),
              title: const Text("Access tokens"),
              subtitle: const Text("For your own scripts and bots"),
              trailing: go,
              onTap: () => _open("/settings/account/tokens"),
            ),
          ],
        ),
        Section(
          title: "Your system",
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text("Images"),
              trailing: go,
              onTap: () => _open("/images"),
            ),
            ListTile(
              leading: const Icon(Icons.folder),
              title: const Text("Folders and tags"),
              trailing: go,
              onTap: () => _open("/organize"),
            ),
            ListTile(
              leading: const Icon(Icons.edit_attributes),
              title: const Text("Fields"),
              subtitle: const Text("What can be filled in for each alter"),
              trailing: go,
              onTap: () => _open("/settings/account/fields"),
            ),
            ListTile(
              leading: const Icon(Icons.forum),
              title: const Text("Discord"),
              subtitle: const Text("Proxying with the Switchboard bot"),
              trailing: go,
              onTap: () => _open("/settings/account/discord"),
            ),
            ListTile(
              leading: const Icon(Icons.file_download),
              title: const Text("Export"),
              subtitle: const Text("A copy of everything in one file"),
              trailing: go,
              onTap: () => _open("/settings/account/export"),
            ),
            ListTile(
              leading: const Icon(Icons.file_open),
              title: const Text("Import"),
              subtitle: const Text(
                "From Switchboard, Octocon, PluralKit or Ourcana",
              ),
              trailing: go,
              onTap: () => _open("/settings/3pjson"),
            ),
          ],
        ),
        Section(
          title: "Leaving",
          children: [
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text("Sign out"),
              onTap: _signOut,
            ),
            ListTile(
              leading: Icon(Icons.delete, color: red),
              title: Text("Erase my system", style: TextStyle(color: red)),
              subtitle: const Text("Everything but the account itself"),
              onTap: _wipe,
            ),
            ListTile(
              leading: Icon(Icons.person_remove, color: red),
              title: Text("Delete account", style: TextStyle(color: red)),
              subtitle: const Text(
                "On Atlantis, for all apps. Your system here is erased too, "
                "usually within an hour.",
              ),
              trailing: out,
              onTap: () => openAtlantis(context, AtlantisPages.delete),
            ),
          ],
        ),
      ],
    );
  }
}
