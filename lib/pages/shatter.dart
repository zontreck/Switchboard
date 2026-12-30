import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/pages/drawn_seal.dart';

/// Around the whole app, so that it can break into pieces: they fall away, the
/// Seal of Astara is drawn as when Atlantis starts, and all comes back.
class ShatterStage extends StatefulWidget {
  final Widget child;
  const ShatterStage({super.key, required this.child});

  static ShatterStageState? of(BuildContext context) =>
      context.findAncestorStateOfType<ShatterStageState>();

  @override
  State<ShatterStage> createState() => ShatterStageState();
}

class ShatterStageState extends State<ShatterStage>
    with SingleTickerProviderStateMixin {
  static const _breaking = 1700,
      _fading = 700,
      drawing = 8200,
      _returning = 1700;

  final _app = GlobalKey();
  late final _time = AnimationController(vsync: this)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) _end();
    });

  _Show? _show;
  bool _starting = false;
  bool get playing => _starting || _show != null;

  /// Breaks the app at where a seal is that is [drawn] so far. [hide] is called
  /// with true while it isn't at its place, and [place] says where that is.
  Future<void> play({
    required double drawn,
    required Rect? Function(RenderBox stage) place,
    required void Function(bool hidden) hide,
  }) async {
    if (playing ||
        MemoryState.A.disableSealShatter ||
        MemoryState.A.disableSealAnimation) {
      return;
    }
    _starting = true;
    // It is needed at once when the last line is drawn.
    unawaited(precacheImage(DrawnSeal.picture, context));
    ui.Image? image;
    try {
      final stage = context.findRenderObject()! as RenderBox;
      final from = place(stage);
      if (from == null) return;
      final sharp = min(MediaQuery.devicePixelRatioOf(context), 2.0);
      hide(true);
      // The picture of the app is without the seal, which doesn't break.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final app =
          _app.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      image = await app.toImage(pixelRatio: sharp);
      if (!mounted) return image.dispose();
      final size = app.size;
      final rewind = 200 + (1600 * (1 - drawn)).round();
      setState(() {
        _show = _Show(
          image: image!,
          sharp: sharp,
          size: size,
          from: from,
          drawn: drawn,
          rewinding: rewind,
          shards: _Shards(size, from.center),
          hide: hide,
        );
      });
      _time.duration = Duration(
        milliseconds: _breaking + _fading + drawing + rewind + _returning,
      );
      unawaited(_time.forward(from: 0));
    } catch (_) {
      // Without a picture, nothing can break.
      hide(false);
    } finally {
      _starting = false;
    }
  }

  void _end() {
    final show = _show;
    if (show == null) return;
    show.hide(false);
    setState(() => _show = null);
    // Only once nothing draws it any more.
    WidgetsBinding.instance.addPostFrameCallback((_) => show.image.dispose());
  }

  /// Goes on where everything comes back.
  void _skip() {
    final all = _time.duration!.inMilliseconds;
    final back = (all - _returning) / all;
    if (_time.value < back) _time.forward(from: back);
  }

  @override
  void dispose() {
    _time.dispose();
    _show?.image.dispose();
    super.dispose();
  }

  // As in the `stage.dart` of Atlantis, in parts of the drawing.
  static const _lines = Interval(0.4 / 8.2, 6.4 / 8.2);
  static const _letters = Interval(0.4 / 8.2, 8 / 8.2);
  static const _light = Interval(6.4 / 8.2, 6.7 / 8.2, curve: Curves.easeOut);
  static const _dim = Interval(7.45 / 8.2, 8 / 8.2, curve: Curves.easeInOut);
  static const _settle = Interval(8 / 8.2, 1);

  /// The seal while it is drawn anew, where [t] is from 0 to 1.
  static DrawnSeal draw(double t, double size) => DrawnSeal(
    size: size,
    drawn: _lines.transform(t),
    written: _letters.transform(t),
    settled: _settle.transform(t),
    lit: _light.transform(t) - _dim.transform(t),
    drift: t * .14,
  );

  Widget _frame(_Show show, Size room) {
    final now = _time.value * _time.duration!.inMilliseconds;
    double part(num from, num long) => ((now - from) / long).clamp(0.0, 1.0);
    final broken = part(0, _breaking);
    // What was there of the seal goes, so that all of it is drawn anew.
    final faded = part(_breaking, _fading);
    const start = _breaking + _fading;
    final draw = part(start, drawing);
    final rewound = part(start + drawing, show.rewinding);
    final back = part(start + drawing + show.rewinding, _returning);

    final big = room.shortestSide * .78;
    final middle = Rect.fromCenter(
      center: room.center(Offset.zero),
      width: big,
      height: big,
    );
    // It leaves a little after the first cracks, and lands with the last piece.
    final away =
        const Interval(.25, 1, curve: Curves.easeInOutCubic).transform(broken) -
        const Interval(0, .8, curve: Curves.easeInOutCubic).transform(back);
    final at = Rect.lerp(show.from, middle, away.clamp(0.0, 1.0))!;

    final rest = show.drawn;
    var drawn = rest, written = rest, settled = rest >= 1 ? 1.0 : 0.0;
    if (draw >= 1 && rewound < 1 && rest < 1) {
      settled = 1 - const Interval(0, .15).transform(rewound);
      final t = const Interval(
        .1,
        1,
        curve: Curves.easeInOutCubic,
      ).transform(rewound);
      drawn = written = ui.lerpDouble(1, rest, t)!;
    }
    final pieces = back > 0 ? 1 - Curves.easeOut.transform(back) : broken;
    return Stack(
      children: [
        Positioned.fill(
          child: ColoredBox(
            color: Sky.night,
            child: CustomPaint(
              painter: pieces >= 1 ? null : _ShardPainter(show, pieces),
            ),
          ),
        ),
        Positioned.fromRect(
          rect: at,
          child: Opacity(
            opacity: draw > 0 ? 1 : 1 - Curves.easeInOut.transform(faded),
            child: draw > 0 && draw < 1
                ? ShatterStageState.draw(draw, at.width)
                : DrawnSeal(
                    size: at.width,
                    drawn: drawn,
                    written: written,
                    settled: settled,
                  ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final show = _show;
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(key: _app, child: widget.child),
        if (show != null)
          BlockSemantics(
            child: Semantics(
              label: "The Seal of Astara is drawn",
              button: true,
              onTapHint: "skip it",
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _skip,
                child: LayoutBuilder(
                  builder: (context, room) {
                    if (room.biggest != show.size) {
                      // The device was turned, so the pieces don't fit now.
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted && identical(_show, show)) {
                          _time.stop();
                          _end();
                        }
                      });
                    }
                    return AnimatedBuilder(
                      animation: _time,
                      builder: (_, _) => _frame(show, room.biggest),
                    );
                  },
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Show {
  final ui.Image image;

  /// How many pixels of [image] are one of the app.
  final double sharp;
  final Size size;
  final Rect from;
  final double drawn;
  final int rewinding;
  final _Shards shards;
  final void Function(bool hidden) hide;
  _Show({
    required this.image,
    required this.sharp,
    required this.size,
    required this.from,
    required this.drawn,
    required this.rewinding,
    required this.shards,
    required this.hide,
  });
}

/// The pieces that a screen breaks into, and where each is at any time. As this
/// has no state, it also runs backwards.
class _Shards {
  final Size size;

  /// Three corners for each piece, where they are at first.
  final corners = <Offset>[];
  final _pieces =
      <
        ({
          Offset middle,
          Offset push,
          double wait,
          double spin,
          double flip,
          double axis,
          double near,
        })
      >[];

  /// How much later the last piece breaks, in parts of the time.
  static const _spread = .35;

  _Shards(this.size, Offset hit) {
    // The same every time.
    final random = Random(7);
    final cell = max(56.0, sqrt(size.width * size.height / 220));
    final columns = max(2, (size.width / cell).ceil());
    final rows = max(2, (size.height / cell).ceil());
    double jitter(int i, int last) =>
        i == 0 || i == last ? 0 : (random.nextDouble() - .5) * .75;
    final points = [
      for (var y = 0; y <= rows; y++)
        [
          for (var x = 0; x <= columns; x++)
            Offset(
              (x + jitter(x, columns)) * size.width / columns,
              (y + jitter(y, rows)) * size.height / rows,
            ),
        ],
    ];
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < columns; x++) {
        final a = points[y][x], b = points[y][x + 1];
        final c = points[y + 1][x + 1], d = points[y + 1][x];
        for (final piece
            in random.nextBool()
                ? [
                    [a, b, c],
                    [a, c, d],
                  ]
                : [
                    [a, b, d],
                    [b, c, d],
                  ]) {
          final middle = (piece[0] + piece[1] + piece[2]) / 3;
          final way = middle - hit;
          final far = way.distance;
          final out = far == 0 ? Offset.zero : way / far;
          double some(double most) => (random.nextDouble() * 2 - 1) * most;
          corners.addAll(piece);
          _pieces.add((
            middle: middle,
            push:
                out * size.height * (.12 + .25 * random.nextDouble()) +
                Offset(some(.08), some(.08)) * size.height,
            wait: _spread * far / (size.width + size.height),
            spin: some(2.6),
            flip: some(7),
            axis: some(pi),
            near: some(.35),
          ));
        }
      }
    }
  }

  /// The corners at [t], from 0 to 1, and how bright each piece is.
  (List<Offset>, List<Color>) at(double t) {
    final places = <Offset>[], colors = <Color>[];
    for (final (i, p) in _pieces.indexed) {
      final since = max(0.0, t - p.wait);
      // First there are cracks between them, then they fall.
      final crack = (since / .06).clamp(0.0, 1.0);
      final f = max(0.0, since - .06) / (1 - _spread - .06);
      final shrink = (1 - .035 * crack) * (1 + p.near * min(f, 1));
      final fall = p.push * f + Offset(0, 2 * size.height * f * f);
      final turn = Offset.fromDirection(p.spin * f);
      final axis = Offset.fromDirection(p.axis);
      final flat = cos(p.flip * f);
      final light = .5 + .5 * flat.abs();
      final color = Color.from(alpha: 1, red: light, green: light, blue: light);
      for (var k = 0; k < 3; k++) {
        var v = corners[i * 3 + k] - p.middle;
        // Turned over around its axis, then turned on the screen.
        final along = v.dx * axis.dx + v.dy * axis.dy;
        final across = (v.dy * axis.dx - v.dx * axis.dy) * flat;
        v = Offset(
          along * axis.dx - across * axis.dy,
          along * axis.dy + across * axis.dx,
        );
        v = Offset(
          v.dx * turn.dx - v.dy * turn.dy,
          v.dx * turn.dy + v.dy * turn.dx,
        );
        places.add(p.middle + fall + v * shrink);
        colors.add(color);
      }
    }
    return (places, colors);
  }
}

class _ShardPainter extends CustomPainter {
  final _Show show;
  final double t;
  _ShardPainter(this.show, this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final (places, colors) = show.shards.at(t);
    final vertices = ui.Vertices(
      ui.VertexMode.triangles,
      places,
      textureCoordinates: show.shards.corners,
      colors: colors,
    );
    canvas.drawVertices(
      vertices,
      BlendMode.modulate,
      Paint()
        ..shader = ui.ImageShader(
          show.image,
          TileMode.clamp,
          TileMode.clamp,
          Matrix4.diagonal3Values(1 / show.sharp, 1 / show.sharp, 1).storage,
          filterQuality: FilterQuality.medium,
        ),
    );
    vertices.dispose();
  }

  @override
  bool shouldRepaint(_ShardPainter old) => old.t != t || old.show != show;
}
