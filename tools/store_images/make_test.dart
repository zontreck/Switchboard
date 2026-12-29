/// Makes the pictures for the App Store and Google Play, in `store/`:
///
///     flutter test tools/store_images/make_test.dart
///
/// The screens in them are the app's real pages, with the people from
/// example.dart. `--name=iphone` only makes those with that in their name.
/// On a Mac, the Apple ones use the system's own font, as the app does there.
/// The sizes and rules are in store/README.md.
///
/// The clock in them shows when they were made. For the usual 9:41, set TZ to a
/// time zone in which it is that late now, such as `TZ=X-3:27`.
// ignore_for_file: invalid_use_of_visible_for_testing_member
library;

import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/mainPage.dart';
import 'package:switchboard/pages/settings_categories/editFields.dart';
import 'package:switchboard/pages/settings_categories/exportPage.dart';
import 'package:switchboard/pages/supportUs.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/support.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/network.dart';

import '../../test/support.dart';
import 'example.dart';

// The colors of the icon.
const _ink = Color(0xFF12111C),
    _indigo = Color(0xFF7373F6),
    _teal = Color(0xFF7FB0BA),
    _rose = Color(0xFFD0708F),
    _field = Color(0xFF3B3580);

/// Avatars from [people]. Loaded before the first picture.
final _avatars = <ui.Image>[];
late String _images;

Future<ui.Image> _draw(int w, int h, void Function(Canvas c) paint) {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder));
  return recorder.endRecording().toImage(w, h);
}

Future<Uint8List> _png(ui.Image image) async => (await image.toByteData(
  format: ui.ImageByteFormat.png,
))!.buffer.asUint8List();

/// Hands out avatars and banners, as the CDN does.
Future<void> _serveImages() async {
  final files = <String, Uint8List>{};
  for (final (i, p) in people.indexed) {
    final avatar = await _draw(768, 768, (c) {
      c.scale(7.68);
      c.drawColor(Color.lerp(p.color, Colors.white, .22)!, BlendMode.src);
      p.paint(c);
    });
    _avatars.add(avatar);
    files["/avatar/$i"] = await _png(avatar);
    files["/banner/$i"] = await _png(
      await _draw(1500, 500, (c) {
        c.drawColor(p.color, BlendMode.src);
        _cords(c, const Size(1500, 500), 190, [
          Color.lerp(p.color, Colors.white, .28)!,
          Color.lerp(p.color, Colors.white, .14)!,
          Color.lerp(p.color, Colors.black, .22)!,
        ], seed: i + 3);
      }),
    );
  }
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  _images = "http://127.0.0.1:${server.port}";
  server.listen((r) {
    r.response.headers.contentType = ContentType("image", "png");
    r.response.add(files[r.uri.path]!);
    r.response.close();
  });
}

// ------------------------------------------------------------------ drawing

/// Patch cords between jacks, as on the icon.
void _cord(Canvas c, Offset a, Offset b, Color color, double r) {
  for (final p in [a, b]) {
    c.drawCircle(p, r, Paint()..color = Color.lerp(color, _ink, .42)!);
  }
  c.drawLine(
    a,
    b,
    Paint()
      ..color = color
      ..strokeWidth = r * .72
      ..strokeCap = StrokeCap.round,
  );
}

/// Covers everything with jacks, some of them connected. [skip] stays free.
void _cords(
  Canvas c,
  Size size,
  double step,
  List<Color> colors, {
  required int seed,
  Offset? origin,
  bool Function(Offset at)? skip,
  double density = .5,
}) {
  final start = origin ?? size.center(Offset.zero);
  final random = Random(seed);
  final columns = (size.width / step / 2).ceil() + 2;
  final rows = (size.height / step / 2).ceil() + 2;
  final used = <(int, int)>{};
  Offset at(int x, int y) => start + Offset((x + .5) * step, (y + .5) * step);
  bool free(int x, int y) =>
      !used.contains((x, y)) && !(skip?.call(at(x, y)) ?? false);
  final cords = <(Offset, Offset, Color)>[];
  for (var y = -rows; y < rows; y++) {
    for (var x = -columns; x < columns; x++) {
      final (dx, dy) = const [(1, 0), (1, -1), (1, 1)][random.nextInt(3)];
      final wanted = random.nextDouble() < density;
      final color = colors[random.nextInt(colors.length)];
      if (!wanted || !free(x, y) || !free(x + dx, y + dy)) continue;
      // Diagonal ones must not cross each other.
      if (dy != 0 && used.contains((x, y + dy)) && used.contains((x + 1, y))) {
        continue;
      }
      used.addAll([(x, y), (x + dx, y + dy)]);
      cords.add((at(x, y), at(x + dx, y + dy), color));
    }
  }
  final empty = Paint()
    ..color = Color.lerp(colors.last, _ink, .3)!.withValues(alpha: .5);
  for (var y = -rows; y < rows; y++) {
    for (var x = -columns; x < columns; x++) {
      if (free(x, y)) c.drawCircle(at(x, y), step * .1, empty);
    }
  }
  for (final (a, b, color) in cords) {
    _cord(c, a, b, color, step * .2);
  }
}

void _disc(Canvas c, String name, Offset at, double r) {
  final image = _avatars[people.indexWhere((p) => p.name == name)];
  c.drawCircle(at, r * 1.09, Paint()..color = const Color(0xFFF4F1FF));
  c.save();
  c.clipPath(Path()..addOval(Rect.fromCircle(center: at, radius: r)));
  c.drawImageRect(
    image,
    const Rect.fromLTWH(0, 0, 768, 768),
    Rect.fromCircle(center: at, radius: r),
    Paint()..filterQuality = FilterQuality.high,
  );
  c.restore();
}

/// People connected like jacks on a switchboard. Everything that matters is in
/// [safe], which stores never cut off.
class _Art extends CustomPainter {
  final Rect safe;
  final double step;
  final double radius;
  final List<String> names;
  const _Art({
    required this.safe,
    required this.step,
    required this.radius,
    required this.names,
  });

  @override
  void paint(Canvas c, Size size) {
    c.drawColor(_field, BlendMode.src);
    final middle = safe.center;
    _cords(
      c,
      size,
      step,
      [
        Color.lerp(_indigo, _field, .45)!,
        Color.lerp(_teal, _field, .5)!,
        Color.lerp(_rose, _field, .5)!,
        Color.lerp(_indigo, _field, .62)!,
      ],
      seed: 11,
      origin: middle - Offset(names.length.isOdd ? step / 2 : 0, 0),
      skip: (p) => safe.inflate(step * .3).contains(p),
    );
    final places = [
      for (var i = 0; i < names.length; i++)
        middle +
            Offset(
              (i - (names.length - 1) / 2) * step,
              (i.isEven ? .5 : -.5) * step,
            ),
    ];
    for (var i = 1; i < places.length; i++) {
      c.drawLine(
        places[i - 1],
        places[i],
        Paint()
          ..color = const [_teal, _rose, _indigo][(i - 1) % 3]
          ..strokeWidth = radius * .42,
      );
    }
    for (final (i, p) in places.indexed) {
      _disc(c, names[i], p, radius);
    }
    assert(
      places.every(
        (p) =>
            safe.contains(p - Offset(radius, radius) * 1.09) &&
            safe.contains(p + Offset(radius, radius) * 1.09),
      ),
      "Something important is outside of what is always shown",
    );
  }

  @override
  bool shouldRepaint(_Art old) => false;
}

class _Backdrop extends CustomPainter {
  final Color color;
  final int seed;
  const _Backdrop(this.color, this.seed);

  @override
  void paint(Canvas c, Size size) {
    c.drawColor(color, BlendMode.src);
    _cords(
      c,
      size,
      size.shortestSide * .2,
      [
        Color.lerp(color, Colors.white, .10)!,
        Color.lerp(color, Colors.black, .14)!,
      ],
      seed: seed,
      density: .45,
    );
  }

  @override
  bool shouldRepaint(_Backdrop old) => false;
}

// ------------------------------------------------------------- the app in it

/// What a picture shows, and how to get there.
class _Scene {
  final String name;
  final String title;
  final Color color;

  /// For Google Play, up to 140 characters.
  final String alt;
  final Widget page;
  final Future<void> Function(WidgetTester t, Future<void> Function() settle)?
  open;
  const _Scene(
    this.name,
    this.title,
    this.color,
    this.alt, {
    this.page = const AccountPage(),
    this.open,
  });
}

Future<void> _history(WidgetTester t, Future<void> Function() settle) async {
  await t.tap(find.text("History").first);
  await settle();
}

Future<void> _profile(WidgetTester t, Future<void> Function() settle) async {
  await t.tap(find.text("Juniper").first);
  await settle();
}

final _scenes = [
  const _Scene(
    "fronting",
    "See who’s fronting",
    Color(0xFF4F4796),
    "List of alters with their own colors and avatars. Two of them glow because they are fronting now.",
  ),
  const _Scene(
    "profile",
    "A profile for everyone",
    Color(0xFF2F6F68),
    "Profile of an alter with banner, avatar, pronouns, tags, a description and custom fields.",
    open: _profile,
  ),
  const _Scene(
    "history",
    "Look back at any day",
    Color(0xFF8A4562),
    "History of who fronted, by day, with the times and how long it was.",
    open: _history,
  ),
  _Scene(
    "folder",
    "Sort into folders",
    const Color(0xFF3D608C),
    "An open folder with the alters in it, and another folder inside.",
    open: (t, settle) async {
      await t.tap(find.text("Garden house").first);
      await settle();
    },
  ),
  const _Scene(
    "fields",
    "Choose your own fields",
    Color(0xFF7A5A2E),
    "The fields that every profile has, such as pronouns, birthday and favorite drink. They can be put in any order.",
    page: EditFieldsPage(),
  ),
  const _Scene(
    "export",
    "Take your data with you",
    Color(0xFF5B4A86),
    "Export page, which saves the whole system as one file, with a choice of what is in it.",
    page: ExportPage(),
  ),
];

/// A kind of picture: how large, and how the app is placed in it.
class _Shot {
  final String folder;
  final Size size;

  /// That of the app's window, before scaling.
  final Size screen;
  final double scale;

  /// Where the app starts. The title is above. Null shows only the app.
  final double? top;
  final TargetPlatform platform;
  final double titleSize;

  /// Of an iPhone Duo: the corners of the screen, and whether it is the outer
  /// one, which has a camera in it. The clock is at the side on both.
  final BorderRadius? duo;
  final bool camera;
  const _Shot(
    this.folder,
    this.size,
    this.screen,
    this.scale,
    this.platform, {
    this.top,
    this.titleSize = 0,
    this.duo,
    this.camera = false,
  });
}

const _shots = [
  _Shot(
    "apple/iphone-6.9-inch",
    Size(1320, 2868),
    Size(440, 956),
    2.44,
    TargetPlatform.iOS,
    top: 400,
    titleSize: 112,
  ),
  _Shot(
    "apple/iphone-6.1-to-6.3-inch",
    Size(1206, 2622),
    Size(402, 874),
    2.44,
    TargetPlatform.iOS,
    top: 366,
    titleSize: 102,
  ),
  // As the simulator has them.
  _Shot(
    "apple/iphone-duo-outer",
    Size(1398, 2034),
    Size(466, 678),
    2.6,
    TargetPlatform.iOS,
    top: 212,
    titleSize: 104,
    duo: BorderRadius.horizontal(
      left: Radius.circular(8),
      right: Radius.circular(59),
    ),
    camera: true,
  ),
  _Shot(
    "apple/iphone-duo-inner",
    Size(2853, 2007),
    Size(951, 669),
    2.48,
    TargetPlatform.iOS,
    top: 254,
    titleSize: 122,
    duo: BorderRadius.all(Radius.circular(55)),
  ),
  _Shot(
    "apple/ipad-13-inch",
    Size(2752, 2064),
    Size(1376, 1032),
    1.66,
    TargetPlatform.iOS,
    top: 262,
    titleSize: 122,
  ),
  _Shot(
    "apple/mac",
    Size(2880, 1800),
    Size(1360, 768),
    1.86,
    TargetPlatform.macOS,
    top: 236,
    titleSize: 116,
  ),
  _Shot(
    "google-play/phone",
    Size(1080, 1920),
    Size(400, 711),
    2.18,
    TargetPlatform.android,
    top: 270,
    titleSize: 82,
  ),
  _Shot(
    "google-play/tablet-7-inch",
    Size(1080, 1920),
    Size(600, 1066.667),
    1.8,
    TargetPlatform.android,
  ),
  _Shot(
    "google-play/tablet-10-inch",
    Size(2560, 1440),
    Size(1280, 720),
    2,
    TargetPlatform.android,
  ),
];

/// Offers the subscriptions as the store would, at the prices in dollars.
class _ExampleSupport extends Support {
  @override
  Future<void> start() async {}
  @override
  Future<void> refresh() async {}
  @override
  Future<List<SupportOffer>> offers() async => [
    for (final (i, id) in supportTiers.keys.indexed)
      SupportOffer(id, "\$${5 << i}.00"),
  ];
  @override
  Future<void> choose(SupportOffer offer) async {}
}

/// The time that the app sees as well, and full bars. The stores want nothing else up there.
class _StatusBar extends StatelessWidget {
  final TargetPlatform platform;
  final EdgeInsets padding;
  const _StatusBar(this.platform, this.padding);

  @override
  Widget build(BuildContext context) {
    final apple = platform == TargetPlatform.iOS;
    final island = padding.top > 40;
    final now = TimeOfDay.now();
    return IgnorePointer(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: island ? 40 : 20),
        child: SizedBox(
          height: padding.top,
          child: Row(
            spacing: 5,
            children: [
              Text(
                "${now.hourOfPeriod == 0 ? 12 : now.hourOfPeriod}:"
                "${"${now.minute}".padLeft(2, "0")}",
                style: TextStyle(
                  fontFamily: apple ? "CupertinoSystemText" : "Roboto",
                  fontSize: island ? 17 : 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                  decoration: TextDecoration.none,
                ),
              ),
              const Spacer(),
              const Icon(Icons.wifi, size: 18, color: Colors.white),
              if (island || !apple)
                const Icon(
                  Icons.signal_cellular_alt,
                  size: 18,
                  color: Colors.white,
                ),
              const RotatedBox(
                quarterTurns: 1,
                child: Icon(Icons.battery_full, size: 20, color: Colors.white),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The same at the side of an iPhone Duo, where a ring shows the battery.
class _DuoStatus extends StatelessWidget {
  final bool camera;
  const _DuoStatus(this.camera);

  @override
  Widget build(BuildContext context) {
    final now = TimeOfDay.now();
    return IgnorePointer(
      child: Column(
        children: [
          SizedBox(height: camera ? 29 : 28),
          if (camera) ...[
            const CircleAvatar(radius: 18.5, backgroundColor: Colors.black),
            const SizedBox(height: 16),
          ],
          Text(
            "${now.hourOfPeriod == 0 ? 12 : now.hourOfPeriod}:"
            "${"${now.minute}".padLeft(2, "0")}",
            style: const TextStyle(
              fontFamily: "CupertinoSystemText",
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: Colors.white,
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(height: 6),
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3.5),
            ),
            child: const Icon(Icons.wifi, size: 20, color: Colors.white),
          ),
        ],
      ),
    );
  }
}

/// The title bar that macOS puts above the app.
class _TitleBar extends StatelessWidget {
  static const height = 28.0;
  const _TitleBar();

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    width: double.infinity,
    color: const Color(0xFF2A2933),
    child: Stack(
      alignment: Alignment.center,
      children: [
        Positioned(
          left: 9,
          child: Row(
            spacing: 8,
            children: [
              for (final c in const [0xFFFF5F57, 0xFFFEBC2E, 0xFF28C840])
                CircleAvatar(radius: 6, backgroundColor: Color(c)),
            ],
          ),
        ),
        const Text(
          "Switchboard",
          style: TextStyle(
            fontFamily: ".AppleSystemUIFont",
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: Color(0xDDFFFFFF),
            decoration: TextDecoration.none,
          ),
        ),
      ],
    ),
  );
}

Widget _picture(_Shot shot, _Scene scene, int seed) {
  final phone = shot.screen.width < 500;
  final padding = switch (shot.platform) {
    _ when shot.duo != null => const EdgeInsets.only(right: 84, bottom: 34),
    TargetPlatform.iOS when phone => const EdgeInsets.only(top: 59, bottom: 34),
    TargetPlatform.iOS => const EdgeInsets.only(top: 24, bottom: 20),
    TargetPlatform.android => const EdgeInsets.only(top: 28),
    _ => EdgeInsets.zero,
  };
  final app = MediaQuery(
    data: MediaQueryData(
      size: shot.screen,
      devicePixelRatio: shot.scale,
      padding: padding,
      viewPadding: padding,
      disableAnimations: true,
      platformBrightness: Brightness.dark,
    ),
    child: SizedBox.fromSize(
      size: shot.screen,
      child: Stack(
        children: [
          MaterialApp(
            debugShowCheckedModeBanner: false,
            navigatorKey: navigatorKey,
            theme: getApplicationTheme(),
            localizationsDelegates: widgetPackages,
            home: scene.page,
          ),
          if (shot.duo != null)
            Positioned(top: 0, right: 28, child: _DuoStatus(shot.camera)),
          if (padding.top > 0)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _StatusBar(shot.platform, padding),
            ),
        ],
      ),
    ),
  );
  final mac = shot.platform == TargetPlatform.macOS;
  final height = shot.screen.height + (mac ? _TitleBar.height : 0);
  final scaled = SizedBox(
    width: shot.screen.width * shot.scale,
    height: height * shot.scale,
    child: FittedBox(
      child: ClipRRect(
        borderRadius:
            shot.duo ??
            BorderRadius.circular(
              shot.top == null
                  ? 0
                  : mac
                  ? 11
                  : phone
                  ? (shot.platform == TargetPlatform.iOS ? 50 : 22)
                  : 22,
            ),
        child: SizedBox(
          width: shot.screen.width,
          height: height,
          child: Column(children: [if (mac) const _TitleBar(), app]),
        ),
      ),
    ),
  );
  if (shot.top == null) return scaled;
  return CustomPaint(
    painter: _Backdrop(scene.color, seed),
    child: Stack(
      children: [
        Positioned(
          top: 0,
          left: shot.size.width * .05,
          right: shot.size.width * .05,
          height: shot.top,
          child: Center(
            child: Text(
              scene.title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: "ptsans",
                fontWeight: FontWeight.w700,
                fontSize: shot.titleSize,
                height: 1.08,
                color: Colors.white,
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ),
        Positioned(
          top: shot.top,
          left: (shot.size.width - shot.screen.width * shot.scale) / 2,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius:
                  (shot.duo ?? BorderRadius.circular(phone ? 50 : 22)) *
                  shot.scale,
              boxShadow: const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 90,
                  offset: Offset(0, 30),
                ),
              ],
            ),
            child: scaled,
          ),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------- saving them

final _root = GlobalKey();

Future<void> _show(WidgetTester t, Size size, Widget child) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    RepaintBoundary(
      key: _root,
      child: Directionality(textDirection: TextDirection.ltr, child: child),
    ),
  );
}

/// Without an alpha channel, which neither store takes.
Future<void> _save(WidgetTester t, String path, Size size) =>
    t.runAsync(() async {
      final box =
          _root.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final picture = await box.toImage();
      expect((picture.width, picture.height), (size.width, size.height));
      final data = await picture.toByteData(format: ui.ImageByteFormat.rawRgba);
      final file = File("store/$path.png");
      await file.create(recursive: true);
      await file.writeAsBytes(
        img.encodePng(
          img.Image.fromBytes(
            width: picture.width,
            height: picture.height,
            bytes: data!.buffer,
            numChannels: 4,
          ).convert(numChannels: 3),
        ),
      );
      picture.dispose();
    });

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      if (File(f).existsSync()) {
        loader.addFont(
          File(f).readAsBytes().then((b) => ByteData.sublistView(b)),
        );
      }
    }
    await loader.load();
  }

  final material =
      "${Platform.environment["FLUTTER_ROOT"]}/bin/cache/artifacts/material_fonts";
  final roboto = [
    for (final w in ["Regular", "Medium", "Bold", "Light"])
      "$material/Roboto-$w.ttf",
  ];
  await load("Roboto", roboto);
  await load("MaterialIcons", ["$material/MaterialIcons-Regular.otf"]);
  await load("ptsans", ["fonts/ptsans/PTS55F.ttf", "fonts/ptsans/PTS75F.ttf"]);
  const system = "/System/Library/Fonts/SFNS.ttf";
  for (final family in [
    "CupertinoSystemText",
    "CupertinoSystemDisplay",
    ".AppleSystemUIFont",
  ]) {
    await load(family, File(system).existsSync() ? [system] : roboto);
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    await _loadFonts();
    await _serveImages();
  });

  for (final shot in _shots) {
    for (final (i, scene) in _scenes.indexed) {
      final path = "${shot.folder}/${i + 1}-${scene.name}";
      testWidgets(path, (t) async {
        debugDefaultTargetPlatformOverride = shot.platform;
        debugDisableShadows = false;
        SharedPreferences.setMockInitialValues({});
        MemoryState.A
          ..reset()
          ..glassTheme = false
          ..alterSort = "custom"
          ..frontingFirst = true
          ..frontingAboveFolders = true
          ..disableGlowAnimations = true;
        Atlantis.A = Atlantis(
          dio: FakeServer(
            (c) => (
              200,
              c.uri.path.contains("/files/")
                  ? exampleImages(avatars: c.uri.path.contains("/avatars/"))
                  : {"access_token": "a", "refresh_token": "r"},
            ),
          ).dio,
          store: MemoryStore("r"),
        );
        final answers = exampleAnswers(_images, DateTime.now());
        NetworkInterface.dio = FakeServer((c) {
          final path = c.uri.hasQuery
              ? "${c.uri.path}?${c.uri.query}"
              : c.uri.path;
          return (
            200,
            answers[path.startsWith("/alters?skip=0&") ? "/alters" : path] ??
                {
                  "success": true,
                  "path": path,
                  "type": c.method,
                  "id": "11111111-1111-4111-8111-111111111111",
                  "reason": "",
                },
          );
        }).dio;
        NetworkCaches.invalidate();

        Future<void> settle() async {
          for (var n = 0; n < 12; n++) {
            await t.pump(const Duration(milliseconds: 100));
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 15)),
            );
          }
          expect(PaintingBinding.instance.imageCache.pendingImageCount, 0);
        }

        await t.runAsync(openAccount);
        await _show(t, shot.size, _picture(shot, scene, i + 5));
        await settle();
        await scene.open?.call(t, settle);
        expect(t.takeException(), null);
        await _save(t, path, shot.size);

        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(minutes: 3));
        debugDefaultTargetPlatformOverride = null;
        debugDisableShadows = true;
      });
    }
  }

  // For those who review the subscriptions: people never see it.
  testWidgets("apple/subscription-review", (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    MemoryState.A.reset();
    const size = Size(1320, 2868);
    await _show(
      t,
      size,
      _picture(
        const _Shot("", size, Size(440, 956), 3, TargetPlatform.iOS),
        _Scene(
          "",
          "",
          _ink,
          "",
          page: SupportUsPage(support: _ExampleSupport()),
        ),
        0,
      ),
    );
    for (var n = 0; n < 5; n++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text("Subscribe"), findsNWidgets(4));
    expect(t.takeException(), null);
    await _save(t, "apple/subscription-review", size);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  const four = ["Juniper", "Wren", "Atlas", "Echo"];
  for (final (path, size, art) in const [
    (
      "apple/product-page-header",
      Size(3840, 1646),
      _Art(
        safe: Rect.fromLTWH(1097, 493, 1646, 661),
        step: 372,
        radius: 128,
        names: four,
      ),
    ),
    (
      "apple/search-results",
      Size(3840, 2560),
      _Art(
        safe: Rect.fromLTWH(836, 765, 2168, 1030),
        step: 560,
        radius: 212,
        names: four,
      ),
    ),
    (
      "apple/universal-header-and-search",
      Size(5244, 2950),
      _Art(
        safe: Rect.fromLTWH(1921, 660, 1402, 962),
        step: 470,
        radius: 210,
        names: ["Juniper", "Wren", "Echo"],
      ),
    ),
    (
      "google-play/feature-graphic",
      Size(1024, 500),
      _Art(
        safe: Rect.fromLTWH(154, 75, 716, 350),
        step: 186,
        radius: 72,
        names: four,
      ),
    ),
  ]) {
    testWidgets(path, (t) async {
      await _show(
        t,
        size,
        CustomPaint(
          painter: art,
          child: SizedBox.fromSize(size: size),
        ),
      );
      expect(t.takeException(), null);
      await _save(t, path, size);
    });
  }

  test("google-play/app-icon", () async {
    final icon = img.decodePng(await File("icons/ios.png").readAsBytes())!;
    final small = img.copyResize(
      icon.convert(numChannels: 4),
      width: 512,
      height: 512,
      interpolation: img.Interpolation.average,
    );
    final file = File("store/google-play/app-icon.png");
    await file.create(recursive: true);
    await file.writeAsBytes(img.encodePng(small));
  });

  test("the alt texts fit", () {
    for (final s in _scenes) {
      expect(s.alt.length, lessThanOrEqualTo(140), reason: s.name);
    }
  });
}
