import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:switchboard/dart/storage.dart';

/// Signs this phone up for notifications while somebody is signed in. They tell
/// of friends, and of what is announced in Atlantis, and come from the
/// Switchboard server. The native side is Push.swift and Push.kt.
class Push {
  static Push A = Push();

  static const _channel = MethodChannel("switchboard/push");

  /// Computers have Atlantis itself, which shows what is announced.
  static bool get isPhone =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  /// What the server knows this phone by, once it does.
  String? _token;
  bool get signedUp => _token != null;

  /// Counts the sign-outs, so that one isn't undone by a sign-up that was
  /// still under way.
  int _left = 0;

  Future<void>? _signingUp;

  /// Every time somebody gets in, as the phone's token can change. Asks for
  /// permission the first time. Never throws: the app is fine without.
  Future<void> signUp() async {
    if (!isPhone) return;
    final mine = _signingUp ??= _signUp();
    await mine;
    if (identical(mine, _signingUp)) _signingUp = null;
  }

  Future<void> _signUp() async {
    final left = _left;
    try {
      final server = await NetworkInterface.getPush();
      if (!server.available || left != _left) return;
      final phone = await _channel.invokeMapMethod<String, dynamic>(
        "signUp",
        server.android,
      );
      // Null without permission.
      if (phone == null || left != _left) return;
      await NetworkInterface.addPhone(phone);
      if (left != _left) return;
      _token = phone["token"] as String;
    } catch (e) {
      debugPrint("No notifications: $e");
    }
  }

  /// Tells the server to forget this phone, while still signed in.
  Future<void> _forgetHere() async {
    final token = _token;
    _token = null;
    if (token == null) return;
    try {
      await NetworkInterface.removePhone(
        token,
      ).timeout(const Duration(seconds: 5));
    } catch (e) {
      // Without a connection. The phone's token ends below, too.
      debugPrint("The server still knows this phone: $e");
    }
  }

  /// Before the server is changed or somebody signs out.
  Future<void> leave() async {
    if (!isPhone) return;
    _left++;
    _signingUp = null;
    await _forgetHere();
  }

  /// Ends notifications on the phone's side. Works without a connection, and
  /// when Atlantis ended the session.
  Future<void> signOff() async {
    if (!isPhone) return;
    _left++;
    _signingUp = null;
    _token = null;
    try {
      await _channel.invokeMethod<void>("signOff");
    } catch (e) {
      debugPrint("Couldn't end notifications: $e");
    }
  }

  /// Whether the phone's own settings let Switchboard show any.
  Future<bool> allowed() async {
    try {
      return await _channel.invokeMethod<bool>("allowed") ?? true;
    } catch (_) {
      return true;
    }
  }
}
