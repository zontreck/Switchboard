import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/editAlter.dart';
import 'package:switchboard/pages/profile.dart';
import 'package:switchboard/pages/progress_bar.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/payloads.dart';

void main() {
  final field = ServerField(
    fieldID: UUID.v4(),
    fieldName: "Healing",
    fieldType: ServerFieldType.ProgressBar,
    sortOrder: 0,
  );
  Alter alter([Object? data]) {
    final alter = Alter.decode(
      (json.decode(File("test/fixtures/system.json").readAsStringSync())
              as Map)["/alters"]["data"]["alters"][0]
          as Map<String, dynamic>,
    );
    if (data != null) {
      alter.addOrUpdateField(
        ServerFieldData(id: field.fieldID, data: {"type": 6, "data": data}),
      );
    }
    return alter;
  }

  Widget app(Widget child, {bool still = false}) => MaterialApp(
    localizationsDelegates: widgetPackages,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: still),
      child: child!,
    ),
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  test("is read, whatever is there", () {
    final all = Progress(
      percent: 73,
      style: ProgressStyle.liquid,
      motion: ProgressMotion.pulse,
      size: ProgressSize.large,
      color: const Color(0xFF102030),
      second: const Color(0xFF405060),
      round: false,
      number: false,
    ).toJson();
    expect(Progress.read(json.decode(json.encode(all))).toJson(), all);
    final usual = Progress().toJson();
    for (final odd in [
      null,
      "x",
      7,
      [],
      ["x", 3],
      [
        0,
        // There was one with the seal, before 0.4.4.
        {"style": "seal", "motion": 4, "color": "red", "second": []},
      ],
    ]) {
      expect(Progress.read(odd).toJson(), usual);
    }
    expect(Progress.read([400]).percent, 100);
    expect(Progress.read([-4]).percent, 0);
  });

  testWidgets("every look can be shown", (tester) async {
    for (final style in ProgressStyle.values) {
      for (final motion in ProgressMotion.values) {
        for (final percent in [0, 3, 55, 100]) {
          await tester.pumpWidget(
            app(
              ProgressView(
                Progress(
                  percent: percent,
                  style: style,
                  motion: motion,
                  second: percent == 55 ? Colors.red : null,
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 700));
          expect(find.text("$percent%"), findsOneWidget);
          expect(tester.takeException(), null);
        }
      }
    }
  });

  testWidgets("doesn't move for those who don't want it", (tester) async {
    await tester.pumpWidget(
      app(
        ProgressView(Progress(percent: 50, motion: ProgressMotion.stripes)),
        still: true,
      ),
    );
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets("can be edited, and shown", (tester) async {
    tester.view
      ..physicalSize = const Size(420, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final a = alter();
    var changes = 0;
    await tester.pumpWidget(
      app(AlterFieldData(field: field, alter: a, onChanged: () => changes++)),
    );
    await tester.tap(find.byType(Slider));
    await tester.tap(find.text("Look and animation"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Blocks"));
    await tester.tap(find.text("Large"));
    await tester.tap(find.text("None"));
    await tester.tap(find.text("Show the number"));
    await tester.pumpAndSettle();
    expect(changes, 5);
    final saved = a.getDataByFieldID(field.fieldID).data;
    expect(saved["type"], 6);
    expect(saved["data"][0], 50);
    expect(saved["data"][1], containsPair("style", "blocks"));
    expect(saved["data"][1], containsPair("size", "large"));
    expect(saved["data"][1], containsPair("motion", "none"));
    expect(saved["data"][1], containsPair("number", false));

    await tester.pumpWidget(
      app(
        AlterProfile(
          alter: a,
          system: SystemData(fields: [field]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("Healing"), findsOneWidget);
    expect(find.byType(ProgressView), findsOneWidget);
  });
}
