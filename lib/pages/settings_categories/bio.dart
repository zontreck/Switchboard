import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/editAlter.dart';
import 'package:switchboard/pages/profile.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/payloads.dart';

/// What somebody writes about their whole system.
class BioPage extends StatefulWidget {
  const BioPage({super.key});

  @override
  State<StatefulWidget> createState() => _BioState();
}

class _BioState extends State<BioPage> {
  final _bio = TextEditingController();

  /// What is saved, or null until it is loaded.
  String? _saved;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _bio.dispose();
    super.dispose();
  }

  bool get _changed => _saved != null && _bio.text.trim() != _saved;

  Future<void> _load() async {
    try {
      final user = (await NetworkInterface.getUser("")).data;
      if (user == null) throw Exception("Your bio couldn't be loaded.");
      if (!mounted) return;
      setState(() {
        _saved = _bio.text = user.bio ?? "";
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = explain(e));
    }
  }

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final bio = _bio.text.trim();
    setState(() => _busy = true);
    try {
      await NetworkInterface.setBio(bio);
      _saved = bio;
      if (mounted) showMessage(context, "Saved");
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _leave() async {
    final navigator = Navigator.of(context);
    if (!await confirm(
      context,
      title: "Leave without saving?",
      text: "Your changes to the bio are lost.",
      button: "Leave",
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _saved = _bio.text.trim());
    // After this frame, when leaving is allowed.
    WidgetsBinding.instance.addPostFrameCallback((_) => navigator.pop());
  }

  @override
  Widget build(BuildContext context) {
    final text = _bio.text.trim();
    final long = text.length > maxBio;
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _leave();
      },
      child: SimplePage(
        title: "Bio",
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: _busy || long || !_changed ? null : _save,
              child: Text(_busy ? "Saving…" : "Save"),
            ),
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
          else if (_saved == null)
            const Center(child: CircularProgressIndicator())
          else ...[
            const Text(
              "This is about your whole system. Friends read it on your "
              "profile, unless their permission groups don't allow it.",
            ),
            const SizedBox(height: 24),
            MarkdownField(
              label: "Bio",
              helper: "Can have Markdown and images",
              controller: _bio,
              // The server counts like this too, not in letters.
              counter: "${text.length} of $maxBio",
              error: long ? "This is too long" : null,
              onChanged: () => setState(() {}),
            ),
            if (text.isNotEmpty) ...[
              const SizedBox(height: 24),
              Section(
                title: "Preview",
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    child: MarkdownText(text),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}
