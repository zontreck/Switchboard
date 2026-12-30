import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';

/// What goes after the name of every alter on Discord.
class SystemTagPage extends StatefulWidget {
  const SystemTagPage({super.key});

  @override
  State<StatefulWidget> createState() => _SystemTagState();
}

class _SystemTagState extends State<SystemTagPage> {
  final _tag = TextEditingController();
  DiscordSettings? _settings;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _tag.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _tag.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final settings = await NetworkInterface.getDiscordSettings();
      _settings = settings;
      _error = null;
      if (mounted) _tag.text = settings.tag;
    } catch (e) {
      _error = explain(e);
    }
    if (mounted) setState(() {});
  }

  Future<void> _save({String? tag, bool? tagOn}) async {
    setState(() => _busy = true);
    try {
      final saved = await NetworkInterface.changeDiscordSettings(
        tag: tag,
        tagOn: tagOn,
      );
      _settings = saved;
      if (mounted && tag != null) {
        _tag.text = saved.tag;
        showMessage(context, "Saved");
      }
    } catch (e) {
      if (mounted) showMessage(context, explain(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    final typed = _tag.text.trim();
    return SimplePage(
      title: "System tag",
      children: [
        if (settings == null && _error == null)
          const Center(child: CircularProgressIndicator())
        else if (settings == null)
          Notice(
            icon: Icons.cloud_off,
            text: _error!,
            button: "Try again",
            onPressed: _load,
          )
        else ...[
          Section(
            title: "Your tag",
            children: [
              const Padding(
                padding: EdgeInsets.all(8),
                child: Text(
                  "It goes after the name of whoever the Switchboard bot "
                  "sends a message as on Discord. It can be words, emojis, or "
                  "anything else, except for the emojis of Discord servers.",
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: TextField(
                  controller: _tag,
                  // Discord and the server count like this, not in letters.
                  decoration: InputDecoration(
                    labelText: "System tag",
                    counterText: "${typed.length} of $maxSystemTag",
                    errorText: typed.length > maxSystemTag
                        ? "This is too long for a name on Discord"
                        : null,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    onPressed:
                        _busy ||
                            typed == settings.tag ||
                            typed.length > maxSystemTag
                        ? null
                        : () => _save(tag: typed),
                    child: const Text("Save"),
                  ),
                ),
              ),
              Toggle(
                secondary: const Icon(Icons.sell),
                title: const Text("Show the system tag"),
                subtitle: const Text("Your tag is kept while this is off"),
                value: settings.tagOn,
                onChanged: _busy ? null : (on) => _save(tagOn: on),
              ),
            ],
          ),
          Section(
            title: "How it looks",
            children: [
              ListTile(
                leading: const Icon(Icons.person),
                title: Text(
                  settings.example(tag: typed),
                  key: const ValueKey("example"),
                ),
                subtitle: const Text(
                  "Names on Discord have up to 80 characters. If one doesn't "
                  "fit, pronouns are left out first, then the name is cut",
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
