import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/theme.dart';

class SBRegisterPage extends StatefulWidget {
  const SBRegisterPage({super.key});

  @override
  State<StatefulWidget> createState() => _RegisterState();
}

class _RegisterState extends State<SBRegisterPage> {
  final _form = GlobalKey<FormState>();
  final _username = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _agreed = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _username.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _register() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (!_form.currentState!.validate()) return;
    if (!_agreed) {
      setState(() => _error = "Please read and accept the terms first.");
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    var made = false;
    try {
      await Atlantis.A.register(_username.text, _email.text, _password.text);
      made = true;
      TextInput.finishAutofillContext();
      await Atlantis.A.signIn(_username.text, _password.text);
      await openAccount();
      if (mounted) {
        Navigator.pushNamedAndRemoveUntil(context, "/account", (_) => false);
      }
      return;
    } catch (e) {
      if (made && mounted) {
        // Trying again here would only say that the name is taken.
        showMessage(context, "Your account is ready. ${explain(e)}");
        Navigator.pushNamedAndRemoveUntil(context, "/login", (_) => false);
        return;
      }
      _error = explain(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SimplePage(
      title: "Create an account",
      width: 460,
      children: [
        Text(
          "Your account is with Atlantis, which Switchboard uses to know who "
          "you are. It works for our other apps too.",
          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 24),
        if (_error != null) ...[
          Panel(
            color: theme.colorScheme.errorContainer,
            padding: const EdgeInsets.all(12),
            child: Text(_error!),
          ),
          const SizedBox(height: 16),
        ],
        Form(
          key: _form,
          child: AutofillGroup(
            child: Column(
              spacing: 12,
              children: [
                TextFormField(
                  controller: _username,
                  enabled: !_busy,
                  autocorrect: false,
                  autofillHints: const [AutofillHints.newUsername],
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: "Username",
                    helperText: "3 to 16 letters, digits and underscores",
                  ),
                  validator: (v) =>
                      RegExp(r'^[A-Za-z0-9_]{3,16}$').hasMatch(v!.trim())
                      ? null
                      : "Use 3 to 16 letters, digits and underscores",
                ),
                TextFormField(
                  controller: _email,
                  enabled: !_busy,
                  autocorrect: false,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: "Email"),
                  validator: (v) =>
                      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v!.trim())
                      ? null
                      : "Enter an email address",
                ),
                TextFormField(
                  controller: _password,
                  enabled: !_busy,
                  obscureText: true,
                  autofillHints: const [AutofillHints.newPassword],
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: "Password",
                    helperText: "At least 8 characters",
                  ),
                  validator: (v) =>
                      v!.length < 8 ? "Use at least 8 characters" : null,
                ),
                TextFormField(
                  enabled: !_busy,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: "Password again",
                  ),
                  validator: (v) =>
                      v == _password.text ? null : "The passwords differ",
                  onFieldSubmitted: (_) => _register(),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        CheckboxListTile(
          value: _agreed,
          onChanged: _busy ? null : (v) => setState(() => _agreed = v!),
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text(
            "I accept the Terms of Service and the Privacy Policy",
          ),
        ),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            TextButton(
              onPressed: () => Navigator.pushNamed(context, "/tos"),
              child: const Text("Read the terms"),
            ),
            TextButton(
              onPressed: () => Navigator.pushNamed(context, "/privacy"),
              child: const Text("Read the privacy policy"),
            ),
          ],
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy ? null : _register,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Text(_busy ? "Creating your account…" : "Create account"),
          ),
        ),
      ],
    );
  }
}
