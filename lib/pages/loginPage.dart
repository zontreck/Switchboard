import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/sb.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/payloads.dart';

class SBLoginPage extends StatefulWidget {
  const SBLoginPage({super.key});

  @override
  State<StatefulWidget> createState() => _LoginState();
}

class _LoginState extends State<SBLoginPage> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  final Future<ServerVersionResponse> _server =
      NetworkInterface.getServerVersion();

  /// While the session of last time is picked up, or somebody signs in.
  bool _busy = true;

  /// Whether there is a session to go on with, so nothing has to be typed.
  bool _known = true;
  bool _askCode = false;
  bool _entered = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _server.ignore();
    _start();
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    MemoryState.A.applicationVersion = await getPackageVersion();
    await getApplicationFont();
    await getAppSettings();
    Switchboard.rebuild();
    if (Capabilities.isMobile) {
      MobileAds.instance.initialize().ignore();
    }
    await _resume();
  }

  /// Goes on with the session of last time, if there is one.
  Future<void> _resume() async {
    await _try(() async {
      if (await Atlantis.A.restore() &&
          await Atlantis.A.accessToken() != null) {
        await _enter();
      }
    });
    if (mounted) setState(() => _known = Atlantis.A.signedIn);
  }

  Future<void> _signIn() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_username.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = "Enter your username and password.");
      return;
    }
    await _try(() async {
      try {
        await Atlantis.A.signIn(
          _username.text,
          _password.text,
          code: _askCode ? _code.text : null,
        );
      } on AtlantisException catch (e) {
        if (!e.needsCode) rethrow;
        // Asked for the first time, that isn't an error.
        if (_askCode) throw Exception("Enter the code from your app.");
        _askCode = true;
        return;
      }
      TextInput.finishAutofillContext();
      await _enter();
    });
  }

  Future<void> _enter() async {
    await openAccount();
    _entered = true;
    if (mounted) Navigator.pushReplacementNamed(context, "/account");
  }

  Future<void> _try(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      _error = explain(e);
    }
    // Once inside, this page is only seen while it goes away.
    if (mounted && !_entered) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Image.asset(
                    "webassets/Switchboard_Logo_6-30-26.png",
                    height: 96,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    "Switchboard",
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    "Sign in with your Atlantis account",
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (_error != null) ...[
                    Panel(
                      color: theme.colorScheme.errorContainer,
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: isGlass
                              ? Colors.white
                              : theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (_busy && _known)
                    const Center(child: CircularProgressIndicator())
                  else if (Atlantis.A.signedIn && !_busy) ...[
                    // Only the network was missing: no need for the password.
                    FilledButton(
                      onPressed: _resume,
                      child: const Text("Try again"),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () async {
                        await Atlantis.A.signOut();
                        if (mounted) {
                          setState(() {
                            _error = null;
                            _known = false;
                          });
                        }
                      },
                      child: const Text("Use another account"),
                    ),
                  ] else
                    ..._form(),
                  const SizedBox(height: 24),
                  _links(),
                  const SizedBox(height: 8),
                  FutureBuilder(
                    future: _server,
                    builder: (context, snap) => Text(
                      "App ${MemoryState.A.applicationVersion}"
                      "${snap.hasData ? " · Server ${snap.data!.version}" : ""}",
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _form() => [
    AutofillGroup(
      child: Column(
        spacing: 12,
        children: [
          TextField(
            controller: _username,
            enabled: !_busy,
            autocorrect: false,
            autofillHints: const [AutofillHints.username],
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: "Username or email"),
          ),
          TextField(
            controller: _password,
            enabled: !_busy,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            textInputAction: _askCode
                ? TextInputAction.next
                : TextInputAction.done,
            decoration: const InputDecoration(labelText: "Password"),
            onSubmitted: _askCode ? null : (_) => _signIn(),
          ),
          if (_askCode)
            TextField(
              controller: _code,
              enabled: !_busy,
              autofocus: true,
              autocorrect: false,
              autofillHints: const [AutofillHints.oneTimeCode],
              decoration: const InputDecoration(
                labelText: "Two-factor code",
                helperText:
                    "From your authenticator app, or one of your recovery codes",
              ),
              onSubmitted: (_) => _signIn(),
            ),
        ],
      ),
    ),
    const SizedBox(height: 16),
    FilledButton(
      onPressed: _busy ? null : _signIn,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: _busy
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text("Sign in"),
      ),
    ),
    const SizedBox(height: 8),
    OutlinedButton(
      onPressed: _busy ? null : () => Navigator.pushNamed(context, "/register"),
      child: const Padding(
        padding: EdgeInsets.all(10),
        child: Text("Create an account"),
      ),
    ),
  ];

  Widget _links() => Wrap(
    alignment: WrapAlignment.center,
    children: [
      for (final (text, route) in const [
        ("About", "/about"),
        ("Privacy", "/privacy"),
        ("Terms", "/tos"),
      ])
        TextButton(
          onPressed: () => Navigator.pushNamed(context, route),
          child: Text(text),
        ),
    ],
  );
}
