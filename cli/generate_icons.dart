// Makes the app's icons for all platforms from the logo, on any system:
//
//   dart run cli/generate_icons.dart
//
// The logo has a grey bevel around it, which is nearly a square. Systems put
// icons into a shape of their own, and macOS even shrinks those that don't have
// its shape. So this draws the bevel along the edge of each of these shapes, and
// puts what is inside the logo's bevel into it.
//
// The images go to icons/. From there flutter_launcher_icons, which has its
// settings in pubspec.yaml, puts them into the projects. This runs it, and then
// adds what it doesn't make. So use this, and not flutter_launcher_icons alone.
//
// Not for the Discord bot, which has its own icon in bot/Icon.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' hide Point;

const logo = "webassets/Switchboard_Logo_6-30-26.png";

/// What is inside the bevel, in pixels of the logo. It starts here, and is as
/// wide as high.
const inside = 160, insideSize = 1728;

/// The colors of the bevel and what is inside it, and how far from the edge each
/// starts, as part of the width.
const layers = [
  ((153, 148, 138), 0.0),
  ((123, 118, 106), 0.043),
  ((19, 18, 31), 0.066),
];

/// How much the corners are rounded, as part of the width.
const corners = 0.225;

/// Of the images in icons/.
const size = 1024;

typedef Points = List<Point<double>>;

Points circle(double from, double width) => [
  for (var i = 0; i < 720; i++)
    Point(
      from + width / 2 * (1 + cos(i * pi / 360)),
      from + width / 2 * (1 + sin(i * pi / 360)),
    ),
];

/// A square with Apple's kind of corners, which start more softly than circles.
Points rounded(double from, double width, double radius) {
  // One corner at the top right: three curves, measured from that corner.
  const curves = [
    [(1.52866, 0.0), (1.08849, 0.0), (0.86841, 0.0), (0.63149, 0.07491)],
    [
      (0.63149, 0.07491),
      (0.37282, 0.16906),
      (0.16906, 0.37282),
      (0.07491, 0.63149),
    ],
    [(0.07491, 0.63149), (0.0, 0.86841), (0.0, 1.08849), (0.0, 1.52866)],
  ];
  final corner = <Point<double>>[];
  for (final c in curves) {
    for (var i = 0; i <= 32; i++) {
      final t = i / 32, u = 1 - t;
      final f = [u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t];
      var x = 0.0, y = 0.0;
      for (var k = 0; k < 4; k++) {
        x += f[k] * c[k].$1;
        y += f[k] * c[k].$2;
      }
      corner.add(Point(width - x * radius, y * radius));
    }
  }
  // The others are the same, turned.
  final all = <Point<double>>[];
  var points = corner;
  for (var i = 0; i < 4; i++) {
    all.addAll(points);
    points = [for (final p in points) Point(width - p.y, p.x)];
  }
  return [for (final p in all) Point(p.x + from, p.y + from)];
}

/// How much of each pixel is in a shape without dents, from 0 to 1.
Float64List coverage(Points shape) {
  const rows = 8;
  final result = Float64List(size * size);
  for (var row = 0; row < size * rows; row++) {
    final y = (row + .5) / rows;
    var left = double.infinity, right = double.negativeInfinity;
    for (var i = 0; i < shape.length; i++) {
      final a = shape[i], b = shape[(i + 1) % shape.length];
      if ((a.y <= y) == (b.y <= y)) continue;
      final x = a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y);
      left = min(left, x);
      right = max(right, x);
    }
    if (left > right) continue;
    left = max(left, 0);
    right = min(right, size.toDouble());
    for (var x = left.floor(); x < right; x++) {
      final part = min(right, x + 1) - max(left, x);
      result[row ~/ rows * size + x] += part / rows;
    }
  }
  return result;
}

/// [visible] is how much of the width the shape takes. What is around it is
/// transparent, or grey if [full], for systems that cut out the shape.
///
/// A [corner] of null makes a circle.
Image draw(
  Image wires, {
  double? corner = corners,
  double visible = 1,
  bool full = false,
}) {
  final width = size * visible;
  final start = (size - width) / 2;
  Float64List layer(double from) {
    final inner = width * (1 - 2 * from);
    return coverage(
      corner == null
          ? circle(start + width * from, inner)
          : rounded(start + width * from, inner, width * (corner - from)),
    );
  }

  final image = Image(width: size, height: size, numChannels: full ? 3 : 4);
  final masks = [for (final (_, from) in layers) layer(from)];

  // So much that the bevel doesn't touch them.
  final part = (width * (corner == null ? .64 : .78)).round();
  final at = (size - part) ~/ 2;
  final small = copyResize(
    wires,
    width: part,
    height: part,
    interpolation: Interpolation.average,
  );

  for (final pixel in image) {
    final i = pixel.y * size + pixel.x;
    // Transparent pixels are grey too, or edges get dark when making it smaller.
    var (num r, num g, num b) = layers.first.$1;
    void put((num, num, num) color, double amount) {
      r += (color.$1 - r) * amount;
      g += (color.$2 - g) * amount;
      b += (color.$3 - b) * amount;
    }

    for (final (n, (color, _)) in layers.indexed) {
      if (n > 0) put(color, min(masks[n][i], 1));
    }
    final x = pixel.x - at, y = pixel.y - at;
    if (x >= 0 && y >= 0 && x < part && y < part) {
      final wire = small.getPixel(x, y);
      // They come as a square, whose corners could cover the bevel.
      put((wire.r, wire.g, wire.b), min(masks.last[i], 1));
    }
    pixel.setRgba(
      r.round(),
      g.round(),
      b.round(),
      full ? 255 : (min(masks.first[i], 1) * 255).round(),
    );
  }
  return image;
}

Uint8List png(Image image, [int to = size]) => encodePng(
  to == size
      ? image
      : copyResize(
          image,
          width: to,
          height: to,
          interpolation: Interpolation.average,
        ),
);

void write(String path, List<int> data) => File(path)
  ..createSync(recursive: true)
  ..writeAsBytesSync(data);

/// The format of macOS for icons: PNGs, each with a name for its size.
Uint8List icns(Image image) {
  final data = BytesBuilder();
  void head(String name, int length) {
    data.add(name.codeUnits);
    data.add((ByteData(4)..setUint32(0, length)).buffer.asUint8List());
  }

  final images = {
    for (final (name, size) in [
      ("ic11", 32),
      ("ic12", 64),
      ("ic07", 128),
      ("ic13", 256),
      ("ic08", 256),
      ("ic14", 512),
      ("ic09", 512),
      ("ic10", 1024),
    ])
      name: png(image, size),
  };
  head("icns", images.values.fold(8, (sum, i) => sum + 8 + i.length));
  images.forEach((name, image) {
    head(name, 8 + image.length);
    data.add(image);
  });
  return data.toBytes();
}

Future<void> main() async {
  final file = File(logo);
  final source = file.existsSync() ? decodePng(file.readAsBytesSync()) : null;
  if (source == null || source.width != 2048 || source.height != 2048) {
    stderr.writeln(
      "Run this in the project's folder. $logo has to have 2048 x 2048 pixels.",
    );
    exit(1);
  }
  final wires = copyCrop(
    source,
    x: inside,
    y: inside,
    width: insideSize,
    height: insideSize,
  );

  // Windows, Linux, the web, and Android before version 8 show it as it is.
  final icon = draw(wires);
  // iOS cuts off the corners itself, and allows no transparency.
  final ios = draw(wires, full: true);
  // macOS wants space around it: 824 of 1024 pixels.
  final macos = draw(wires, visible: 824 / 1024);
  // Android shows up to 72 of 108 dp. Most phones cut out a circle. On others
  // the bevel is thicker in the corners.
  final android = draw(wires, corner: null, visible: 72 / 108, full: true);
  write("icons/icon.png", png(icon));
  write("icons/ios.png", png(ios));
  write("icons/macos.png", png(macos));
  write("icons/android_foreground.png", png(android));

  // It writes "AppIcon" into a setting there that is only YES or NO. The icon
  // has that name already, so nothing in it has to change.
  final project = File("ios/Runner.xcodeproj/project.pbxproj");
  final before = project.readAsBytesSync();
  final launcher = await Process.start(Platform.resolvedExecutable, [
    "run",
    "flutter_launcher_icons",
  ], mode: ProcessStartMode.inheritStdio);
  final code = await launcher.exitCode;
  project.writeAsBytesSync(before);
  if (code != 0) exit(code);

  // What flutter_launcher_icons doesn't make. Web icons that are "maskable" may
  // get cut down to a circle, as small as 80 %, so they can't have transparent
  // corners as it gives them.
  final maskable = draw(wires, corner: null, visible: .87, full: true);
  for (final size in [192, 512]) {
    write("web/icons/Icon-maskable-$size.png", png(maskable, size));
  }
  // Its favicon has only 16 pixels.
  write("web/favicon.png", png(icon, 32));
  write("linux/runner/app_icon.png", png(icon, 256));
  write("installers/macos/AppIcon.icns", icns(macos));
  // To upload to Google Play, which rounds the corners by 30 %.
  write(
    "android/app/src/main/res/playstore-icon.png",
    png(draw(wires, corner: .3, full: true), 512),
  );
  print("Done");
}
