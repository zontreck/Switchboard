import 'dart:math';

import 'package:libacflutter/utils/colorHelpers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/pages/color_list.dart';
import 'package:switchboard/pages/drawn_seal.dart';
import 'package:switchboard/pages/shatter.dart';
import 'package:switchboard/theme.dart';

enum ProgressStyle {
  bar("Bar"),
  blocks("Blocks"),
  dots("Dots"),
  liquid("Liquid"),
  ring("Ring"),

  /// Only for employees of Astara Studios, whose sign it is.
  seal("Atlantis logo");

  final String label;
  const ProgressStyle(this.label);
}

enum ProgressMotion {
  none("None"),
  fill("Fill up"),
  shine("Shine"),
  pulse("Pulse"),
  stripes("Stripes");

  final String label;
  const ProgressMotion(this.label);
}

enum ProgressSize {
  small("Small", 8, 72),
  medium("Medium", 16, 112),
  large("Large", 28, 168);

  final String label;

  /// How high a bar is, and how wide a ring.
  final double bar, ring;
  const ProgressSize(this.label, this.bar, this.ring);
}

/// How far something is, and how that looks.
class Progress {
  static const _usual = Color(0xFF7C4DFF);

  /// 0 to 100.
  int percent;
  ProgressStyle style;
  ProgressMotion motion;
  ProgressSize size;
  Color color;

  /// What [color] turns into on the way, if it does.
  Color? second;
  bool round;
  bool number;

  Progress({
    this.percent = 0,
    this.style = ProgressStyle.bar,
    this.motion = ProgressMotion.fill,
    this.size = ProgressSize.medium,
    this.color = _usual,
    this.second,
    this.round = true,
    this.number = true,
  });

  /// [js] is `[percent, {how it looks}]`. It is a list, as versions of the app
  /// that don't know it show nothing then.
  factory Progress.read(dynamic js) {
    if (js is! List || js.isEmpty) return Progress();
    final look = js.length > 1 && js[1] is Map ? js[1] as Map : const {};
    T one<T extends Enum>(List<T> all, String name, T usual) =>
        all.asNameMap()[look[name]] ?? usual;
    Color? color(String name) => ListedColor.read(look[name])?.color;
    return Progress(
      percent: js[0] is num ? (js[0] as num).clamp(0, 100).round() : 0,
      style: one(ProgressStyle.values, "style", ProgressStyle.bar),
      motion: one(ProgressMotion.values, "motion", ProgressMotion.fill),
      size: one(ProgressSize.values, "size", ProgressSize.medium),
      color: color("color") ?? _usual,
      second: color("second"),
      round: look["round"] != false,
      number: look["number"] != false,
    );
  }

  List<Object> toJson() => [
    percent,
    {
      "style": style.name,
      "motion": motion.name,
      "size": size.name,
      "color": Color2List(color),
      if (second case final second?) "second": Color2List(second),
      "round": round,
      "number": number,
    },
  ];
}

/// Shows [progress]. Without [employee], there is a bar instead of the seal.
class ProgressView extends StatefulWidget {
  final Progress progress;
  final bool employee;
  const ProgressView(this.progress, {super.key, required this.employee});

  @override
  State<ProgressView> createState() => _ProgressViewState();
}

class _ProgressViewState extends State<ProgressView>
    with SingleTickerProviderStateMixin {
  late final _time = AnimationController(vsync: this);
  (ProgressMotion, ProgressStyle, bool)? _running;

  void _run() {
    final Progress(:motion, :style) = widget.progress;
    final still = MediaQuery.disableAnimationsOf(context);
    if (_running == (motion, style, still)) return;
    _running = (motion, style, still);
    if (still || motion == ProgressMotion.none) {
      _time.stop();
      _time.value = 1;
      return;
    }
    _time.duration = Duration(
      milliseconds: switch (motion) {
        ProgressMotion.shine => 2400,
        ProgressMotion.pulse => 2000,
        _ => 1200,
      },
    );
    if (motion == ProgressMotion.fill) {
      _time.forward(from: 0);
    } else {
      _time.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void didUpdateWidget(ProgressView old) {
    super.didUpdateWidget(old);
    _run();
  }

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.progress;
    final style = p.style == ProgressStyle.seal && !widget.employee
        ? ProgressStyle.bar
        : p.style;
    final text = Theme.of(context).textTheme;
    final number = p.number
        ? Text(
            "${p.percent}%",
            style: style == ProgressStyle.ring && p.size != ProgressSize.small
                ? text.titleLarge
                : text.labelLarge,
          )
        : null;
    Widget painted(Size size) => RepaintBoundary(
      child: AnimatedBuilder(
        animation: _time,
        builder: (_, _) => CustomPaint(
          size: size,
          painter: _ProgressPainter(
            progress: p,
            style: style,
            time: _time.value,
            moving: _time.isAnimating,
            track: Theme.of(
              context,
            ).colorScheme.onSurface.withValues(alpha: .16),
          ),
        ),
      ),
    );
    return Semantics(
      label: "${p.percent} percent",
      excludeSemantics: style != ProgressStyle.seal,
      child: switch (style) {
        ProgressStyle.seal => Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            _SealProgress(drawn: p.percent / 100, size: p.size.ring * 1.3),
            ?number,
          ],
        ),
        ProgressStyle.ring => Stack(
          alignment: Alignment.center,
          children: [painted(Size.square(p.size.ring)), ?number],
        ),
        _ => ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Row(
            spacing: 12,
            children: [
              Expanded(child: painted(Size(double.infinity, p.size.bar))),
              ?number,
            ],
          ),
        ),
      },
    );
  }
}

/// The seal, drawn so far. Tapping it breaks the app to pieces for a moment.
class _SealProgress extends StatefulWidget {
  final double drawn;
  final double size;
  const _SealProgress({required this.drawn, required this.size});

  @override
  State<_SealProgress> createState() => _SealProgressState();
}

class _SealProgressState extends State<_SealProgress> {
  bool _hidden = false;

  void _play() {
    // It is a lot of movement for those who want little.
    if (MediaQuery.disableAnimationsOf(context)) return;
    ShatterStage.of(context)?.play(
      drawn: widget.drawn,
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
  Widget build(BuildContext context) => SizedBox.square(
    dimension: widget.size,
    child: Semantics(
      button: true,
      label: "Seal of Astara",
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _play,
        child: Opacity(
          opacity: _hidden ? 0 : 1,
          child: RepaintBoundary(
            child: DrawnSeal(
              size: widget.size,
              drawn: widget.drawn,
              written: widget.drawn,
              settled: widget.drawn >= 1 ? 1 : 0,
            ),
          ),
        ),
      ),
    ),
  );
}

class _ProgressPainter extends CustomPainter {
  final Progress progress;
  final ProgressStyle style;

  /// Where the animation is, 0 to 1.
  final double time;
  final bool moving;
  final Color track;
  _ProgressPainter({
    required this.progress,
    required this.style,
    required this.time,
    required this.moving,
    required this.track,
  });

  static const _parts = 10;

  @override
  void paint(Canvas canvas, Size size) {
    final motion = progress.motion;
    var share = progress.percent / 100;
    if (motion == ProgressMotion.fill) {
      share *= Curves.easeOutCubic.transform(time);
    }
    final bright = moving && motion == ProgressMotion.pulse
        ? .7 + .3 * cos(time * 2 * pi)
        : 1.0;
    Color shown(Color c) => c.withValues(alpha: c.a * bright);
    final from = shown(progress.color);
    final to = shown(progress.second ?? progress.color);
    final all = Offset.zero & size;
    if (style == ProgressStyle.ring) {
      return _ring(canvas, all, share, from, to);
    }

    final h = size.height, w = size.width;
    final corner = Radius.circular(progress.round ? h / 2 : 0);
    final shape = Path();
    switch (style) {
      case ProgressStyle.blocks:
        final gap = h / 4;
        final wide = (w - gap * (_parts - 1)) / _parts;
        for (var i = 0; i < _parts; i++) {
          shape.addRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(i * (wide + gap), 0, wide, h),
              Radius.circular(progress.round ? min(h, wide) / 4 : 0),
            ),
          );
        }
      case ProgressStyle.dots:
        final wide = min(h, w / _parts);
        for (var i = 0; i < _parts; i++) {
          final dot = Rect.fromLTWH(
            i * (w - wide) / (_parts - 1),
            (h - wide) / 2,
            wide,
            wide,
          );
          progress.round ? shape.addOval(dot) : shape.addRect(dot);
        }
      default:
        shape.addRRect(RRect.fromRectAndRadius(all, corner));
    }
    canvas.drawPath(shape, Paint()..color = track);
    if (share <= 0) return;

    canvas.save();
    canvas.clipPath(shape);
    final end = w * share;
    final filled = Path();
    if (style == ProgressStyle.liquid && share < 1) {
      // Its end is a wave.
      final high = min(h * .35, min(end, w - end));
      filled.moveTo(0, 0);
      for (var i = 0; i <= 16; i++) {
        final y = h * i / 16;
        filled.lineTo(end + high * sin(i / 16 * 2 * pi + time * 2 * pi), y);
      }
      filled
        ..lineTo(0, h)
        ..close();
    } else if (style == ProgressStyle.bar) {
      filled.addRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, end, h), corner),
      );
    } else {
      filled.addRect(Rect.fromLTWH(0, 0, end, h));
    }
    canvas.drawPath(
      filled,
      Paint()..shader = LinearGradient(colors: [from, to]).createShader(all),
    );
    if (moving) {
      canvas.clipPath(filled);
      if (motion == ProgressMotion.shine) {
        final wide = max(40.0, w * .2);
        final light = Rect.fromLTWH(
          -wide + (end + wide) * min(1, time * 1.6),
          0,
          wide,
          h,
        );
        canvas.drawRect(
          light,
          Paint()
            ..shader = LinearGradient(
              colors: [
                Colors.white.withValues(alpha: 0),
                Colors.white.withValues(alpha: .6),
                Colors.white.withValues(alpha: 0),
              ],
            ).createShader(light),
        );
      }
    }
    if (motion == ProgressMotion.stripes) {
      canvas.clipPath(filled);
      final wide = max(8.0, h * .7);
      final stripes = Path();
      for (
        var x = -h - 2 * wide + time % 1 * 2 * wide;
        x < end;
        x += 2 * wide
      ) {
        stripes.addPolygon([
          Offset(x + h, 0),
          Offset(x + h + wide, 0),
          Offset(x + wide, h),
          Offset(x, h),
        ], true);
      }
      canvas.drawPath(
        stripes,
        Paint()..color = Colors.white.withValues(alpha: .22),
      );
    }
    canvas.restore();
  }

  void _ring(Canvas canvas, Rect all, double share, Color from, Color to) {
    final wide = all.width * .11;
    final circle = all.deflate(wide / 2);
    Paint line(Color color) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = wide
      ..strokeCap = progress.round ? StrokeCap.round : StrokeCap.butt
      ..color = color;
    canvas.drawArc(circle, 0, 2 * pi, false, line(track));
    if (share <= 0) return;
    final long = 2 * pi * share;
    // In pieces, as a gradient around would have a seam below the round end.
    final steps = from == to ? 1 : max(2, (share * 90).ceil());
    for (var i = steps - 1; i >= 0; i--) {
      canvas.drawArc(
        circle,
        -pi / 2 + long * i / steps,
        long / steps,
        false,
        line(Color.lerp(from, to, share * i / max(1, steps - 1))!),
      );
    }
    final light = line(Colors.white.withValues(alpha: .3))
      ..strokeCap = StrokeCap.butt;
    if (moving && progress.motion == ProgressMotion.shine) {
      final t = min(1.0, time * 1.6);
      final part = min(.5, long * .3);
      canvas.drawArc(circle, -pi / 2 + (long - part) * t, part, false, light);
    } else if (progress.motion == ProgressMotion.stripes) {
      const each = pi / 12;
      for (var a = -each + time % 1 * each; a < long; a += each) {
        final start = max(0.0, a), stop = min(long, a + each / 2);
        if (stop > start) {
          canvas.drawArc(circle, -pi / 2 + start, stop - start, false, light);
        }
      }
    }
  }

  // [progress] is changed in place, so there is nothing to compare.
  @override
  bool shouldRepaint(_ProgressPainter old) => true;
}

/// Edits [progress], which is changed at once. Then [onChanged] is called.
class ProgressField extends StatefulWidget {
  final String label;
  final Progress progress;
  final VoidCallback onChanged;
  const ProgressField({
    super.key,
    required this.label,
    required this.progress,
    required this.onChanged,
  });

  @override
  State<ProgressField> createState() => _ProgressFieldState();
}

class _ProgressFieldState extends State<ProgressField> {
  void _change(VoidCallback change) {
    setState(change);
    widget.onChanged();
  }

  Widget _choices<T>(
    String title,
    List<T> all,
    T chosen,
    String Function(T) label,
    void Function(T) choose,
  ) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelLarge),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final one in all)
              Tag(
                label(one),
                selected: one == chosen,
                checkmark: false,
                onTap: () => _change(() => choose(one)),
              ),
          ],
        ),
      ],
    ),
  );

  Future<void> _pick(Color from, void Function(Color) set) async {
    final picked = await pickColor(context, widget.label, from);
    if (picked != null && mounted) _change(() => set(picked));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Atlantis.A.employee,
    builder: (context, _) {
      final p = widget.progress;
      final employee = Atlantis.A.isEmployee;
      final seal = employee && p.style == ProgressStyle.seal;
      return Panel(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              leading: const Icon(Icons.linear_scale),
              title: Text(widget.label),
              subtitle: Text(
                seal
                    ? "${p.percent}% drawn. Tap the logo to see it play."
                    : "${p.percent}%",
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Center(child: ProgressView(p, employee: employee)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: NumberSlider(
                value: p.percent.toDouble(),
                max: 100,
                divisions: 100,
                label: "${p.percent} percent",
                onChanged: (v) => _change(() => p.percent = v.round()),
              ),
            ),
            ExpansionTile(
              leading: const Icon(Icons.tune),
              title: const Text("Look and animation"),
              shape: const Border(),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              childrenPadding: const EdgeInsets.only(top: 8, bottom: 8),
              children: [
                _choices(
                  "Style",
                  [
                    for (final s in ProgressStyle.values)
                      if (employee || s != ProgressStyle.seal) s,
                  ],
                  p.style,
                  (s) => s.label,
                  (s) => p.style = s,
                ),
                _choices(
                  "Size",
                  ProgressSize.values,
                  p.size,
                  (s) => s.label,
                  (s) => p.size = s,
                ),
                // The seal has its own colors and its own animation.
                if (!seal) ...[
                  _choices(
                    "Animation",
                    ProgressMotion.values,
                    p.motion,
                    (m) => m.label,
                    (m) => p.motion = m,
                  ),
                  ListTile(
                    leading: CircleAvatar(backgroundColor: p.color),
                    title: const Text("Color"),
                    subtitle: Text(colorCode(p.color)),
                    onTap: () => _pick(p.color, (c) => p.color = c),
                  ),
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: p.second ?? Colors.white12,
                    ),
                    title: const Text("Second color"),
                    subtitle: Text(
                      p.second == null
                          ? "None. With one, the first turns into it"
                          : colorCode(p.second!),
                    ),
                    trailing: p.second == null
                        ? null
                        : IconButton(
                            tooltip: "Remove the second color",
                            onPressed: () => _change(() => p.second = null),
                            icon: const Icon(Icons.close),
                          ),
                    onTap: () =>
                        _pick(p.second ?? p.color, (c) => p.second = c),
                  ),
                  Toggle(
                    title: const Text("Round shapes"),
                    value: p.round,
                    onChanged: (v) => _change(() => p.round = v),
                  ),
                ],
                Toggle(
                  title: const Text("Show the number"),
                  value: p.number,
                  onChanged: (v) => _change(() => p.number = v),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}
