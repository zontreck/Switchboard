import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:switchboard/dart/codecs/octocon_format.dart';

void main() {
  test("Octocon data is the same after writing and reading it", () {
    final start = DateTime(2026, 1, 2), end = DateTime(2026, 1, 3);
    final data = OctoconData()
      ..alters.add(
        OctoAlterBuilder()
            .withID(id: 1)
            .withDescription(desc: "desc")
            .withName(name: "Test 1")
            .withPronouns(pronouns: "she/her")
            .build(),
      )
      ..user = OctoconUser(
        id: "8c3a1f0e-5b1d-4c55-9d0e-0a7f3f1f2b11",
        description: "test description",
        fields: [],
        username: "usertest",
        avatarUrl: "",
      )
      ..fronts.add(
        OctoconFront(
          id: "8c3a1f0e-5b1d-4c55-9d0e-0a7f3f1f2b12",
          comment: "",
          timeStart: start,
          timeEnd: end,
          alterId: 1,
        ),
      );
    final read = OctoconData.fromJson(json.encode(data.toJson()));
    expect(read.user.username, "usertest");
    expect(read.alters.single.name, "Test 1");
    expect(json.encode(read.toJson()), json.encode(data.toJson()));
  });
}
