import 'package:flutter/material.dart'
    as flutter
    show DefaultMaterialLocalizations, Theme, ThemeData;
import 'package:material_ui/material_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/job.dart';
import 'package:switchboard/dart/MemoryState.dart';

/// Packages such as `markdown_widget` still use Flutter's own Material widgets,
/// which don't find the texts of `material_ui`.
const widgetPackages = [flutter.DefaultMaterialLocalizations.delegate];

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

bool get isGlass => MemoryState.A.glassTheme;

ThemeData getApplicationTheme() {
  final ms = MemoryState.A;
  final scheme = ColorScheme.fromSeed(
    seedColor: _seed,
    brightness: Brightness.dark,
    surface: const Color(0xFF13121F),
  );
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
    scaffoldBackgroundColor: isGlass ? Colors.transparent : scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: isGlass ? Colors.transparent : scheme.surface,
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
    chipTheme: isGlass
        ? ChipThemeData(
            // If they weren't see-through, chips would look like holes in the glass.
            color: WidgetStateProperty.resolveWith(
              (states) => Colors.white.withValues(
                alpha: states.contains(WidgetState.selected) ? .24 : .08,
              ),
            ),
            side: const BorderSide(color: Colors.white24),
          )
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
    pageTransitionsTheme: isGlass
        ? PageTransitionsTheme(
            builders: {
              for (final p in TargetPlatform.values)
                p: _GlassTransitions(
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
class _GlassTransitions extends PageTransitionsBuilder {
  final PageTransitionsBuilder inner;
  const _GlassTransitions(this.inner);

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
    GlassBackdrop(child: child),
  );
}

class GlassBackdrop extends StatelessWidget {
  final Widget child;
  const GlassBackdrop({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF2B1B5A), Color(0xFF101430), Color(0xFF0B3A4A)],
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(.9, -.5),
                radius: 1.1,
                colors: [Color(0x99B0408F), Color(0x00B0408F)],
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(-.9, .6),
                  radius: 1,
                  colors: [Color(0x884A6CF0), Color(0x004A6CF0)],
                ),
              ),
            ),
          ),
        ),
      ),
      child,
    ],
  );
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

  const SimplePage({
    super.key,
    required this.title,
    required this.children,
    this.actions,
    this.floatingActionButton,
    this.width = 720,
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title), actions: actions),
    floatingActionButton: floatingActionButton,
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
            children: children,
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
            FilledButton.tonal(onPressed: onPressed, child: Text(button!)),
        ],
      ),
    ),
  );
}

/// The name of whoever is signed in, with the Seal of Astara behind it for
/// employees, as in BugVault.
class AccountName extends StatelessWidget {
  const AccountName({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Atlantis.A.employee,
    builder: (context, _) => Row(
      spacing: 5,
      children: [
        Flexible(child: Text(MemoryState.A.currentUser.Name)),
        if (Atlantis.A.isEmployee)
          const Tooltip(
            message: "Astara employee",
            child: Image(
              image: AssetImage("assets/seal.png"),
              width: 16,
              height: 16,
              filterQuality: FilterQuality.medium,
            ),
          ),
      ],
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
