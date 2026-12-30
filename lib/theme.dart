import 'dart:math';

import 'package:flutter/material.dart'
    as flutter
    show DefaultMaterialLocalizations, Material, MaterialType, Theme, ThemeData;
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/dart/job.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboardd/background.dart';

/// Packages such as `markdown_widget` still use Flutter's own Material widgets,
/// which don't find the texts of `material_ui`.
const widgetPackages = [flutter.DefaultMaterialLocalizations.delegate];

/// Picks a color, by hand or by its code. `flutter_colorpicker` looks for
/// Flutter's own Material above it, and its text doesn't show without.
class ColorChooser extends StatelessWidget {
  final Color color;
  final ValueChanged<Color> onChanged;
  final bool alpha;
  const ColorChooser({
    super.key,
    required this.color,
    required this.onChanged,
    this.alpha = true,
  });

  @override
  Widget build(BuildContext context) => flutter.Theme(
    data: flutter.ThemeData.dark(),
    child: flutter.Material(
      type: flutter.MaterialType.transparency,
      child: ColorPicker(
        pickerColor: color,
        enableAlpha: alpha,
        hexInputBar: true,
        onColorChanged: onChanged,
      ),
    ),
  );
}

/// Null if nothing was chosen.
Future<Color?> pickColor(BuildContext context, String title, Color from) async {
  var color = from.a == 0 ? Colors.deepPurple : from;
  final done = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: ColorChooser(color: color, onChanged: (c) => color = c),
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
  return done == true ? color : null;
}

/// `markdown_widget` takes the color of bullets from Flutter's own theme, which
/// is a light one unless told otherwise.
class DarkMarkdown extends StatelessWidget {
  final Widget child;
  const DarkMarkdown({super.key, required this.child});

  static final _theme = flutter.ThemeData.dark();

  @override
  Widget build(BuildContext context) =>
      flutter.Theme(data: _theme, child: child);
}

/// Keeps a page out of the way of what the device shows at its sides: the camera
/// and clock of a closed iPhone Duo, or the notch of a phone on its side. Lists
/// still go on below the bottom.
class BesideCamera extends StatelessWidget {
  final Widget child;
  const BesideCamera({super.key, required this.child});

  @override
  Widget build(BuildContext context) =>
      SafeArea(top: false, bottom: false, child: child);
}

/// Everything rounded in the app uses this.
const double RADIUS = 16;

const Color _seed = Color(0xFF7B6FE0);
const Color _surface = Color(0xFF13121F);

bool get isGlass => MemoryState.A.glassTheme;

ThemeData getApplicationTheme() {
  final ms = MemoryState.A;
  // What is behind the page is drawn by [AppBackdrop] then.
  final seeThrough = isGlass || ms.background.value != null;
  final colors = ColorScheme.fromSeed(
    seedColor: _seed,
    brightness: Brightness.dark,
    surface: _surface,
  );
  // Buttons that aren't the main one, and whatever is chosen, let the glass
  // through too.
  final scheme = isGlass
      ? colors.copyWith(
          secondaryContainer: Colors.white.withValues(alpha: .2),
          onSecondaryContainer: Colors.white,
        )
      : colors;
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(RADIUS),
  );
  final field = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: scheme.outlineVariant),
  );
  return ThemeData(
    brightness: Brightness.dark,
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: ms.useCustomFont ? ms.customFontFamily : null,
    scaffoldBackgroundColor: seeThrough ? Colors.transparent : scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: seeThrough ? Colors.transparent : scheme.surface,
      scrolledUnderElevation: 0,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      shape: isGlass
          ? shape.copyWith(side: const BorderSide(color: Colors.white12))
          : shape,
      color: isGlass
          ? Colors.white.withValues(alpha: .08)
          : scheme.surfaceContainer,
    ),
    filledButtonTheme: isGlass
        ? FilledButtonThemeData(style: glassButton(glassAccent))
        : null,
    elevatedButtonTheme: isGlass
        ? ElevatedButtonThemeData(style: glassButton())
        : null,
    outlinedButtonTheme: isGlass
        ? OutlinedButtonThemeData(style: glassButton())
        : null,
    listTileTheme: ListTileThemeData(shape: shape),
    dialogTheme: DialogThemeData(
      backgroundColor: isGlass ? const Color(0xF0232040) : null,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white.withValues(alpha: .05),
      border: field,
      enabledBorder: field,
      focusedBorder: field.copyWith(
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: .5),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    pageTransitionsTheme: seeThrough
        ? PageTransitionsTheme(
            builders: {
              for (final p in TargetPlatform.values)
                p: _BackdropTransitions(
                  const PageTransitionsTheme().builders[p] ??
                      const FadeForwardsPageTransitionsBuilder(),
                ),
            },
          )
        : null,
  );
}

/// Puts the backdrop behind each page, as glass needs something to bend. It is
/// for each page and not once for all, or one would see the last page through
/// the next one while it slides in.
class _BackdropTransitions extends PageTransitionsBuilder {
  final PageTransitionsBuilder inner;
  const _BackdropTransitions(this.inner);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => inner.buildTransitions(
    route,
    context,
    animation,
    secondaryAnimation,
    AppBackdrop(child: child),
  );
}

/// What is behind the app if nobody chose something else.
Background get usualBackground => isGlass
    ? const Background.gradient([
        0x2B1B5A,
        0x101430,
        0x0B3A4A,
        0xB0408F,
        0x4A6CF0,
      ], shape: GradientShape.glow)
    : Background.color(_surface.toARGB32() & 0xFFFFFF);

/// What is behind the app now.
Background get appBackground =>
    Images.behind(
      MemoryState.A.currentUser.ID.toString(),
      MemoryState.A.background.value,
    ) ??
    usualBackground;

/// Puts what is behind the app behind [child].
class AppBackdrop extends StatelessWidget {
  final Widget child;
  const AppBackdrop({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      ValueListenableBuilder(
        valueListenable: MemoryState.A.background,
        builder: (_, _, _) => BackgroundView(appBackground),
      ),
      child,
    ],
  );
}

/// Shows a page in front of its own background. With null, that is the one of
/// the app.
class PageBackground extends StatelessWidget {
  final Background? background;
  final Widget child;
  const PageBackground({super.key, this.background, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // It always has the same widgets, so that the page keeps its state when the
    // background comes or goes.
    return Stack(
      fit: StackFit.expand,
      children: [
        background == null ? const SizedBox() : BackgroundView(background!),
        Theme(
          data: background == null
              ? theme
              : theme.copyWith(
                  scaffoldBackgroundColor: Colors.transparent,
                  appBarTheme: theme.appBarTheme.copyWith(
                    backgroundColor: Colors.transparent,
                  ),
                ),
          child: child,
        ),
      ],
    );
  }
}

/// Draws a background. Images have to have their full address, see
/// [Images.behind].
class BackgroundView extends StatelessWidget {
  final Background background;
  const BackgroundView(this.background, {super.key});

  /// Larger ones only take up memory. GIFs are never made smaller.
  static const int _most = 3000;

  @override
  Widget build(BuildContext context) {
    final b = background;
    return RepaintBoundary(
      child: ExcludeSemantics(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Behind images, for while they load and for what they leave open.
            ColoredBox(
              color: b.type == BackgroundType.color
                  ? opaque(b.colors.first)
                  : _surface,
            ),
            if (b.type == BackgroundType.gradient)
              for (final gradient in _gradients(b))
                DecoratedBox(decoration: BoxDecoration(gradient: gradient)),
            if (b.type == BackgroundType.image)
              Image(
                image: ResizeImage(
                  NetworkImage(b.image),
                  width: _most,
                  height: _most,
                  policy: ResizeImagePolicy.fit,
                ),
                fit: switch (b.fit) {
                  ImageFit.cover => BoxFit.cover,
                  ImageFit.contain => BoxFit.contain,
                  ImageFit.tile => BoxFit.none,
                },
                alignment: b.fit == ImageFit.tile
                    ? Alignment.topLeft
                    : Alignment.center,
                repeat: b.fit == ImageFit.tile
                    ? ImageRepeat.repeat
                    : ImageRepeat.noRepeat,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox(),
              ),
            if (b.dim > 0)
              ColoredBox(color: Colors.black.withValues(alpha: b.dim / 100)),
          ],
        ),
      ),
    );
  }

  static Color opaque(int color) => Color(0xFF000000 | color);

  static List<Gradient> _gradients(Background b) {
    final colors = [for (final c in b.colors) opaque(c)];
    switch (b.shape) {
      case GradientShape.linear:
        final angle = b.angle * pi / 180;
        // Goes into the corners, as in CSS, whatever the angle.
        final (x, y) = (sin(angle), -cos(angle));
        final most = max(x.abs(), y.abs());
        final end = Alignment(x / most, y / most);
        return [LinearGradient(begin: -end, end: end, colors: colors)];
      case GradientShape.radial:
        return [RadialGradient(radius: 1, colors: colors)];
      case GradientShape.sweep:
        // Ends as it began, or there would be an edge.
        return [
          SweepGradient(colors: [...colors, colors.first]),
        ];
      case GradientShape.glow:
        final [...base, right, left] = colors;
        if (base.isEmpty) base.add(Color.lerp(right, Colors.black, .7)!);
        RadialGradient glow(
          Color color,
          double alpha,
          double radius,
          Alignment center,
        ) => RadialGradient(
          center: center,
          radius: radius,
          colors: [
            color.withValues(alpha: alpha),
            color.withValues(alpha: 0),
          ],
        );
        return [
          LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: base.length == 1 ? [...base, ...base] : base,
          ),
          glow(right, .6, 1.1, const Alignment(.9, -.5)),
          glow(left, .53, 1, const Alignment(-.9, .6)),
        ];
    }
  }
}

LiquidGlassSettings glassSettings({Color? tint, double opacity = .28}) =>
    LiquidGlassSettings(
      glassColor: (tint ?? Colors.white).withValues(
        alpha: tint == null ? .08 : opacity,
      ),
      thickness: 18,
      blur: 8,
      lightIntensity: .6,
      refractiveIndex: 1.2,
    );

/// A surface: glass or a card, whichever the theme says.
class Panel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final double radius;

  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(8),
    this.color,
    this.radius = RADIUS,
  });

  @override
  Widget build(BuildContext context) {
    // Ink needs a Material above the glass, or it is drawn under it.
    final content = Material(
      type: MaterialType.transparency,
      child: Padding(padding: padding, child: child),
    );
    if (!isGlass) {
      return Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        color: color,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
        child: content,
      );
    }
    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      settings: glassSettings(tint: color),
      shape: LiquidRoundedRectangle(borderRadius: radius),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }
}

/// A title and a panel below it.
class Section extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const Section({super.key, required this.title, required this.children});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        Panel(child: Column(children: children)),
      ],
    ),
  );
}

/// A page with a title, whose content doesn't get wider than is good to read.
class SimplePage extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final List<Widget>? actions;
  final Widget? floatingActionButton;
  final double width;

  /// See [PageBackground].
  final Background? background;

  /// A bar with parts of the page. Each [part] keeps where it was scrolled to.
  final Widget? bar;
  final Object? part;

  /// Below the [children].
  final List<Widget> slivers;

  const SimplePage({
    super.key,
    required this.title,
    this.children = const [],
    this.slivers = const [],
    this.actions,
    this.floatingActionButton,
    this.width = 720,
    this.background,
    this.bar,
    this.part,
  });

  @override
  Widget build(BuildContext context) => PageBackground(
    background: background,
    child: Scaffold(
      extendBody: bar != null && isGlass,
      appBar: AppBar(title: Text(title), actions: actions),
      bottomNavigationBar: bar,
      floatingActionButton: floatingActionButton,
      body: SafeArea(
        // The end can be scrolled out from behind the bar.
        bottom: bar == null,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width),
            child: CustomScrollView(
              key: part == null ? null : PageStorageKey(part),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  sliver: SliverList.list(children: children),
                ),
                for (final sliver in slivers)
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: sliver,
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(height: bar == null ? 96 : 140),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Something didn't work, or there is nothing here.
class Notice extends StatelessWidget {
  final IconData icon;
  final String text;
  final String? button;
  final void Function()? onPressed;
  const Notice({
    super.key,
    required this.icon,
    required this.text,
    this.button,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          Icon(icon, size: 56, color: Theme.of(context).colorScheme.outline),
          Text(text, textAlign: TextAlign.center),
          if (button != null)
            FilledButton.tonal(
              style: tonalStyle,
              onPressed: onPressed,
              child: Text(button!),
            ),
        ],
      ),
    ),
  );
}

/// A username, with the Seal of Astara behind it for employees, as in BugVault.
class PersonName extends StatelessWidget {
  final String name;
  final bool employee;
  const PersonName(this.name, {super.key, required this.employee});

  @override
  Widget build(BuildContext context) => !employee
      ? Text(name)
      : Text.rich(
          TextSpan(
            text: name,
            children: const [
              // Behind the last word, also if a long name takes two lines.
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: EdgeInsets.only(left: 5),
                  child: Tooltip(
                    message: "Astara employee",
                    child: Image(
                      image: AssetImage("assets/seal.png"),
                      width: 16,
                      height: 16,
                      filterQuality: FilterQuality.medium,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
}

/// The name of whoever is signed in.
class AccountName extends StatelessWidget {
  const AccountName({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Atlantis.A.employee,
    builder: (context, _) => PersonName(
      MemoryState.A.currentUser.Name,
      employee: Atlantis.A.isEmployee,
    ),
  );
}

void showMessage(BuildContext context, String text) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

/// Asks before something that can't be undone.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String button,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Text(text),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Cancel"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(button),
          ),
        ],
      ),
    ) ??
    false;

String fileSize(int bytes) => bytes < 1000
    ? "$bytes bytes"
    : bytes < 1000000
    ? "${(bytes / 1000).toStringAsFixed(1)} KB"
    : "${(bytes / 1000000).toStringAsFixed(1)} MB";

/// `3 alters`, or `1 alter`.
String howMany(int n, String one, [String? more]) =>
    "$n ${n == 1 ? one : more ?? "${one}s"}";

String isoDate(DateTime d) =>
    "${d.year}-${"${d.month}".padLeft(2, "0")}-${"${d.day}".padLeft(2, "0")}";

/// In place of a page's content while something takes a while: every step of
/// it, with what is going on in each.
class Working extends StatelessWidget {
  final Job job;
  const Working(this.job, {super.key});

  Widget _step(BuildContext context, JobStep step) {
    final theme = Theme.of(context);
    final faded = theme.colorScheme.onSurfaceVariant;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        switch (step.state) {
          JobState.waiting => Icon(Icons.circle_outlined, color: faded),
          JobState.running => Icon(
            Icons.arrow_circle_right,
            color: theme.colorScheme.primary,
          ),
          JobState.done => Icon(
            Icons.check_circle,
            color: theme.colorScheme.primary,
          ),
        },
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(
                step.title,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: step.state == JobState.waiting ? faded : null,
                ),
              ),
              if (step.detail.isNotEmpty)
                Text(
                  step.detail,
                  style: theme.textTheme.bodySmall?.copyWith(color: faded),
                ),
              if (step.state == JobState.running)
                LinearProgressIndicator(value: step.done),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Panel(
    padding: const EdgeInsets.all(24),
    child: ListenableBuilder(
      listenable: job,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Text(
            "${job.finished} of ${job.steps.length} steps done, "
            "${(job.done * 100).floor()}%",
            style: Theme.of(context).textTheme.titleMedium,
          ),
          LinearProgressIndicator(value: job.done),
          for (final step in job.steps) _step(context, step),
        ],
      ),
    ),
  );
}
