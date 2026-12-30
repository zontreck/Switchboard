import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/push.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/network.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// Reads who is signed in from the Switchboard server. An Atlantis account that
/// is new here gets its place there by this.
Future<void> openAccount() async {
  final reply = await NetworkInterface.getUser("");
  if (!reply.success || reply.data == null) {
    throw Exception(switch (reply.reason) {
      ServerErrorCodes.error_account_banned =>
        "This account can't use Switchboard any more.",
      ServerErrorCodes.error_auth_unavailable =>
        "The Switchboard server can't reach Atlantis. Try again in a moment.",
      _ => "The Switchboard server said no (${reply.reason}).",
    });
  }
  MemoryState.A.currentUser = reply.data!;
  MemoryState.A.background.value = reply.data!.background;
  unawaited(Atlantis.A.checkAccount());
  unawaited(Push.A.signUp());
}

/// For when the background may have changed on the server, as by an import.
Future<void> readBackground() async {
  try {
    if ((await NetworkInterface.getUser("")).data case final user?) {
      MemoryState.A.background.value = user.background;
    }
  } catch (e) {
    print("The background isn't known: $e");
  }
}

/// Forgets everything about the person, and shows the login page.
Future<void> leaveAccount() async {
  await Push.A.leave();
  await Atlantis.A.signOut();
  _forget();
}

void _forget() {
  unawaited(Push.A.signOff());
  MemoryState.A.currentUser.ID = UUID.ZERO;
  MemoryState.A.background.value = null;
  NetworkCaches.registry.clear();
  flushImageCaches();
  navigatorKey.currentState?.pushNamedAndRemoveUntil("/login", (_) => false);
}

/// For when Atlantis ends the session, such as after a password change.
void watchSession() {
  Atlantis.A.onSignedOut = () {
    if (MemoryState.A.currentUser.ID != UUID.ZERO) _forget();
  };
}

/// What to tell somebody about [error].
String explain(Object error) => switch (error) {
  AtlantisException(:final message) => message,
  _ when "$error".startsWith("Exception: ") => "$error".substring(11),
  _ => "Switchboard can't be reached. Check your connection and try again.",
};
