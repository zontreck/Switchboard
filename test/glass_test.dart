import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';

void main() {
  tearDown(() => MemoryState.A.glassTheme = false);

  for (final glass in [false, true]) {
    group(glass ? "liquid glass" : "standard", () {
      setUp(() => MemoryState.A.glassTheme = glass);

      Future<void> show(WidgetTester tester, Widget child) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: getApplicationTheme(),
            home: Scaffold(body: Center(child: child)),
          ),
        );
        await tester.pumpAndSettle();
      }

      testWidgets("a toggle changes once, by its text or its switch", (
        tester,
      ) async {
        final got = <bool>[];
        Widget toggle(ValueChanged<bool>? change) =>
            Toggle(title: const Text("Count"), value: false, onChanged: change);
        await show(tester, toggle(got.add));
        await tester.tap(find.text("Count"));
        await tester.pumpAndSettle();
        expect(got, [true]);
        await tester.tap(find.byType(glass ? GlassSwitch : Switch));
        await tester.pumpAndSettle();
        expect(got, [true, true]);

        await show(tester, toggle(null));
        await tester.tap(find.text("Count"));
        await tester.tap(find.byType(glass ? GlassSwitch : Switch));
        await tester.pumpAndSettle();
        expect(got, [true, true]);
      });

      testWidgets("a chooser says what was chosen, null too", (tester) async {
        final got = <bool?>[];
        await show(
          tester,
          Chooser<bool?>(
            width: 40,
            choices: const [
              Choice(false, "No", Icons.close),
              Choice(null, "Open", Icons.remove),
              Choice(true, "Yes", Icons.check),
            ],
            chosen: true,
            onChanged: got.add,
          ),
        );
        expect(
          find.byType(GlassSegmentedControl),
          glass ? findsOneWidget : findsNothing,
        );
        await tester.tap(find.byIcon(Icons.close).first);
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.remove).first);
        await tester.pumpAndSettle();
        expect(got, [false, null]);
      });

      testWidgets("scrolling from a chooser changes nothing", (tester) async {
        final got = <bool?>[];
        await show(
          tester,
          ListView(
            children: [
              const SizedBox(height: 300),
              Center(
                child: Chooser<bool?>(
                  width: 40,
                  choices: const [
                    Choice(false, "No", Icons.close),
                    Choice(true, "Yes", Icons.check),
                  ],
                  chosen: false,
                  onChanged: got.add,
                ),
              ),
              const SizedBox(height: 2000),
            ],
          ),
        );
        final at = tester.getCenter(find.byIcon(Icons.check).first);
        final finger = await tester.startGesture(at);
        // Long enough to count as pressed.
        await tester.pump(const Duration(milliseconds: 200));
        for (var i = 0; i < 5; i++) {
          await finger.moveBy(const Offset(0, -30));
          await tester.pump();
        }
        await finger.up();
        await tester.pumpAndSettle();
        expect(
          tester.getCenter(find.byIcon(Icons.check).first).dy,
          lessThan(at.dy - 50),
        );
        expect(got, isEmpty);
      });

      testWidgets("a chooser goes back if the choice isn't kept", (
        tester,
      ) async {
        final got = <bool>[];
        late StateSetter again;
        await show(
          tester,
          StatefulBuilder(
            builder: (_, setState) {
              again = setState;
              return Chooser<bool>(
                width: 40,
                choices: const [
                  Choice(false, "No", Icons.close),
                  Choice(true, "Yes", Icons.check),
                ],
                chosen: false,
                onChanged: got.add,
              );
            },
          ),
        );
        for (var i = 1; i <= 2; i++) {
          await tester.tap(find.byIcon(Icons.check).first);
          await tester.pumpAndSettle();
          again(() {});
          await tester.pumpAndSettle();
          // It can be tried again.
          expect(got, List.filled(i, true));
        }
      });

      testWidgets("a tag is only removed by its cross", (tester) async {
        var removed = 0;
        await show(tester, Tag("little", onRemoved: () => removed++));
        await tester.tap(find.text("little"));
        await tester.pumpAndSettle();
        expect(removed, 0);
        await tester.tap(find.byIcon(glass ? Icons.close : Icons.clear));
        await tester.pumpAndSettle();
        expect(removed, 1);
      });

      testWidgets("buttons work, unless they are off", (tester) async {
        var pressed = 0;
        await show(
          tester,
          Column(
            children: [
              FilledButton(
                onPressed: () => pressed++,
                child: const Text("Save"),
              ),
              const FilledButton(onPressed: null, child: Text("Off")),
              FloatingButton(
                icon: const Icon(Icons.add),
                tooltip: "Add",
                onPressed: () => pressed++,
              ),
            ],
          ),
        );
        expect(
          find.byType(GlassContainer),
          glass ? findsNWidgets(3) : findsNothing,
        );
        await tester.tap(find.text("Save"));
        await tester.tap(find.text("Off"));
        await tester.tap(find.byTooltip("Add"));
        await tester.pumpAndSettle();
        expect(pressed, 2);
      });

      testWidgets("a slider can be dragged", (tester) async {
        var value = 0.0;
        await show(
          tester,
          StatefulBuilder(
            builder: (_, setState) => NumberSlider(
              value: value,
              max: 90,
              divisions: 18,
              label: "Darken",
              onChanged: (v) => setState(() => value = v),
            ),
          ),
        );
        await tester.drag(
          find.byType(glass ? GlassSlider : Slider),
          const Offset(150, 0),
        );
        await tester.pumpAndSettle();
        expect(value, greaterThan(0));
        expect(value % 5, 0);
      });
    });
  }
}
