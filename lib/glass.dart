import 'dart:async';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:switchboard/theme.dart';

// Buttons, toggles and choosers. They are liquid glass if the theme is, and the
// usual ones of Material if it isn't.

/// What is on, chosen, or the main button. White can be read on both.
const Color glassAccent = Color(0xFF5E50CF);
const Color glassDanger = Color(0xFFBE2F3E);

/// How buttons look with Liquid Glass. Without a [tint], they are clear.
ButtonStyle glassButton([Color? tint]) {
  final text = WidgetStateProperty.resolveWith(
    (states) =>
        states.contains(WidgetState.disabled) ? Colors.white38 : Colors.white,
  );
  return ButtonStyle(
    backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
    foregroundColor: text,
    iconColor: text,
    elevation: const WidgetStatePropertyAll(0),
    // The glass has its own edge.
    side: const WidgetStatePropertyAll(BorderSide.none),
    shape: const WidgetStatePropertyAll(StadiumBorder()),
    backgroundBuilder: (_, states, child) => GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      settings: glassSettings(
        tint: states.contains(WidgetState.disabled) ? null : tint,
        opacity: .8,
      ),
      shape: const LiquidRoundedRectangle(borderRadius: 100),
      // Lights up below the finger.
      glowIntensity: states.contains(WidgetState.pressed) ? 1 : 0,
      child: child,
    ),
  );
}

/// For buttons that aren't the main one. Null leaves them as they are.
ButtonStyle? get tonalStyle => isGlass ? glassButton() : null;

/// The button that floats above a page.
class FloatingButton extends StatelessWidget {
  final Widget icon;
  final String? label;
  final String? tooltip;
  final VoidCallback? onPressed;
  const FloatingButton({
    super.key,
    required this.icon,
    this.label,
    this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    if (!isGlass) {
      return label == null
          ? FloatingActionButton(
              tooltip: tooltip,
              onPressed: onPressed,
              child: icon,
            )
          : FloatingActionButton.extended(
              tooltip: tooltip,
              onPressed: onPressed,
              icon: icon,
              label: Text(label!),
            );
    }
    final style = glassButton(glassAccent).copyWith(
      minimumSize: const WidgetStatePropertyAll(Size(56, 56)),
      iconSize: const WidgetStatePropertyAll(24),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: label == null ? 0 : 20),
      ),
    );
    final button = label == null
        ? FilledButton(style: style, onPressed: onPressed, child: icon)
        : FilledButton.icon(
            style: style,
            onPressed: onPressed,
            icon: icon,
            label: Text(label!),
          );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

/// Something to turn on or off, in a list.
class Toggle extends StatelessWidget {
  final Widget title;
  final Widget? subtitle;
  final Widget? secondary;
  final bool value;

  /// Null if it can't be changed now.
  final ValueChanged<bool>? onChanged;
  final EdgeInsetsGeometry? contentPadding;
  final ShapeBorder? shape;

  /// Is a check box without Liquid Glass.
  final bool box;
  const Toggle({
    super.key,
    required this.title,
    this.subtitle,
    this.secondary,
    required this.value,
    required this.onChanged,
    this.contentPadding,
    this.shape,
    this.box = false,
  });

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    if (isGlass) {
      // One thing for screen readers: the text and the switch together.
      return MergeSemantics(
        child: ListTile(
          leading: secondary,
          title: title,
          subtitle: subtitle,
          contentPadding: contentPadding,
          shape: shape,
          enabled: change != null,
          onTap: change == null ? null : () => change(!value),
          trailing: GlassSwitch(
            value: value,
            onChanged: change,
            useOwnLayer: true,
            quality: GlassQuality.standard,
            activeColor: glassAccent,
            inactiveColor: Colors.white24,
          ),
        ),
      );
    }
    if (box) {
      return CheckboxListTile(
        secondary: secondary,
        title: title,
        subtitle: subtitle,
        contentPadding: contentPadding,
        shape: shape,
        value: value,
        onChanged: change == null ? null : (v) => change(v ?? false),
      );
    }
    return SwitchListTile(
      secondary: secondary,
      title: title,
      subtitle: subtitle,
      contentPadding: contentPadding,
      shape: shape,
      value: value,
      onChanged: change,
    );
  }
}

/// One of the things that a [Chooser] offers.
class Choice<T> {
  final T value;
  final String label;
  final IconData? icon;

  /// With an [icon], the [label] is only shown as a tip.
  const Choice(this.value, this.label, [this.icon]);
}

/// Chooses one of a few things that are next to each other.
class Chooser<T> extends StatefulWidget {
  final List<Choice<T>> choices;
  final T chosen;
  final ValueChanged<T>? onChanged;

  /// The color of what is chosen.
  final Color? color;

  /// How wide one of them is, with Liquid Glass.
  final double width;
  const Chooser({
    super.key,
    required this.choices,
    required this.chosen,
    required this.onChanged,
    this.color,
    this.width = 110,
  });

  @override
  State<Chooser<T>> createState() => _ChooserState<T>();
}

class _ChooserState<T> extends State<Chooser<T>> {
  // The glass one tells of a choice when a finger comes down, and again when it
  // is lifted. Only the last counts, once, or scrolling from here would already
  // change something.
  bool _touched = false;
  bool _lifting = false;
  T? _waiting;
  bool _isWaiting = false;

  /// Whether something was chosen since [Chooser.chosen] was last given.
  bool _asked = false;

  /// Goes up to draw the glass one anew, where it belongs.
  int _drawn = 0;

  void _lifted(PointerUpEvent _) {
    _touched = false;
    _lifting = true;
    // After everything that belongs to the lifting.
    scheduleMicrotask(() {
      _lifting = false;
      if (!_isWaiting) return;
      _isWaiting = false;
      if (mounted) _tell(_waiting as T);
    });
  }

  void _select(T value) {
    if (_touched) return;
    if (_lifting) {
      _waiting = value;
      _isWaiting = true;
    } else {
      _tell(value);
    }
  }

  void _tell(T value) {
    if (value == widget.chosen) return;
    _asked = true;
    widget.onChanged?.call(value);
  }

  @override
  void didUpdateWidget(Chooser<T> old) {
    super.didUpdateWidget(old);
    // It wasn't taken over, as when saving failed. The glass one may have been
    // dragged to it already.
    if (_asked && old.chosen == widget.chosen) _drawn++;
    _asked = false;
  }

  @override
  Widget build(BuildContext context) {
    final icons = widget.choices.first.icon != null;
    if (!isGlass) {
      return SegmentedButton<T>(
        showSelectedIcon: !icons,
        style: SegmentedButton.styleFrom(
          visualDensity: icons ? VisualDensity.compact : null,
          selectedBackgroundColor: widget.color,
          selectedForegroundColor: widget.color == null ? null : Colors.white,
        ),
        segments: [
          for (final c in widget.choices)
            ButtonSegment(
              value: c.value,
              icon: icons ? Icon(c.icon) : null,
              label: icons ? null : Text(c.label),
              tooltip: icons ? c.label : null,
            ),
        ],
        selected: {widget.chosen},
        onSelectionChanged: widget.onChanged == null
            ? null
            : (v) => widget.onChanged!(v.single),
      );
    }
    // The font of the app, which the glass doesn't know.
    final text = Theme.of(context).textTheme.labelLarge!;
    return SizedBox(
      width: widget.width * widget.choices.length,
      child: Listener(
        onPointerDown: (_) => _touched = true,
        onPointerUp: _lifted,
        onPointerCancel: (_) => _touched = _lifting = false,
        child: GlassSegmentedControl(
          key: ValueKey(_drawn),
          height: 36,
          useOwnLayer: true,
          quality: GlassQuality.standard,
          settings: glassSettings(),
          enabled: widget.onChanged != null,
          indicatorColor: widget.color ?? Colors.white24,
          iconSize: 18,
          labelPadding: EdgeInsets.zero,
          selectedIconColor: Colors.white,
          unselectedIconColor: Colors.white60,
          selectedTextStyle: text.copyWith(color: Colors.white),
          unselectedTextStyle: text.copyWith(color: Colors.white70),
          segments: [
            for (final c in widget.choices)
              GlassSegment(
                icon: icons ? Icon(c.icon) : null,
                label: icons ? null : c.label,
                tooltip: icons ? c.label : null,
                semanticLabel: c.label,
              ),
          ],
          selectedIndex: widget.choices.indexWhere(
            (c) => c.value == widget.chosen,
          ),
          onSegmentSelected: (i) => _select(widget.choices[i].value),
        ),
      ),
    );
  }
}

/// A small label. It can be tapped, chosen or removed if there is something to
/// call for that.
class Tag extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color? iconColor;
  final String? tooltip;

  /// Null if it isn't one of several to choose from.
  final bool? selected;

  /// Whether the chosen one has a check mark, without Liquid Glass.
  final bool checkmark;
  final VoidCallback? onTap;
  final VoidCallback? onRemoved;
  const Tag(
    this.label, {
    super.key,
    this.icon,
    this.iconColor,
    this.tooltip,
    this.selected,
    this.checkmark = true,
    this.onTap,
    this.onRemoved,
  });

  @override
  Widget build(BuildContext context) {
    if (isGlass) {
      // Until the package has another one that can be removed by a cross.
      // ignore: deprecated_member_use
      final chip = GlassChip(
        label: label,
        labelStyle: Theme.of(
          context,
        ).textTheme.labelLarge?.copyWith(color: Colors.white),
        icon: icon == null ? null : Icon(icon, color: iconColor),
        iconSize: 18,
        useOwnLayer: true,
        quality: GlassQuality.standard,
        settings: glassSettings(),
        enabled: true,
        selected: selected ?? false,
        selectedColor: glassAccent.withValues(alpha: .8),
        onTap: onTap,
        onDeleted: onRemoved,
        deleteIcon: const Icon(Icons.close),
        deleteIconSize: 18,
        deleteSemanticLabel: "Remove $label",
      );
      return tooltip == null ? chip : Tooltip(message: tooltip!, child: chip);
    }
    final avatar = icon == null ? null : Icon(icon, size: 18, color: iconColor);
    if (selected != null) {
      return ChoiceChip(
        avatar: avatar,
        showCheckmark: checkmark,
        label: Text(label),
        selected: selected!,
        onSelected: (_) => onTap?.call(),
      );
    }
    if (onRemoved != null) {
      return InputChip(
        avatar: avatar,
        label: Text(label),
        deleteButtonTooltipMessage: "Remove",
        onDeleted: onRemoved,
      );
    }
    if (onTap != null) {
      return ActionChip(
        avatar: avatar,
        label: Text(label),
        tooltip: tooltip,
        onPressed: onTap,
      );
    }
    return Chip(avatar: avatar, label: Text(label));
  }
}

/// Chooses a number by dragging.
class NumberSlider extends StatelessWidget {
  final double value;
  final double max;
  final int? divisions;

  /// What screen readers say.
  final String label;
  final ValueChanged<double> onChanged;
  const NumberSlider({
    super.key,
    required this.value,
    required this.max,
    this.divisions,
    required this.label,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => isGlass
      ? GlassSlider(
          value: value,
          max: max,
          divisions: divisions,
          useOwnLayer: true,
          quality: GlassQuality.standard,
          activeColor: glassAccent,
          inactiveColor: Colors.white24,
          semanticFormatterCallback: (_) => label,
          onChanged: onChanged,
        )
      : Slider(
          value: value,
          max: max,
          divisions: divisions,
          semanticFormatterCallback: (_) => label,
          onChanged: onChanged,
        );
}
