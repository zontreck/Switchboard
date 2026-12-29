import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/theme.dart';
import 'package:url_launcher/url_launcher.dart';

/// The number of BugVault in the App Store, for iOS and macOS alike: "Apple ID"
/// in App Store Connect, under App Information. While it is empty, Apple
/// devices open Atlantis instead.
const String BUGVAULT_APPLE_ID = "";

const String _bugVault = "com.zontreck.bugvault";

/// Where to report bugs and ask for features: BugVault in the store of this
/// device, or Atlantis where there is none.
Uri feedbackAddress({
  required TargetPlatform platform,
  required bool web,
  String appleId = BUGVAULT_APPLE_ID,
}) => Uri.parse(switch (platform) {
  TargetPlatform.android when !web =>
    "https://play.google.com/store/apps/details?id=$_bugVault",
  TargetPlatform.iOS when !web && appleId.isNotEmpty =>
    "https://apps.apple.com/app/id$appleId",
  // This opens the App Store itself, and not a browser.
  TargetPlatform.macOS when !web && appleId.isNotEmpty =>
    "macappstore://apps.apple.com/app/id$appleId",
  _ => ATLANTIS_URL,
});

Future<void> openFeedback(BuildContext context) async {
  final address = feedbackAddress(platform: defaultTargetPlatform, web: kIsWeb);
  final opened = await launchUrl(
    address,
    mode: LaunchMode.externalApplication,
  ).catchError((_) => false);
  if (!opened && context.mounted) {
    showMessage(context, "This couldn't be opened: $address");
  }
}
