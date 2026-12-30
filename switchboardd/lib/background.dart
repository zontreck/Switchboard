/// What is behind a page of the app: that of an account is behind all of them,
/// and an alter can have another one behind theirs.
///
/// In JSON, as everywhere:
///
///     {type: "color",    colors: ["#RRGGBB"], dim}
///     {type: "gradient", colors: [2 to 6 of them], shape, angle, dim}
///     {type: "image",    image: reference, fit, dim}
///
/// The app and the server both read it with this, so that nobody can store
/// something for others that the app wouldn't make itself.
class Background {
  static const int maxColors = 6;

  /// The darkest that it can be made. Above it, it could just as well be black.
  static const int maxDim = 90;
  static const int _maxImage = 1024;

  final BackgroundType type;

  /// Each as 0xRRGGBB.
  final List<int> colors;
  final GradientShape shape;

  /// In degrees, where 0 goes up and 90 to the right. Only for
  /// [GradientShape.linear].
  final int angle;

  /// Like the banner of an alter: the name of an image, or an https address.
  /// That can be a GIF.
  final String image;
  final ImageFit fit;

  /// How much black is over it, in percent, so that text can be read.
  final int dim;

  Background.color(int color, {this.dim = 0})
    : type = BackgroundType.color,
      colors = [color],
      shape = GradientShape.linear,
      angle = 0,
      image = "",
      fit = ImageFit.cover;

  const Background.gradient(
    this.colors, {
    this.shape = GradientShape.linear,
    this.angle = 135,
    this.dim = 0,
  }) : type = BackgroundType.gradient,
       image = "",
       fit = ImageFit.cover;

  const Background.image(this.image, {this.fit = ImageFit.cover, this.dim = 40})
    : type = BackgroundType.image,
      colors = const [],
      shape = GradientShape.linear,
      angle = 0;

  /// The same with another image, such as its full address.
  Background withImage(String image) =>
      Background.image(image, fit: fit, dim: dim);

  Background withDim(int dim) => switch (type) {
    BackgroundType.color => Background.color(colors.single, dim: dim),
    BackgroundType.gradient => Background.gradient(
      colors,
      shape: shape,
      angle: angle,
      dim: dim,
    ),
    BackgroundType.image => Background.image(image, fit: fit, dim: dim),
  };

  static String _hex(int color) =>
      "#${color.toRadixString(16).padLeft(6, "0").toUpperCase()}";

  Map<String, dynamic> toJson() => {
    "type": type.name,
    if (colors.isNotEmpty) "colors": [for (final c in colors) _hex(c)],
    if (type == BackgroundType.gradient) ...{
      "shape": shape.name,
      "angle": angle,
    },
    if (type == BackgroundType.image) ...{"image": image, "fit": fit.name},
    "dim": dim,
  };

  static final _hexColor = RegExp(r'^#[0-9A-Fa-f]{6}$');

  /// Null if anything about it is wrong, or if there is none. Whether an image
  /// may be used is up to whoever reads it.
  static Background? read(Object? js) {
    if (js is! Map) return null;
    final dim = js['dim'] ?? 0;
    if (dim is! int || dim < 0 || dim > maxDim) return null;
    final type = BackgroundType.values.asNameMap()[js['type']];
    if (type == null) return null;
    if (type == BackgroundType.image) {
      final image = js['image'];
      final fit = ImageFit.values.asNameMap()[js['fit'] ?? "cover"];
      if (image is! String || image.isEmpty || image.length > _maxImage) {
        return null;
      }
      return fit == null ? null : Background.image(image, fit: fit, dim: dim);
    }
    final list = js['colors'];
    if (list is! List || list.length > maxColors) return null;
    final colors = <int>[];
    for (final c in list) {
      if (c is! String || !_hexColor.hasMatch(c)) return null;
      colors.add(int.parse(c.substring(1), radix: 16));
    }
    if (type == BackgroundType.color) {
      return colors.length == 1
          ? Background.color(colors.single, dim: dim)
          : null;
    }
    final shape = GradientShape.values.asNameMap()[js['shape'] ?? "linear"];
    final angle = js['angle'] ?? 0;
    if (colors.length < 2 || shape == null) return null;
    if (angle is! int || angle < 0 || angle >= 360) return null;
    return Background.gradient(colors, shape: shape, angle: angle, dim: dim);
  }

  @override
  bool operator ==(Object other) =>
      other is Background && "${other.toJson()}" == "${toJson()}";

  @override
  int get hashCode => "${toJson()}".hashCode;
}

enum BackgroundType { color, gradient, image }

enum GradientShape {
  linear,
  radial,
  sweep,

  /// The last two colors glow from the sides over a gradient of the others, as
  /// behind liquid glass.
  glow,
}

enum ImageFit {
  /// Fills the page, and may cut something off.
  cover,

  /// All of it, with an empty space around it.
  contain,

  /// Again and again.
  tile,
}
