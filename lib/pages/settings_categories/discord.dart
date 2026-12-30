import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';

const _modes = {
  "off": ("Off", "Messages stay as they are"),
  "tags": ("With proxy tags", "Only messages with an alter's tags"),
  "front": (
    "Whoever fronts",
    "Every message, as who is fronting. Tags still choose somebody else",
  ),
  "sticky": (
    "Whoever was last",
    "Every message, as who was proxied last, also if they aren't fronting. "
        "Tags switch to somebody else",
  ),
};

/// Discord accounts that the proxy bot works for.
class DiscordPage extends StatefulWidget {
  const DiscordPage({super.key});

  @override
  State<StatefulWidget> createState() => _DiscordState();
}

class _DiscordState extends State<DiscordPage> {
  final _code = TextEditingController();
  List<DiscordLink>? _links;
  DiscordSettings? _settings;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      _links = await NetworkInterface.getDiscordLinks();
      try {
        _settings = await NetworkInterface.getDiscordSettings();
      } on NoDiscordSettings {
        _settings = null; // Everything else still works.
      }
      _error = null;
    } catch (e) {
      _error = explain(e);
    }
    if (mounted) setState(() {});
  }

  Future<void> _confirm() async {
    if (_code.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final (:confirmation, :discordName) =
          await NetworkInterface.confirmDiscord(_code.text.trim());
      _code.clear();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text("Link $discordName?"),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 16,
              children: [
                const Text(
                  "Only go on if this is your own Discord account. Whoever "
                  "enters this code in Discord can post as your alters.\n\n"
                  "In Discord, press “Enter confirmation” below the bot's "
                  "message, and give it this code:",
                ),
                SelectableText(
                  confirmation,
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Done"),
            ),
            FilledButton.icon(
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: confirmation)),
              icon: const Icon(Icons.copy),
              label: const Text("Copy"),
            ),
          ],
        ),
      );
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _showPronouns(bool on) async {
    setState(() => _busy = true);
    try {
      _settings = await NetworkInterface.changeDiscordSettings(
        showPronouns: on,
      );
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _change(Future<S2CLazyResponse> Function() action) async {
    try {
      final reply = await action();
      if (!reply.success) throw Exception("Not changed (${reply.reason}).");
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) => SimplePage(
    title: "Discord",
    actions: [
      IconButton(
        tooltip: "Refresh",
        onPressed: _load,
        icon: const Icon(Icons.refresh),
      ),
    ],
    children: [
      Section(
        title: "Link an account",
        children: [
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text(
              "Use /link with the Switchboard bot in Discord. It answers with "
              "a code, which goes here.",
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: TextField(
                    controller: _code,
                    autocorrect: false,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: "Code from Discord",
                    ),
                    onSubmitted: (_) => _confirm(),
                  ),
                ),
                FilledButton(
                  onPressed: _busy ? null : _confirm,
                  child: const Text("Next"),
                ),
              ],
            ),
          ),
        ],
      ),
      if (_error != null)
        Notice(
          icon: Icons.cloud_off,
          text: _error!,
          button: "Try again",
          onPressed: _load,
        )
      else if (_links == null)
        const Center(child: CircularProgressIndicator())
      else ...[
        if (_settings case final settings?)
          Section(
            title: "Names",
            children: [
              Toggle(
                secondary: const Icon(Icons.badge),
                title: const Text("Show pronouns"),
                subtitle: const Text(
                  "In parentheses after the name, for alters who have any",
                ),
                value: settings.showPronouns,
                onChanged: _busy ? null : _showPronouns,
              ),
              ListTile(
                leading: const Icon(Icons.sell),
                title: const Text("System tag"),
                subtitle: Text(
                  settings.tag.isEmpty
                      ? "None"
                      : settings.tagOn
                      ? settings.tag
                      : "${settings.tag} (off)",
                ),
                trailing: const Icon(Icons.navigate_next),
                onTap: () async {
                  await Navigator.pushNamed(context, "/settings/account/tag");
                  await _load();
                },
              ),
              ListTile(
                leading: const Icon(Icons.person),
                title: Text(settings.example()),
                subtitle: const Text("How names look on Discord"),
              ),
            ],
          ),
        for (final link in _links!)
          Section(
            title: link.name,
            children: [
              RadioGroup<String>(
                groupValue: link.proxyMode,
                onChanged: (v) =>
                    _change(() => NetworkInterface.setProxyMode(link.id, v!)),
                child: Column(
                  children: [
                    for (final MapEntry(key: id, value: (title, text))
                        in _modes.entries)
                      RadioListTile(
                        value: id,
                        title: Text(title),
                        subtitle: Text(text),
                      ),
                  ],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.link_off),
                title: const Text("Unlink"),
                onTap: () async {
                  if (await confirm(
                    context,
                    title: "Unlink ${link.name}?",
                    text: "The bot stops proxying for this account.",
                    button: "Unlink",
                  )) {
                    await _change(
                      () => NetworkInterface.unlinkDiscord(link.id),
                    );
                  }
                },
              ),
            ],
          ),
      ],
    ],
  );
}
