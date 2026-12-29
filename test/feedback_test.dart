import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/feedback.dart';

void main() {
  String on(TargetPlatform platform, {bool web = false, String id = "123"}) =>
      "${feedbackAddress(platform: platform, web: web, appleId: id)}";

  test("feedback goes to BugVault in the store of the device", () {
    expect(
      on(TargetPlatform.android),
      "https://play.google.com/store/apps/details?id=com.zontreck.bugvault",
    );
    expect(on(TargetPlatform.iOS), "https://apps.apple.com/app/id123");
    expect(on(TargetPlatform.macOS), "macappstore://apps.apple.com/app/id123");
  });

  test("and to Atlantis everywhere else", () {
    expect(on(TargetPlatform.windows), ATLANTIS_URL);
    expect(on(TargetPlatform.linux), ATLANTIS_URL);
    for (final platform in TargetPlatform.values) {
      expect(on(platform, web: true), ATLANTIS_URL);
    }
    expect(on(TargetPlatform.iOS, id: ""), ATLANTIS_URL);
    expect(on(TargetPlatform.macOS, id: ""), ATLANTIS_URL);
  });
}
