import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/drawn_seal.dart';
import 'package:switchboard/pages/editAlter.dart';
import 'package:switchboard/pages/profile.dart';
import 'package:switchboard/pages/progress_bar.dart';
import 'package:switchboard/pages/shatter.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/payloads.dart';

void main() {
  tearDown(() => Atlantis.A.employee.value = false);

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
      child: ShatterStage(child: child!),
    ),
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  final seal = find.byType(DrawnSeal);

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
        {"style": "none", "motion": 4, "color": "red", "second": []},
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
                employee: true,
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
        ProgressView(
          Progress(percent: 50, motion: ProgressMotion.stripes),
          employee: false,
        ),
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
    expect(find.text("Atlantis logo"), findsNothing);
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

  testWidgets("employees can choose the logo", (tester) async {
    Atlantis.A.employee.value = true;
    tester.view
      ..physicalSize = const Size(420, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final a = alter([40]);
    await tester.pumpWidget(
      app(AlterFieldData(field: field, alter: a, onChanged: () {})),
    );
    await tester.tap(find.text("Look and animation"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Atlantis logo"));
    await tester.pumpAndSettle();
    expect(tester.widget<DrawnSeal>(seal).drawn, .4);
    expect(find.text("Animation"), findsNothing);
  });

  testWidgets("only employees show the logo", (tester) async {
    final a = alter(Progress(percent: 40, style: ProgressStyle.seal).toJson());
    Future<void> show(bool? employee) => tester.pumpWidget(
      app(
        AlterProfile(
          alter: a,
          system: SystemData(fields: [field], employee: employee),
        ),
      ),
    );
    await show(false);
    expect(seal, findsNothing);
    await show(true);
    expect(seal, findsOneWidget);
    // One's own.
    await show(null);
    expect(seal, findsNothing);
    Atlantis.A.employee.value = true;
    await tester.pumpWidget(const SizedBox());
    await show(null);
    expect(seal, findsOneWidget);
  });

  group("tapping the logo", () {
    Future<void> start(WidgetTester tester, {bool still = false}) async {
      await tester.pumpWidget(
        app(
          Padding(
            padding: const EdgeInsets.all(40),
            child: ProgressView(
              Progress(percent: 40, style: ProgressStyle.seal),
              employee: true,
            ),
          ),
          still: still,
        ),
      );
      await tester.tap(seal);
      await tester.pump();
      // Taking the picture of the app needs real time.
      final stage = tester.state<ShatterStageState>(find.byType(ShatterStage));
      for (var i = 0; i < 200 && seal.evaluate().length < 2; i++) {
        if (!stage.playing) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
    }

    DrawnSeal big(WidgetTester t) => t.widgetList<DrawnSeal>(seal).last;

    testWidgets("plays it in full, and comes back", (tester) async {
      await start(tester);
      expect(seal, findsNWidgets(2));
      final home = tester.getRect(seal.first);
      expect(tester.getRect(seal.last), rectMoreOrLessEquals(home, epsilon: 1));
      expect(big(tester).drawn, .4);
      double shown() => tester
          .widget<Opacity>(
            find.ancestor(of: seal.last, matching: find.byType(Opacity)).first,
          )
          .opacity;
      // Broken, and gone. Then drawn from the start, lit, and rewound to where
      // it was.
      await tester.pump(const Duration(milliseconds: 1700));
      expect(big(tester).size, greaterThan(home.width * 2));
      expect((big(tester).drawn, shown()), (.4, 1));
      await tester.pump(const Duration(milliseconds: 690));
      expect(shown(), lessThan(.01));
      await tester.pump(const Duration(milliseconds: 210));
      expect((big(tester).drawn, big(tester).written, shown()), (0, 0, 1));
      await tester.pump(const Duration(milliseconds: 300));
      expect(big(tester).drawn, inExclusiveRange(0, .1));
      await tester.pump(const Duration(milliseconds: 6500));
      expect(big(tester).drawn, 1);
      expect(big(tester).lit, greaterThan(.9));
      await tester.pump(const Duration(milliseconds: 1200));
      expect(big(tester).settled, greaterThan(.9));
      await tester.pump(const Duration(milliseconds: 1160));
      expect(big(tester).drawn, moreOrLessEquals(.4, epsilon: .001));
      await tester.pump(const Duration(milliseconds: 1600));
      expect(tester.getRect(seal.last), rectMoreOrLessEquals(home, epsilon: 1));
      await tester.pumpAndSettle();
      expect(seal, findsOneWidget);
      expect(tester.takeException(), null);
    });

    testWidgets("can be skipped, and the screen can turn", (tester) async {
      await start(tester);
      await tester.pump(const Duration(seconds: 3));
      await tester.tapAt(const Offset(20, 20));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1800));
      await tester.pump();
      expect(seal, findsOneWidget);

      await start(tester);
      expect(seal, findsNWidgets(2));
      tester.view.physicalSize = const Size(900, 700);
      addTearDown(tester.view.reset);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(seal, findsOneWidget);
      expect(tester.takeException(), null);
    });

    testWidgets("does nothing if things shouldn't move", (tester) async {
      await start(tester, still: true);
      expect(seal, findsOneWidget);
    });
  });
}
