import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:switchboard/dart/api.dart';
import 'package:switchboard/dart/sbproj.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/pages/policyPages.dart';
import 'package:switchboard/theme.dart';

/// Finds out where to go on when the app starts. Shows nothing itself.
class FirstRunPage extends StatefulWidget {
  const FirstRunPage({super.key});

  @override
  State<StatefulWidget> createState() => _FirstRunState();
}

class _FirstRunState extends State<FirstRunPage> {
  @override
  void initState() {
    super.initState();
    _goOn();
  }

  Future<void> _goOn() async {
    final phase = await getOnboardingPhase();
    await getChosenServerURL();
    if (!mounted) return;
    Navigator.pushReplacementNamed(context, switch (phase) {
      -1 => "/login",
      2 => "/onboarding/2", // Terms of Service
      3 => "/onboarding/3", // Privacy Policy
      _ => "/onboarding/1", // Which server
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold();
}

class OnboardingServerSelection extends StatefulWidget {
  const OnboardingServerSelection({super.key});

  @override
  State<StatefulWidget> createState() {
    return _serverPage();
  }
}

enum _Server { main, test, own }

class _serverPage extends State<OnboardingServerSelection> {
  bool shouldShowPreviousServerWarning = false;
  String previousServer = "";
  bool isUsingMainServer = false;
  bool isUsingTestServer = false;
  TextEditingController serverURLController = TextEditingController();

  bool _ready = false;
  _Server _choice = _Server.main;
  String? _wrong;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  @override
  void dispose() {
    serverURLController.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    previousServer = await getChosenServerURL();
    isUsingMainServer = false;
    isUsingTestServer = false;
    serverURLController.text = "";
    shouldShowPreviousServerWarning = false;
    if (previousServer != getMainServerURL() && SBProject.isProduction) {
      shouldShowPreviousServerWarning = true;
    }

    if (previousServer != getTestServerURL() && SBProject.BRANCH == "develop") {
      shouldShowPreviousServerWarning = true;
    }

    if (previousServer == getMainServerURL()) {
      isUsingMainServer = true;
    }

    if (previousServer == getTestServerURL()) {
      isUsingTestServer = true;
    }

    if (!isUsingMainServer && !isUsingTestServer) {
      serverURLController.text = previousServer;
    } else {
      serverURLController.text = "";
    }

    _choice = isUsingMainServer
        ? _Server.main
        : isUsingTestServer
        ? _Server.test
        : _Server.own;
    if (mounted) setState(() => _ready = true);
  }

  Future<void> _confirm() async {
    var url = switch (_choice) {
      _Server.main => getMainServerURL(),
      _Server.test => getTestServerURL(),
      _Server.own => serverURLController.text.trim(),
    };
    // Paths are added to it, and begin with a slash.
    while (url.endsWith("/")) {
      url = url.substring(0, url.length - 1);
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !(uri.isScheme("https") || uri.isScheme("http")) ||
        uri.host.isEmpty) {
      setState(
        () => _wrong = "Enter an address such as https://api.example.com",
      );
      return;
    }
    await setServerURL(url);
    await updateOnboardingPhase(2);
    if (mounted) Navigator.pushReplacementNamed(context, "/onboarding/2");
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const Scaffold();
    return SimplePage(
      title: "Choose a server",
      children: [
        if (shouldShowPreviousServerWarning)
          const Section(
            title: "A brief warning",
            children: [
              ListTile(
                leading: Icon(Icons.info_outline),
                title: Text(
                  "It appears your app's distribution channel may have changed. If you switched from a test version of the app to the main version, that can cause this message to appear, or, vice-versa. Please note that the live version of the app cannot talk to the testing server as the capabilities and feature-sets may have changed. For this reason, we disallow targetting the test server on the live app. You can however specify a custom server URL.",
                ),
              ),
            ],
          ),
        RadioGroup<_Server>(
          groupValue: _choice,
          onChanged: (v) => setState(() {
            _choice = v!;
            _wrong = null;
          }),
          child: Section(
            title: "Server",
            children: [
              const RadioListTile(
                value: _Server.main,
                title: Text("Production Server"),
                subtitle: Text("Official Server for Switchboard"),
              ),
              RadioListTile(
                value: _Server.test,
                enabled: SBProject.BRANCH == "develop",
                title: const Text("Testing Server"),
                subtitle: const Text("Official Test Server for Switchboard"),
              ),
              const RadioListTile(
                value: _Server.own,
                title: Text("Custom server"),
                subtitle: Text("One that you or somebody you trust runs"),
              ),
              if (_choice == _Server.own)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: TextField(
                    controller: serverURLController,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    onSubmitted: (_) => _confirm(),
                    decoration: InputDecoration(
                      labelText: "Server address",
                      hintText: "https://api.example.com",
                      errorText: _wrong,
                    ),
                  ),
                ),
            ],
          ),
        ),
        FilledButton(onPressed: _confirm, child: const Text("Continue")),
      ],
    );
  }
}

/// Something to read, and to accept before going on.
class _Agreement extends StatefulWidget {
  final String title;
  final Future<String> Function() text;
  final Future<void> Function(BuildContext context) onAccept;
  const _Agreement({
    required this.title,
    required this.text,
    required this.onAccept,
  });

  @override
  State<_Agreement> createState() => _AgreementState();
}

class _AgreementState extends State<_Agreement> {
  Future<void> _decline() async {
    await updateOnboardingPhase(0);
    // A web page can't close itself, and iPhone apps must not.
    if (!Capabilities.isWeb) await SystemNavigator.pop();
    if (mounted) {
      Navigator.pushNamedAndRemoveUntil(context, "/onboarding/0", (_) => false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              spacing: 12,
              children: [
                Expanded(child: PolicyText(widget.text)),
                const Text(
                  "To use this server, you must accept the terms of service and the privacy policy.",
                  textAlign: TextAlign.center,
                ),
                Row(
                  spacing: 12,
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _decline,
                        child: const Text("Decline"),
                      ),
                    ),
                    Expanded(
                      child: FilledButton(
                        onPressed: () => widget.onAccept(context),
                        child: const Text("Accept"),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class OnboardingTermsOfServicePage extends StatelessWidget {
  const OnboardingTermsOfServicePage({super.key});

  @override
  Widget build(BuildContext context) => _Agreement(
    title: "Terms of service",
    text: Policies.tos,
    onAccept: (context) async {
      await updateOnboardingPhase(3);
      if (context.mounted) {
        Navigator.pushReplacementNamed(context, "/onboarding/3");
      }
    },
  );
}

class OnboardingPrivacyPolicyPage extends StatelessWidget {
  const OnboardingPrivacyPolicyPage({super.key});

  @override
  Widget build(BuildContext context) => _Agreement(
    title: "Privacy policy",
    text: Policies.privacyPolicy,
    onAccept: (context) async {
      await updateOnboardingPhase(-1);
      if (context.mounted) Navigator.pushReplacementNamed(context, "/login");
    },
  );
}
