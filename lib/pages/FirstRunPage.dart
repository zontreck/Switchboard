import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:markdown_widget/widget/all.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/api.dart';
import 'package:switchboard/dart/sbproj.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/theme.dart';

class FirstRunPage extends StatefulWidget {
  const FirstRunPage({super.key});

  @override
  State<StatefulWidget> createState() {
    return _firstRun();
  }
}

class _firstRun extends State<FirstRunPage> {
  /// Until it is known where to go on, or this page flashes by each time.
  bool _show = false;

  @override
  void initState() {
    super.initState();
    _runChecks();
  }

  Future<void> _runChecks() async {
    // This is page 0
    int phase = await getOnboardingPhase();
    await getChosenServerURL();
    if (!mounted) return;
    if (phase == 0) setState(() => _show = true);

    if (phase == -1) {
      Navigator.pushReplacementNamed(context, "/login");
    }

    if (phase == 2) {
      Navigator.pushReplacementNamed(
        context,
        "/onboarding/2",
      ); // Terms of Service
    }

    if (phase == 3) {
      Navigator.pushReplacementNamed(
        context,
        "/onboarding/3",
      ); // Privacy Policy
    }

    if (phase == 1) {
      Navigator.pushReplacementNamed(
        context,
        "/onboarding/1",
      ); // Server Information
    }
  }

  Future<void> _choose(bool ads) async {
    setAdsSupport(ads);
    await getAppSettings();
    MemoryState.A.adSettings.onNavigate = ads;
    setAppSettings();
    await updateOnboardingPhase(1);
    if (mounted) Navigator.pushReplacementNamed(context, "/onboarding/1");
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const Scaffold();
    return SimplePage(
      title: "Welcome",
      children: [
        MarkdownBlock(
          data:
              "# Welcome\n\nThis is the Switchboard App. I want you to know that this application is a passion and hobby project at the moment. Both me and my partner needed an app that worked and would never go away. So, I created this, and decided to open source, and share it with the world.\n\n# Financial\n\nWe are both disabled, and this project is part of our little startup company. We hope to be able to hire a few good employees, make some games, make more accessibility apps, and just do what we love, when we are physically or mentally able.\n\n# Ads or No Ads\n\nIf you want, you can permanently disable ads in the settings for the app, or turn them back on at any given time. You will have full control over the frequency at which ads get displayed. By default, this is every 4 page navigations. Video ads can be triggered manually at will from the Ads settings page.\n\n## Patreon\n\nIf you opt out of ads, and are able, please donate to Patreon or to Ko-fi. It genuinely helps a lot, and if you support us for longer than a month, we will add your name to the app's credits/about screen. Additionally, you will get priority access to the Feedback HUB, where you can communicate directly with the developer and have your ideas, or bug reports seen before anybody else's.\n\n# Why this matters to us\n\nMaking a survivable income allows us to continue development of the app. Providing support means we can make this into a full time job, not just a hobby.",
        ),
        const SizedBox(height: 32),
        Section(
          title: "Would you like to enable ads?",
          children: [
            const ListTile(
              title: Text(
                "We can't just do banner ads, as they mess with the app too much. Video ads are the default, and you can turn it off later, or change the frequency of the ads.",
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _choose(false),
                      child: const Text("No ads"),
                    ),
                  ),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _choose(true),
                      child: const Text("Enable ads"),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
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
  late final _text = widget.text();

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
                Expanded(
                  child: FutureBuilder(
                    future: _text,
                    builder: (_, snap) => snap.hasData
                        ? MarkdownWidget(data: snap.data!)
                        : const Center(child: CircularProgressIndicator()),
                  ),
                ),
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
