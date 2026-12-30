import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/users.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';

const _access = {
  "read": ("Read", "Sees your system, but can't change it"),
  "write": ("Read and change", "Can do what you can do in the app"),
  "admin": ("Administrator", "Can read every account. For the proxy bot"),
};

String _day(DateTime d) =>
    "${d.year}-${"${d.month}".padLeft(2, "0")}-${"${d.day}".padLeft(2, "0")}";

/// Access tokens, which Atlantis makes and keeps.
class TokensPage extends StatefulWidget {
  const TokensPage({super.key});

  @override
  State<StatefulWidget> createState() => _TokensState();
}

class _TokensState extends State<TokensPage> {
  List<PersonalToken>? _tokens;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      _tokens = await Atlantis.A.personalTokens();
      _error = null;
    } catch (e) {
      _error = explain(e);
    }
    if (mounted) setState(() {});
  }

  Future<void> _add() async {
    final secret = await showDialog<String>(
      context: context,
      builder: (_) => const _NewToken(),
    );
    if (secret == null || !mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text("Copy your token now"),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 16,
            children: [
              const Text(
                "It can't be shown again. Whoever has it can use your system "
                "with it, so keep it like a password.",
              ),
              SelectableText(
                secret,
                style: const TextStyle(fontFamily: "monospace"),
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
            onPressed: () => Clipboard.setData(ClipboardData(text: secret)),
            icon: const Icon(Icons.copy),
            label: const Text("Copy"),
          ),
        ],
      ),
    );
    await _load();
  }

  Future<void> _delete(PersonalToken token) async {
    if (!await confirm(
      context,
      title: "Delete “${token.name}”?",
      text: "Whatever uses it stops working right away.",
      button: "Delete",
    )) {
      return;
    }
    try {
      await Atlantis.A.deletePersonalToken(token.id);
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) => SimplePage(
    title: "Access tokens",
    floatingActionButton: FloatingButton(
      onPressed: _add,
      icon: const Icon(Icons.add),
      label: "New token",
    ),
    children: [
      const Text(
        "A token lets a script or bot use Switchboard as you, without your "
        "password. Give each one its own, so you can delete them one by one.",
      ),
      const SizedBox(height: 24),
      if (_error != null)
        Notice(
          icon: Icons.cloud_off,
          text: _error!,
          button: "Try again",
          onPressed: _load,
        )
      else if (_tokens == null)
        const Center(child: CircularProgressIndicator())
      else if (_tokens!.isEmpty)
        const Notice(icon: Icons.key_off, text: "You have no tokens.")
      else
        Panel(
          child: Column(
            children: [
              for (final t in _tokens!)
                ListTile(
                  leading: Icon(t.access == "admin" ? Icons.shield : Icons.key),
                  title: Text(t.name),
                  subtitle: Text(
                    [
                      _access[t.access]?.$1 ?? t.access,
                      if (t.expiresAt case final d?)
                        d.isBefore(DateTime.now())
                            ? "Expired ${_day(d)}"
                            : "Until ${_day(d)}"
                      else
                        "Never expires",
                      if (t.lastUsedAt case final d?)
                        "Last used ${_day(d)}"
                      else
                        "Never used",
                    ].join(" · "),
                  ),
                  trailing: IconButton(
                    tooltip: "Delete",
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _delete(t),
                  ),
                ),
            ],
          ),
        ),
    ],
  );
}

class _NewToken extends StatefulWidget {
  const _NewToken();

  @override
  State<StatefulWidget> createState() => _NewTokenState();
}

class _NewTokenState extends State<_NewToken> {
  final _name = TextEditingController();
  String _chosen = "read";
  int _days = 90;
  bool _busy = false;
  String? _error;

  /// Atlantis decides this anew; here it only saves a refusal.
  bool get _mayBeAdmin =>
      MemoryState.A.currentUser.AccountLevel &
          (USER_LEVEL_ADMIN | USER_LEVEL_DEVELOPER) !=
      0;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _make() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = "Give it a name, to know it by later.");
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final secret = await Atlantis.A.makePersonalToken(
        name,
        _chosen,
        expiresAt: _days == 0
            ? null
            : DateTime.now().add(Duration(days: _days)),
      );
      if (mounted) Navigator.pop(context, secret);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = explain(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text("New token"),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            TextField(
              controller: _name,
              autofocus: true,
              maxLength: 64,
              decoration: InputDecoration(
                labelText: "Name",
                errorText: _error,
                errorMaxLines: 4,
              ),
            ),
            RadioGroup<String>(
              groupValue: _chosen,
              onChanged: (v) => setState(() => _chosen = v!),
              child: Column(
                children: [
                  for (final MapEntry(key: id, value: (title, text))
                      in _access.entries)
                    if (id != "admin" || _mayBeAdmin)
                      RadioListTile(
                        value: id,
                        title: Text(title),
                        subtitle: Text(text),
                      ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<int>(
              initialValue: _days,
              decoration: const InputDecoration(labelText: "Works for"),
              items: const [
                DropdownMenuItem(value: 30, child: Text("30 days")),
                DropdownMenuItem(value: 90, child: Text("90 days")),
                DropdownMenuItem(value: 365, child: Text("A year")),
                DropdownMenuItem(value: 0, child: Text("Until I delete it")),
              ],
              onChanged: (v) => _days = v!,
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text("Cancel"),
      ),
      FilledButton(
        onPressed: _busy ? null : _make,
        child: const Text("Create"),
      ),
    ],
  );
}
