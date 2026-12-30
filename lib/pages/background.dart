import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/editAlter.dart';
import 'package:switchboard/pages/images.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/background.dart';

/// Lets somebody choose what is behind the app.
Future<void> chooseAppBackground(BuildContext context) => Navigator.push(
  context,
  MaterialPageRoute<void>(
    builder: (_) => BackgroundPage(
      title: "App background",
      initial: MemoryState.A.background.value,
      none: "Standard",
      usual: usualBackground,
      hint:
          "Behind every page, on all your devices. Alters can have their own. "
          "Others see it behind your system, if a permission group allows it.",
      button: "Save",
      onDone: (chosen) async {
        await NetworkInterface.setBackground(chosen);
        MemoryState.A.background.value = chosen;
      },
    ),
  ),
);

/// The page to put together a [Background]. What is chosen is behind the page
/// itself, to see how it looks.
class BackgroundPage extends StatefulWidget {
  final String title;
  final Background? initial;

  /// What having none is called, and what is shown then.
  final String none;
  final Background usual;
  final String hint;
  final String button;

  /// Takes what was chosen. The page stays open if it throws.
  final Future<void> Function(Background? chosen) onDone;
  const BackgroundPage({
    super.key,
    required this.title,
    required this.initial,
    required this.none,
    required this.usual,
    required this.hint,
    required this.button,
    required this.onDone,
  });

  @override
  State<StatefulWidget> createState() => _BackgroundState();
}

/// Gradients to start from.
const _gradients = <(String, Background)>[
  (
    "Liquid",
    Background.gradient([
      0x2B1B5A,
      0x101430,
      0x0B3A4A,
      0xB0408F,
      0x4A6CF0,
    ], shape: GradientShape.glow),
  ),
  (
    "Ember",
    Background.gradient([
      0x3A0F1E,
      0x1C1020,
      0xD9582B,
      0x8E2A6B,
    ], shape: GradientShape.glow),
  ),
  (
    "Forest",
    Background.gradient([
      0x0C2A22,
      0x0E1A1E,
      0x3F9C5A,
      0x1D6E7E,
    ], shape: GradientShape.glow),
  ),
  ("Dusk", Background.gradient([0x1B1440, 0x5B2A6E, 0xA8465F], angle: 180)),
  ("Sea", Background.gradient([0x06202E, 0x0C4A63, 0x146B70], angle: 180)),
  (
    "Rainbow",
    Background.gradient([
      0xA8323E,
      0xA8662A,
      0x8A7F22,
      0x2E7D43,
      0x2A5BA8,
      0x6A3A9C,
    ], dim: 20),
  ),
  (
    "Trans",
    Background.gradient(
      [0x5BCEFA, 0xF5A9B8, 0xFFFFFF, 0xF5A9B8, 0x5BCEFA],
      angle: 180,
      dim: 60,
    ),
  ),
];

class _BackgroundState extends State<BackgroundPage> {
  /// Null for none.
  BackgroundType? _type;

  // Each is kept while another type is looked at.
  Background _color = Background.color(0x2B1B5A);
  Background _gradient = _gradients.first.$2;
  Background? _image;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _type = initial?.type;
    if (initial != null) _take(initial);
  }

  void _take(Background background) {
    switch (background.type) {
      case BackgroundType.color:
        _color = background;
      case BackgroundType.gradient:
        _gradient = background;
      case BackgroundType.image:
        _image = background;
    }
  }

  void _set(Background background) => setState(() => _take(background));

  Background? get _chosen => switch (_type) {
    null => null,
    BackgroundType.color => _color,
    BackgroundType.gradient => _gradient,
    BackgroundType.image => _image,
  };

  /// An image has to be picked before there is something to keep.
  bool get _complete => _type == null || _chosen != null;

  Future<void> _done() async {
    setState(() => _busy = true);
    try {
      await widget.onDone(_chosen);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      showMessage(context, explain(e));
      setState(() => _busy = false);
    }
  }

  Future<Color?> _pickColor(int color) async {
    var picked = BackgroundView.opaque(color);
    final done = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text("Color"),
        content: SingleChildScrollView(
          child: ColorChooser(
            color: picked,
            alpha: false,
            onChanged: (c) => picked = c,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text("Cancel"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text("Choose"),
          ),
        ],
      ),
    );
    return done == true ? picked : null;
  }

  static int _rgb(Color color) => color.toARGB32() & 0xFFFFFF;

  Widget _colorTile(int color, void Function(int) onPicked, {Widget? remove}) =>
      ListTile(
        leading: CircleAvatar(backgroundColor: BackgroundView.opaque(color)),
        title: Text(
          "#${color.toRadixString(16).padLeft(6, "0").toUpperCase()}",
        ),
        trailing: remove,
        onTap: () async {
          final picked = await _pickColor(color);
          if (picked != null && mounted) onPicked(_rgb(picked));
        },
      );

  Widget _chips<T>(Map<T, String> all, T chosen, void Function(T) choose) =>
      Padding(
        padding: const EdgeInsets.all(8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final MapEntry(key: value, value: label) in all.entries)
                Tag(
                  label,
                  selected: value == chosen,
                  onTap: () => choose(value),
                ),
            ],
          ),
        ),
      );

  Widget _slider({
    required String label,
    required int value,
    required int most,
    required void Function(int) onChanged,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label),
        NumberSlider(
          value: value.toDouble(),
          max: most.toDouble(),
          divisions: most ~/ 5,
          label: label,
          onChanged: (v) => onChanged(v.round()),
        ),
      ],
    ),
  );

  List<Widget> _gradientSections() {
    final g = _gradient;
    void change({List<int>? colors, GradientShape? shape, int? angle}) => _set(
      Background.gradient(
        colors ?? g.colors,
        shape: shape ?? g.shape,
        angle: angle ?? g.angle,
        dim: g.dim,
      ),
    );
    return [
      Section(
        title: "Start from one of these",
        children: [
          SizedBox(
            height: 104,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(8),
              children: [
                for (final (name, preset) in _gradients)
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _set(preset),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Column(
                        spacing: 6,
                        children: [
                          SizedBox.square(
                            dimension: 56,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: BackgroundView(preset),
                            ),
                          ),
                          Text(name),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      Section(
        title: "Colors",
        children: [
          for (final (i, color) in g.colors.indexed)
            _colorTile(
              color,
              (c) => change(colors: [...g.colors]..[i] = c),
              remove: g.colors.length <= 2
                  ? null
                  : IconButton(
                      tooltip: "Remove",
                      onPressed: () =>
                          change(colors: [...g.colors]..removeAt(i)),
                      icon: const Icon(Icons.close),
                    ),
            ),
          if (g.colors.length < Background.maxColors)
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text("Add a color"),
              onTap: () async {
                final picked = await _pickColor(g.colors.last);
                if (picked == null || !mounted) return;
                change(colors: [...g.colors, _rgb(picked)]);
              },
            ),
        ],
      ),
      Section(
        title: "Shape",
        children: [
          _chips(
            const {
              GradientShape.glow: "Glow",
              GradientShape.linear: "Straight",
              GradientShape.radial: "From the middle",
              GradientShape.sweep: "Around",
            },
            g.shape,
            (shape) => change(shape: shape),
          ),
          if (g.shape == GradientShape.glow)
            const ListTile(
              subtitle: Text("The last two colors glow over the others."),
            ),
          if (g.shape == GradientShape.linear)
            _slider(
              label: "Direction: ${g.angle}°",
              value: g.angle,
              most: 355,
              onChanged: (v) => change(angle: v),
            ),
        ],
      ),
    ];
  }

  void _setImage(String image) =>
      _set(_image?.withImage(image) ?? Background.image(image));

  Widget _imageSection() => Section(
    title: "Image",
    children: [
      ListTile(
        leading: const Icon(Icons.photo_library),
        title: const Text("Choose or upload an image"),
        subtitle: const Text("GIFs move"),
        onTap: () async {
          final image = await pickImage(context, ImageCollection.images);
          if (image != null && mounted) _setImage(image.reference);
        },
      ),
      ListTile(
        leading: const Icon(Icons.link),
        title: const Text("Copy one from a web address"),
        onTap: () async {
          final image = await imageFromWeb(context, ImageCollection.images);
          if (image != null && mounted) _setImage(image);
        },
      ),
      if (_image case final image?)
        _chips(
          const {
            ImageFit.cover: "Fill the page",
            ImageFit.contain: "Show all of it",
            ImageFit.tile: "Repeat",
          },
          image.fit,
          (fit) =>
              _set(Background.image(image.image, fit: fit, dim: image.dim)),
        ),
    ],
  );

  /// Whether the light text of the app is hard to read on its lightest color.
  /// What an image looks like isn't known.
  static bool _tooLight(Background b) => b.colors.any((c) {
    final shown = Color.lerp(
      BackgroundView.opaque(c),
      Colors.black,
      b.dim / 100,
    )!;
    return 1.05 / (shown.computeLuminance() + .05) < 4.5;
  });

  @override
  Widget build(BuildContext context) {
    final chosen = _chosen;
    return PopScope(
      canPop: chosen == widget.initial,
      onPopInvokedWithResult: (popped, _) async {
        if (popped) return;
        final navigator = Navigator.of(context);
        if (await confirm(
          context,
          title: "Leave without saving?",
          text: "The background stays as it was.",
          button: "Leave",
        )) {
          navigator.pop();
        }
      },
      child: SimplePage(
        title: widget.title,
        background:
            Images.behind(MemoryState.A.currentUser.ID.toString(), chosen) ??
            widget.usual,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: _busy || !_complete ? null : _done,
              child: Text(widget.button),
            ),
          ),
        ],
        children: [
          Text(widget.hint),
          const SizedBox(height: 24),
          Section(
            title: "Kind",
            children: [
              _chips(
                {
                  null: widget.none,
                  BackgroundType.color: "Color",
                  BackgroundType.gradient: "Gradient",
                  BackgroundType.image: "Image or GIF",
                },
                _type,
                (type) => setState(() => _type = type),
              ),
            ],
          ),
          ...switch (_type) {
            null => const [],
            BackgroundType.color => [
              Section(
                title: "Color",
                children: [
                  _colorTile(
                    _color.colors.first,
                    (c) => _set(Background.color(c, dim: _color.dim)),
                  ),
                ],
              ),
            ],
            BackgroundType.gradient => _gradientSections(),
            BackgroundType.image => [_imageSection()],
          },
          if (chosen != null)
            Section(
              title: "Readability",
              children: [
                _slider(
                  label: "Darken: ${chosen.dim}%",
                  value: chosen.dim,
                  most: Background.maxDim,
                  onChanged: (v) => _set(chosen.withDim(v)),
                ),
                if (_tooLight(chosen))
                  const ListTile(
                    leading: Icon(Icons.warning_amber),
                    title: Text("Text is hard to read on this"),
                    subtitle: Text("Darken it more, or choose darker colors."),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
