import 'package:flutter_test/flutter_test.dart';
import 'package:switchboard/dart/api.dart';
import 'package:switchboard/globalHelpers.dart';

void main() {
  test("production, unless somebody chose another server", () {
    for (final live in [true, false]) {
      expect(serverToUse(null, live: live), getMainServerURL());
      expect(
        serverToUse("https://own.example", live: live),
        "https://own.example",
      );
    }
    expect(serverToUse(getTestServerURL(), live: false), getTestServerURL());
    expect(serverToUse(getTestServerURL(), live: true), getMainServerURL());
  });
}
