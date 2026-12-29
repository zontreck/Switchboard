import 'package:material_ui/material_ui.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/theme.dart';

/// The text of a policy.
class PolicyText extends StatefulWidget {
  final Future<String> Function() text;
  const PolicyText(this.text, {super.key});

  @override
  State<PolicyText> createState() => _PolicyTextState();
}

class _PolicyTextState extends State<PolicyText> {
  late final _text = widget.text();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _text,
    builder: (_, snap) => snap.hasData
        ? DarkMarkdown(child: MarkdownWidget(data: snap.data!))
        : const Center(child: CircularProgressIndicator()),
  );
}

class _PolicyPage extends StatelessWidget {
  final String title;
  final Future<String> Function() text;
  const _PolicyPage(this.title, this.text);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: PolicyText(text),
          ),
        ),
      ),
    ),
  );
}

class PrivacyPolicyPage extends StatelessWidget {
  const PrivacyPolicyPage({super.key});

  @override
  Widget build(BuildContext context) =>
      const _PolicyPage("Privacy policy", Policies.privacyPolicy);
}

class TermsOfServicePage extends StatelessWidget {
  const TermsOfServicePage({super.key});

  @override
  Widget build(BuildContext context) =>
      const _PolicyPage("Terms of service", Policies.tos);
}
