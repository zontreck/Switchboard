import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/editAlter.dart';
import 'package:switchboard/pages/profile.dart';
import 'package:switchboard/pages/seal_field.dart';
import 'package:switchboard/pages/settings_categories/accessibility.dart';
import 'package:switchboard/pages/settings_categories/editFields.dart';
import 'package:switchboard/pages/shatter.dart';
import 'package:switchboard/pages/drawn_seal.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/payloads.dart';

void main() {
  tearDown(() {
    Atlantis.A.employee.value = false;
    MemoryState.A.reset();
  });

  final field = ServerField(
    fieldID: UUID.v4(),
    fieldName: ServerFieldType.sealName,
    fieldType: ServerFieldType.Seal,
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
        ServerFieldData(id: field.fieldID, data: {"type": 7, "data": data}),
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
    final all = SealLook(
      on: true,
      size: SealSize.huge,
      place: SealPlace.name,
      side: SealSide.left,
    ).toJson();
    expect(SealLook.read(json.decode(json.encode(all))).toJson(), all);
    for (final none in [null, "x", 7, []]) {
      expect(SealLook.read(none).on, isFalse);
    }
    final usual = SealLook(on: true).toJson();
    for (final odd in [
      [3],
      ["giant", 4],
      [
        "x",
        {"place": 1, "side": "up"},
      ],
    ]) {
      expect(SealLook.read(odd).toJson(), usual);
    }
  });

  testWidgets("employees can add it, at any size and place", (tester) async {
    Atlantis.A.employee.value = true;
    tester.view
      ..physicalSize = const Size(420, 2000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final a = alter();
    final role = ServerField(
      fieldID: UUID.v4(),
      fieldName: "Role",
      fieldType: ServerFieldType.PlainText,
      sortOrder: 1,
    );
    a.addOrUpdateField(
      ServerFieldData(id: role.fieldID, data: {"type": 0, "data": "Host"}),
    );
    Future<void> edit(String choice) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        app(AlterFieldData(field: field, alter: a, onChanged: () {})),
      );
      await tester.tap(find.text(choice).last);
      await tester.pumpAndSettle();
    }

    Future<Rect> shown() async {
      await tester.pumpWidget(
        app(
          AlterProfile(
            alter: a,
            system: SystemData(fields: [field, role]),
          ),
        ),
      );
      await tester.pump();
      // It has no title.
      expect(find.text(ServerFieldType.sealName), findsNothing);
      return tester.getRect(seal);
    }

    double y(Finder f) => tester.getCenter(f).dy;
    await tester.pumpWidget(
      app(
        AlterProfile(
          alter: a,
          system: SystemData(fields: [field, role]),
        ),
      ),
    );
    expect(seal, findsNothing);

    await edit(ServerFieldType.sealName);
    var at = await shown();
    expect(at.size, const Size.square(160));
    expect(at.center.dx, 210);
    expect(at.center.dy, lessThan(y(find.text("Role"))));
    expect(at.center.dy, greaterThan(y(find.text(a.name))));
    await edit("Large");
    await edit("Left");
    await edit("At the top");
    at = await shown();
    expect(at.size, const Size.square(240));
    expect(at.left, 0);
    expect(at.bottom, lessThan(y(find.byType(ProfileHeader))));
    await edit("Huge");
    await edit("Right");
    await edit("At the bottom");
    at = await shown();
    expect(at.right, 420);
    expect(at.top, greaterThan(y(find.text("Host"))));
    await edit("Below the name");
    at = await shown();
    expect(at.top, greaterThan(y(find.text(a.name))));
    await edit(ServerFieldType.sealName);
    expect(a.getDataByFieldID(field.fieldID).data["data"], isEmpty);
  });

  testWidgets("only employees show it", (tester) async {
    final a = alter(SealLook(on: true).toJson());
    Future<void> show(bool? employee) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        app(
          AlterProfile(
            alter: a,
            system: SystemData(fields: [field], employee: employee),
          ),
        ),
      );
    }

    await show(false);
    expect(seal, findsNothing);
    await show(true);
    expect(seal, findsOneWidget);
    // One's own.
    await show(null);
    expect(seal, findsNothing);
    Atlantis.A.employee.value = true;
    await show(null);
    expect(seal, findsOneWidget);
  });

  testWidgets("only employees can make the field, and only one", (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(420, 2000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> make({ServerField? field, bool can = false}) =>
        tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            localizationsDelegates: widgetPackages,
            home: EditFieldPage(field: field, canHaveSeal: can),
          ),
        );
    final choice = find.text(ServerFieldType.sealName);
    await make();
    expect(choice, findsNothing);
    await make(can: true);
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(choice);
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    // There is nothing about it to change, but it can go.
    await make(field: field);
    expect(find.byType(TextField), findsNothing);
    expect(find.text("Save"), findsNothing);
    expect(find.text("Short text"), findsNothing);
    expect(find.text("Delete"), findsOneWidget);
  });

  group("tapping a seal", () {
    Future<void> start(WidgetTester tester, {bool still = false}) async {
      await tester.pumpWidget(
        app(
          Padding(
            padding: const EdgeInsets.all(40),
            child: SealView(SealLook(on: true, size: SealSize.small)),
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
      expect(big(tester).drawn, 1);
      double shown() => tester
          .widget<Opacity>(
            find.ancestor(of: seal.last, matching: find.byType(Opacity)).first,
          )
          .opacity;
      // Broken, and gone. Then drawn from the start, lit, and back to where
      // it was.
      await tester.pump(const Duration(milliseconds: 1700));
      expect(big(tester).size, greaterThan(home.width * 2));
      expect(big(tester).drawn, 1);
      expect(shown(), moreOrLessEquals(1, epsilon: .001));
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
      await tester.pump(const Duration(milliseconds: 1850));
      expect(big(tester).drawn, 1);
      expect(big(tester).settled, moreOrLessEquals(1, epsilon: .001));
      expect(tester.getRect(seal.last), rectMoreOrLessEquals(home, epsilon: 2));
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

    testWidgets("only draws it anew without the shattering", (tester) async {
      MemoryState.A.disableSealShatter = true;
      await start(tester);
      expect(
        tester.state<ShatterStageState>(find.byType(ShatterStage)).playing,
        isFalse,
      );
      expect(seal, findsOneWidget);
      final home = tester.getRect(seal);
      await tester.pump(const Duration(milliseconds: 1000));
      expect(big(tester).drawn, 0);
      await tester.pump(const Duration(milliseconds: 3000));
      expect(big(tester).drawn, inExclusiveRange(0, 1));
      expect(tester.getRect(seal), home);
      await tester.pumpAndSettle();
      expect((big(tester).drawn, big(tester).settled), (1, 1));
      // A second tap ends it.
      await tester.tap(seal);
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      expect(big(tester).drawn, lessThan(1));
      await tester.tap(seal);
      await tester.pump();
      expect(big(tester).drawn, 1);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets("does nothing without the animation", (tester) async {
      MemoryState.A.disableSealAnimation = true;
      await start(tester);
      expect(seal, findsOneWidget);
      expect(big(tester).drawn, 1);
      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  testWidgets("the accessibility settings are kept", (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(app(const SizedBox()));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: widgetPackages,
        home: const AccessibilitySettings(),
      ),
    );
    await tester.tap(find.text("Turn off the shatter animation"));
    await tester.pump();
    expect(MemoryState.A.disableSealShatter, isTrue);
    expect(MemoryState.A.disableSealAnimation, isFalse);
    await tester.tap(find.text("Turn off the seal animation"));
    await tester.pump();
    // The first is part of the second, so it can't be changed now.
    await tester.tap(find.text("Turn off the shatter animation"));
    await tester.pump();
    expect(MemoryState.A.disableSealShatter, isTrue);
    final js = json.decode(json.encode(MemoryState.A.toJson()));
    MemoryState.A.reset();
    expect(MemoryState.A.disableSealShatter, isFalse);
    expect(MemoryState.A.disableSealAnimation, isFalse);
    MemoryState.A.fromJson(js);
    expect(MemoryState.A.disableSealShatter, isTrue);
    expect(MemoryState.A.disableSealAnimation, isTrue);
  });
}
