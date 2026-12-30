import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/pages/drawn_seal.dart';
import 'package:switchboard/pages/progress_bar.dart';
import 'package:switchboard/pages/shatter.dart';
import 'package:switchboard/theme.dart';

enum SealSize {
  small("Small", 96),
  medium("Medium", 160),
  large("Large", 240),
  huge("Huge", 360);

  final String label;
  final double width;
  const SealSize(this.label, this.width);
}

/// Where on the page of an alter it is.
enum SealPlace {
  top("At the top"),
  name("Below the name"),
  fields("Among the fields"),
  bottom("At the bottom");

  final String label;
  const SealPlace(this.label);
}

enum SealSide {
  left("Left", Alignment.centerLeft),
  middle("Middle", Alignment.center),
  right("Right", Alignment.centerRight);

  final String label;
  final Alignment alignment;
  const SealSide(this.label, this.alignment);
}

/// How an alter has the Seal of Astara, if it is [on].
class SealLook {
  bool on;
  SealSize size;
  SealPlace place;
  SealSide side;

  SealLook({
    this.on = false,
    this.size = SealSize.medium,
    this.place = SealPlace.fields,
    this.side = SealSide.middle,
  });

  /// [js] is `[size, {where}]`, or empty if there is none. It is a list, as
  /// versions of the app that don't know it show nothing then.
  factory SealLook.read(dynamic js) {
    if (js is! List || js.isEmpty) return SealLook();
    final where = js.length > 1 && js[1] is Map ? js[1] as Map : const {};
    return SealLook(
      on: true,
      size: SealSize.values.asNameMap()[js[0]] ?? SealSize.medium,
      place: SealPlace.values.asNameMap()[where["place"]] ?? SealPlace.fields,
      side: SealSide.values.asNameMap()[where["side"]] ?? SealSide.middle,
    );
  }

  List<Object> toJson() => on
      ? [
          size.name,
          {"place": place.name, "side": side.name},
        ]
      : [];
}

/// The Seal of Astara. Tapping it breaks the app to pieces for a moment, or only
/// draws it anew, or does nothing, as the accessibility settings say.
class SealView extends StatefulWidget {
  final SealLook look;
  const SealView(this.look, {super.key});

  @override
  State<SealView> createState() => _SealViewState();
}

class _SealViewState extends State<SealView>
    with SingleTickerProviderStateMixin {
  static const _fading = 700;
  static const _all = _fading + ShatterStageState.drawing;

  late final _time = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: _all),
  );
  bool _hidden = false;

  /// It is a lot of movement for those who want little.
  bool get _still =>
      MemoryState.A.disableSealAnimation ||
      MediaQuery.disableAnimationsOf(context);

  void _play() {
    if (_still) return;
    if (_time.isAnimating) {
      // Tapped again, so that is enough of it.
      _time.reset();
      return;
    }
    if (MemoryState.A.disableSealShatter) {
      precacheImage(DrawnSeal.picture, context);
      _time.forward(from: 0).whenCompleteOrCancel(() {
        if (mounted) _time.reset();
      });
      return;
    }
    ShatterStage.of(context)?.play(
      drawn: 1,
      place: (stage) {
        if (!mounted) return null;
        final box = context.findRenderObject()! as RenderBox;
        return box.localToGlobal(Offset.zero, ancestor: stage) & box.size;
      },
      hide: (hidden) {
        if (mounted) setState(() => _hidden = hidden);
      },
    );
  }

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  Widget _frame(double size) {
    final now = _time.value * _all;
    if (now <= _fading) {
      // What is there goes, so that all of it is drawn anew.
      return Opacity(
        opacity: 1 - Curves.easeInOut.transform(now / _fading),
        child: DrawnSeal(size: size),
      );
    }
    return ShatterStageState.draw(
      (now - _fading) / ShatterStageState.drawing,
      size,
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final size = widget.look.size.width.clamp(0.0, room.maxWidth);
      return SizedBox.square(
        dimension: size,
        child: Semantics(
          button: !_still,
          image: true,
          label: "Seal of Astara",
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _still ? null : _play,
            child: Opacity(
              opacity: _hidden ? 0 : 1,
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _time,
                  builder: (_, _) => _frame(size),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Edits [look], which is changed at once. Then [onChanged] is called.
class SealField extends StatefulWidget {
  final SealLook look;
  final VoidCallback onChanged;
  const SealField({super.key, required this.look, required this.onChanged});

  @override
  State<SealField> createState() => _SealFieldState();
}

class _SealFieldState extends State<SealField> {
  void _change(VoidCallback change) {
    setState(change);
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final look = widget.look;
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Toggle(
            secondary: const Icon(Icons.auto_awesome),
            title: const Text("Seal of Astara"),
            subtitle: const Text("On the page of this alter, without a title"),
            value: look.on,
            onChanged: (v) => _change(() => look.on = v),
          ),
          if (look.on) ...[
            Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: look.side.alignment,
                child: SealView(look),
              ),
            ),
            Choices(
              title: "Size",
              all: SealSize.values,
              chosen: look.size,
              label: (s) => s.label,
              onChosen: (s) => _change(() => look.size = s),
            ),
            Choices(
              title: "Where",
              all: SealPlace.values,
              chosen: look.place,
              label: (p) => p.label,
              onChosen: (p) => _change(() => look.place = p),
            ),
            if (look.place == SealPlace.fields)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Text(
                  "Drag it to its place under Add or arrange fields.",
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            Choices(
              title: "Side",
              all: SealSide.values,
              chosen: look.side,
              label: (s) => s.label,
              onChosen: (s) => _change(() => look.side = s),
            ),
          ],
        ],
      ),
    );
  }
}
