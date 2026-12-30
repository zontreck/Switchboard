import 'dart:math';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'package:switchboard/seal_shape.dart';

/// The colors that Atlantis draws it in.
abstract final class Sky {
  static const night = Color(0xFF0B0F1C);
  static const glow = Color(0xFF3FD9B4);
  static const light = Color(0xFFDBFFF2);
}

/// The Seal of Astara as Atlantis draws it when it starts. This is its
/// `drawn_seal.dart`, so change both.
///
/// The seal while it is drawn: first the ring, then the star, by two lights that
/// start at opposite corners. Meanwhile all of it turns around once. Its letters
/// are written at their own pace, also while it glows.
/// At last it becomes the finished picture.
class DrawnSeal extends StatelessWidget {
  const DrawnSeal({
    super.key,
    required this.size,
    this.drawn = 1,
    this.written = 1,
    this.settled = 1,
    this.lit = 0,
    this.drift = 0,
  });

  /// What it is once it is finished.
  static const picture = AssetImage("assets/seal_large.png");

  final double size;

  /// How much there is of its ring and star, 0 to 1.
  final double drawn;

  /// How much there is of its letters, 0 to 1. Never done before [drawn].
  final double written;

  /// How far it has become the finished picture, 0 to 1.
  final double settled;

  /// How strongly it glows, 0 to 1.
  final double lit;

  /// How far its rays have wandered, in turns.
  final double drift;

  @override
  Widget build(BuildContext context) {
    final around = -size * 0.55;
    final turn = 2 * pi * _part(0, 1, drawn);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: [
          if (lit > 0)
            Positioned.fill(
              left: around,
              top: around,
              right: around,
              bottom: around,
              child: CustomPaint(painter: _Light(lit, drift, size * _radius)),
            ),
          if (settled < 1) ...[
            Opacity(
              // Only goes once the picture is over it, or it would dim.
              opacity: min(1, 2 - 2 * settled),
              child: Transform.rotate(
                angle: turn,
                child: CustomPaint(painter: _Lines(drawn, written)),
              ),
            ),
          ],
          if (settled > 0)
            Opacity(
              opacity: min(1, 2 * settled),
              child: Transform.rotate(
                angle: turn,
                child: Image(
                  image: picture,
                  width: size,
                  height: size,
                  filterQuality: FilterQuality.medium,
                  excludeFromSemantics: true,
                ),
              ),
            ),
          // Its own light, spilling over the lines. Only from what is there by now.
          if (lit > 0)
            for (final wide in const [0.022, 0.007])
              Opacity(
                opacity: lit,
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(
                    sigmaX: size * wide,
                    sigmaY: size * wide,
                    tileMode: TileMode.decal,
                  ),
                  child: Transform.rotate(
                    angle: turn,
                    child: CustomPaint(
                      painter: _Lines(drawn, written, bare: true),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

/// How far [t] is from [from] to [to].
double _part(
  double from,
  double to,
  double t, [
  Curve curve = Curves.easeInOut,
]) => curve.transform(((t - from) / (to - from)).clamp(0.0, 1.0));

/// The rim of the seal in its picture, as tool/make_seal.dart makes it.
const _radius = 0.465;

/// How long one letter takes, of the time for all of them.
const _letterTime = 0.14;

/// When the last line of the star is drawn.
const _starDone = 0.958;

class _Lines extends CustomPainter {
  _Lines(this.drawn, this.written, {this.bare = false});
  final double drawn;
  final double written;

  /// Without the glow of each line, for when all of it is blurred anyway.
  final bool bare;

  static Offset _corner(int k) =>
      Offset.fromDirection(-pi / 2 + k * pi / 3, sealInner);

  /// Each of the two lights draws half of the star.
  static final _halves = [
    for (final from in const [0, 3])
      Path()..addPolygon([
        for (final k in sealStar.sublist(from, from + 4)) _corner(k),
      ], false),
  ];

  /// The letters where they stand, clockwise from the top like the circles.
  static final _letters = () {
    double fromTop(double angle) => (angle + pi / 2) % (2 * pi);
    final sorted = [...sealLetters]
      ..sort((a, b) => fromTop(a.angle).compareTo(fromTop(b.angle)));
    return [
      for (final (:angle, :letter) in sorted)
        _outline(letter).transform(
          (Matrix4.rotationZ(angle + pi / 2)
                ..translateByDouble(0, -(1 + sealInner) / 2, 0, 1)
                ..scaleByDouble(sealLetterHeight, sealLetterHeight, 1, 1))
              .storage,
        ),
    ];
  }();

  static Path _outline(String letter) {
    final path = Path()..fillType = PathFillType.evenOdd;
    for (final ring in sealOutlines[letter]!) {
      path.addPolygon([
        for (var i = 0; i < ring.length; i += 2) Offset(ring[i], ring[i + 1]),
      ], true);
    }
    return path;
  }

  /// The beginning of every line in [path], [shown] of it.
  static Path _begun(Path path, double shown) {
    if (shown >= 1) return path;
    final begun = Path();
    if (shown <= 0) return begun;
    for (final line in path.computeMetrics()) {
      begun.addPath(line.extractPath(0, line.length * shown), Offset.zero);
    }
    return begun;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..translate(size.width / 2, size.height / 2)
      ..scale(size.width * _radius);
    Path circle(double radius) => Path()
      ..addArc(
        Rect.fromCircle(center: Offset.zero, radius: radius),
        -pi / 2,
        2 * pi - 0.0001,
      );

    // The ring takes four fifths of the time.
    final ring = _part(0, 0.8, drawn, Curves.linear);
    _neon(canvas, _begun(circle(1), _part(0, 0.57, ring)), 0.028);
    _neon(canvas, _begun(circle(sealInner), _part(0.05, 0.62, ring)), 0.028);
    for (final (i, letter) in _letters.indexed) {
      // Each follows the one before, from close behind the circles.
      final start = 0.09 + (1 - _letterTime - 0.09) * i / (_letters.length - 1);
      final part = _part(start, start + _letterTime, written, Curves.linear);
      // Half of its outline already looks like all of the letter, so that half
      // takes nearly all of its time.
      final shown = part < 0.9 ? part / 0.9 * 0.5 : 0.5 + (part - 0.9) * 5;
      _neon(canvas, _begun(letter, shown), 0.011);
      final filled = _part(0.85, 1, part);
      if (filled > 0) {
        canvas.drawPath(
          letter,
          Paint()..color = Sky.light.withValues(alpha: filled),
        );
      }
    }

    final star = _part(0.75, _starDone, drawn, Curves.linear);
    for (final half in _halves) {
      _neon(canvas, _begun(half, star), 0.028);
    }
  }

  /// A line of light, [width] wide, and its glow.
  void _neon(Canvas canvas, Path path, double width) {
    for (final (color, wide, blur) in [
      if (!bare) ...[
        (Sky.glow.withValues(alpha: 0.40), width * 5.4, width * 2),
        (Sky.glow.withValues(alpha: 0.75), width * 2.1, width * 0.65),
      ],
      (Sky.light, width, 0.0),
    ]) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = color
          ..strokeWidth = wide
          ..maskFilter = blur == 0
              ? null
              : MaskFilter.blur(BlurStyle.normal, blur),
      );
    }
  }

  @override
  bool shouldRepaint(_Lines old) =>
      old.drawn != drawn || old.written != written || old.bare != bare;
}

/// The light that floods the seal, and the rays that leave its rim.
class _Light extends CustomPainter {
  _Light(this.lit, this.drift, this.radius);
  final double lit;
  final double drift;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, size.height / 2);
    final far = size.width / 2;
    Paint shine(double start, double middle, double end) => Paint()
      ..blendMode = BlendMode.plus
      ..shader = ui.Gradient.radial(
        Offset.zero,
        far,
        [
          Sky.glow.withValues(alpha: start * lit),
          Sky.glow.withValues(alpha: middle * lit),
          Sky.glow.withValues(alpha: end),
        ],
        [0, radius / far, 1],
      );
    canvas.drawCircle(Offset.zero, far, shine(0.42, 0.34, 0));

    final rays = Path();
    const count = 30;
    for (var i = 0; i < count; i++) {
      // Uneven, and the same every time. Every other one wanders back.
      final uneven = sin(i * 12.9898) * 0.5 + 0.5;
      final angle =
          (i / count + (i.isEven ? drift : -drift)) * 2 * pi + uneven * 0.12;
      final wide = 0.018 + 0.05 * uneven;
      final long = far * (0.78 + 0.22 * sin(i * 4.1)) * (0.6 + 0.4 * lit);
      rays
        ..moveTo(0, 0)
        ..lineTo(cos(angle - wide) * long, sin(angle - wide) * long)
        ..lineTo(cos(angle + wide) * long, sin(angle + wide) * long)
        ..close();
    }
    canvas.drawPath(
      rays,
      shine(0, 0.34, 0)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, radius * 0.025),
    );
  }

  @override
  bool shouldRepaint(_Light old) =>
      old.lit != lit || old.drift != drift || old.radius != radius;
}
