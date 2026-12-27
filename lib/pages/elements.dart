import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/payloads.dart';
import 'package:text_scroll/text_scroll.dart';

/// `2d 3h 5m`, or seconds if it is less than a minute.
String formatSpan(int seconds) {
  if (seconds < 60) return "${seconds < 0 ? 0 : seconds}s";
  final parts = <String>[];
  for (final (unit, length) in const [
    ("w", 604800),
    ("d", 86400),
    ("h", 3600),
    ("m", 60),
  ]) {
    if (seconds >= length) parts.add("${seconds ~/ length}$unit");
    seconds %= length;
  }
  return parts.join(" ");
}

/// The glowing outline of whoever fronts.
///
/// The outline is [width] wide, and the child is inside of it. That has to be
/// [radius] - [width] round and have no margin. The outline goes on for a pixel
/// below the child, or its soft edge and that of the child would let through a
/// thin line of what is behind.
class Glow extends StatefulWidget {
  static const double width = 2;

  final double radius;
  final List<Color> colors;
  final Widget child;
  const Glow({
    super.key,
    required this.radius,
    required this.colors,
    required this.child,
  });

  @override
  State<Glow> createState() => _GlowState();
}

class _GlowState extends State<Glow> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  );

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still =
        widget.colors.length < 2 ||
        MemoryState.A.disableGlowAnimations ||
        MediaQuery.disableAnimationsOf(context);
    if (still) {
      _turn.stop();
    } else if (!_turn.isAnimating) {
      _turn.repeat();
    }
    return RepaintBoundary(
      child: CustomPaint(
        painter: _GlowPainter(_turn, widget.radius, widget.colors),
        child: Padding(
          padding: const EdgeInsets.all(Glow.width),
          child: RepaintBoundary(child: widget.child),
        ),
      ),
    );
  }
}

class _GlowPainter extends CustomPainter {
  final Animation<double> turn;
  final double radius;
  final List<Color> colors;
  _GlowPainter(this.turn, this.radius, this.colors) : super(repaint: turn);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final outline = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final shader = SweepGradient(
      // Ends as it begins, so there is no hard edge.
      colors: [...colors, colors.first],
      transform: GradientRotation(turn.value * 2 * pi),
    ).createShader(rect);
    canvas.drawRRect(
      outline,
      Paint()
        ..shader = shader
        ..maskFilter = const MaskFilter.blur(BlurStyle.outer, 8),
    );
    canvas.drawDRRect(
      outline,
      outline.deflate(Glow.width + 1),
      Paint()..shader = shader,
    );
  }

  @override
  bool shouldRepaint(_GlowPainter old) =>
      old.radius != radius || !listEquals(old.colors, colors);
}

/// An alter, as a card. How it looks is in the appearance settings.
class AlterWidget extends StatelessWidget {
  final String name;
  final String pronouns;

  /// The address of the avatar, or null for the placeholder.
  final String? image;
  final Color? color;

  /// Unix times. An end of 0 is still fronting, a start of 0 never did.
  final int frontStart;
  final int frontEnd;

  /// Below the name.
  final String? note;
  final bool selected;
  final void Function()? onTap;

  /// Where to show a menu: long press, right click or the button for it.
  final void Function(Offset position)? onMenu;
  final Widget? trailing;

  const AlterWidget({
    super.key,
    required this.name,
    this.pronouns = "",
    this.image,
    this.color,
    this.frontStart = 0,
    this.frontEnd = 0,
    this.note,
    this.selected = false,
    this.onTap,
    this.onMenu,
    this.trailing,
  });

  bool get fronting => frontStart > 0 && frontEnd == 0;

  @override
  Widget build(BuildContext context) {
    final ms = MemoryState.A;
    final background = color ?? getAlterBackgroundColor();
    final text = isGlass
        ? Colors.white
        : getReadableTextColor(background, getAlterTextColor());
    final outer = ms.roundedBorder ? RADIUS : 0.0;
    final radius = fronting && outer > 0 ? outer - Glow.width : outer;
    final flush = ms.flushPictures;
    final theme = Theme.of(context).textTheme;

    final card = Panel(
      color: background,
      radius: radius,
      padding: EdgeInsets.zero,
      child: GestureDetector(
        onSecondaryTapUp: onMenu == null
            ? null
            : (d) => onMenu!(d.globalPosition),
        onLongPressStart: onMenu == null
            ? null
            : (d) => onMenu!(d.globalPosition),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(radius),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: selected
                  ? Border.all(color: Colors.white, width: 2)
                  : null,
            ),
            child: Row(
              children: [
                Padding(
                  padding: EdgeInsets.all(flush ? 0 : 8),
                  child: AlterImage(
                    address: image,
                    size: flush ? 80 : 64,
                    radius: flush || ms.squarePicture ? 0 : 12,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _line(name, theme.titleLarge!.copyWith(color: text)),
                        if (pronouns.isNotEmpty)
                          _line(
                            pronouns,
                            theme.bodyMedium!.copyWith(
                              color: text.withValues(alpha: .8),
                            ),
                          ),
                        if (fronting && note == null)
                          FrontTimer(
                            since: frontStart,
                            style: theme.bodySmall!.copyWith(
                              color: text.withValues(alpha: .8),
                            ),
                          ),
                        if (note != null)
                          Text(
                            note!,
                            style: theme.bodySmall!.copyWith(
                              color: text.withValues(alpha: .8),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (trailing != null)
                  IconTheme.merge(
                    data: IconThemeData(color: text),
                    child: trailing!,
                  ),
                if (onMenu != null)
                  Builder(
                    builder: (context) => IconButton(
                      tooltip: "Options",
                      icon: Icon(Icons.more_vert, color: text),
                      onPressed: () {
                        final box = context.findRenderObject()! as RenderBox;
                        onMenu!(
                          box.localToGlobal(box.size.bottomLeft(Offset.zero)),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!fronting) return card;
    return Glow(
      radius: outer,
      colors: getCustomGlow(alterPreferedColor: background),
      child: card,
    );
  }

  Widget _line(String text, TextStyle style) {
    if (MemoryState.A.overflowAnimate) {
      return TextScroll(
        text,
        style: style,
        mode: TextScrollMode.endless,
        fadedBorder: true,
        fadedBorderWidth: 0.02,
        pauseBetween: const Duration(seconds: 5),
        velocity: const Velocity(pixelsPerSecond: Offset(20, 0)),
      );
    }
    return Text(
      text,
      maxLines: 1,
      style: style,
      overflow: MemoryState.A.overflowDots
          ? TextOverflow.ellipsis
          : TextOverflow.clip,
    );
  }
}

/// How long somebody has been fronting, kept up to date.
class FrontTimer extends StatelessWidget {
  final int since;
  final TextStyle? style;
  const FrontTimer({super.key, required this.since, this.style});

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: Stream<void>.periodic(const Duration(seconds: 10)),
    builder: (_, _) => Text(
      "Fronting for ${formatSpan(TimeUtils.getUnixTimestamp() - since)}",
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

/// An avatar. The placeholder is part of the app.
class AlterImage extends StatelessWidget {
  final String? address;
  final double size;
  final double radius;
  const AlterImage({
    super.key,
    required this.address,
    this.size = 64,
    this.radius = 12,
  });

  @override
  Widget build(BuildContext context) {
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).round();
    final placeholder = Image.asset(
      "assets/placeholder_avatar.png",
      width: size,
      height: size,
      fit: BoxFit.cover,
      cacheWidth: pixels,
      excludeFromSemantics: true,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: address == null
          ? placeholder
          : Image.network(
              address!,
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: pixels,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}

class FieldWidget extends StatelessWidget {
  bool roundedElement = true;
  ServerField field;
  Color backgroundColor;
  Color textColor;
  Function() onTap;
  bool enableReorder = false;

  FieldWidget({
    super.key,
    required this.field,
    required this.onTap,
    this.roundedElement = true,
    this.enableReorder = false,
    this.backgroundColor = Colors.grey,
    this.textColor = Colors.white70,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 8,
      shape: roundedElement ? null : BoxBorder.all(),
      margin: roundedElement ? null : EdgeInsetsGeometry.zero,
      color: backgroundColor,

      child: SizedBox(
        height: field.fieldType.value() <= -1 ? 95 : 75,
        child: ListTile(
          leading: Icon(Icons.edit),
          title: Text(
            field.fieldName,
            style: TextStyle(fontSize: 22, color: textColor),
          ),
          onTap: onTap,
          trailing: enableReorder ? Icon(Icons.menu) : null,
          subtitle: Text(
            "Order: ${field.sortOrder}${field.fieldType.value() <= -1 ? "\n(REQUIRED FIELD)" : ""}",
          ),
        ),
      ),
    );
  }
}

Future<List<DropdownMenuEntry<ServerFieldType>>> getFieldMenuEntries({
  bool includeSystem = false,
}) async {
  List<DropdownMenuEntry<ServerFieldType>> entries = [];
  for (var val in ServerFieldType.values) {
    if (val != ServerFieldType.Unknown) {
      if (includeSystem || val.value() >= 0) {
        entries.add(DropdownMenuEntry(value: val, label: val.toString()));
      }
    }
  }

  return entries;
}
