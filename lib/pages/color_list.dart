import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/semantics.dart';
import 'package:libacflutter/utils/colorHelpers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/theme.dart';

/// As in the picker: what shines through comes last, and only if it isn't
/// opaque.
String colorCode(Color color) {
  final argb = color.toARGB32().toRadixString(16).padLeft(8, "0").toUpperCase();
  final (alpha, rgb) = (argb.substring(0, 2), argb.substring(2));
  return "#$rgb${alpha == "FF" ? "" : alpha}";
}

/// What most people would call [color].
String usualName(Color color) {
  final HSVColor(:hue, saturation: s, value: v) = HSVColor.fromColor(color);
  if (v < .12) return "black";
  if (s < .12) {
    return v > .93
        ? "white"
        : v > .65
        ? "light gray"
        : v > .35
        ? "gray"
        : "dark gray";
  }
  final pale = s < .5 && v > .7;
  final name = switch (hue) {
    < 12 || >= 345 => pale ? "pink" : "red",
    < 45 => v < .65 ? "brown" : (pale ? "beige" : "orange"),
    < 68 => pale ? "light yellow" : (v < .65 ? "olive" : "yellow"),
    < 160 => "green",
    < 190 => v < .65 ? "teal" : "turquoise",
    < 255 => "blue",
    < 300 => "purple",
    // Dark pink is what people call purple.
    < 325 => v < .75 ? "purple" : "pink",
    _ => "pink",
  };
  if (const {
    "brown",
    "beige",
    "olive",
    "teal",
    "light yellow",
  }.contains(name)) {
    return name;
  }
  if (v < .45) return "dark $name";
  final light = s < .65 && v > .8 && name != "pink" && name != "red";
  return light ? "light $name" : name;
}

class ListedColor {
  Color color;

  /// Empty for the usual one.
  String name;
  ListedColor(this.color, [this.name = ""]);

  String get shownName => name.isEmpty ? usualName(color) : name;

  /// Null if [js] isn't a color.
  static ListedColor? read(dynamic js) {
    if (js is! List || js.length < 4) return null;
    if (!js.take(4).every((v) => v is num)) return null;
    return ListedColor(
      ColorFromList([for (final v in js.take(4)) (v as num).round()]),
      js.length > 4 ? "${js[4]}" : "",
    );
  }

  List<Object> toJson() => [...Color2List(color), if (name.isNotEmpty) name];
}

/// What a field with a list of colors has: rows of them.
class ColorList {
  /// None of them is empty.
  List<List<ListedColor>> rows;

  /// Whether the names are listed too.
  bool names;
  ColorList([this.rows = const [], this.names = false]) {
    rows = [
      for (final row in rows)
        if (row.isNotEmpty) row,
    ];
  }

  int get length => rows.fold(0, (sum, row) => sum + row.length);

  /// [js] is what the field has, as `{data, names}`. It can also be a single
  /// color, if that is what the field was before, or a list without rows.
  factory ColorList.read(Map js) {
    final data = js["data"];
    if (data is! List) return ColorList();
    if (ListedColor.read(data) case final one?) {
      return ColorList([
        [if (one.color.a > 0) one],
      ]);
    }
    final flat = [for (final c in data) ?ListedColor.read(c)];
    return ColorList([
      flat,
      if (flat.isEmpty)
        for (final row in data)
          if (row is List) [for (final c in row) ?ListedColor.read(c)],
    ], js["names"] == true);
  }

  Map<String, dynamic> toJson() => {
    "data": [
      for (final row in rows) [for (final c in row) c.toJson()],
    ],
    if (names) "names": true,
  };

  void _tidy() => rows.removeWhere((row) => row.isEmpty);

  /// Puts [c], which is in here, at [to] in [row], or in a new row.
  void move(ListedColor c, List<ListedColor>? row, [int? to]) {
    for (final r in rows) {
      r.removeWhere((x) => identical(x, c));
    }
    if (row == null) {
      rows.add([c]);
    } else {
      row.insert((to ?? row.length).clamp(0, row.length), c);
    }
    _tidy();
  }

  /// Whether a row starts with [c]. Changing it splits the row there, or joins
  /// it with the one above.
  void setStart(ListedColor c, bool start) {
    final r = rows.indexWhere((row) => row.any((x) => identical(x, c)));
    final i = rows[r].indexWhere((x) => identical(x, c));
    if (start && i > 0) {
      rows.insert(r + 1, rows[r].sublist(i));
      rows[r].removeRange(i, rows[r].length);
    } else if (!start && i == 0 && r > 0) {
      rows[r - 1].addAll(rows.removeAt(r));
    }
  }
}

/// How lists of colors look.
enum ColorListStyle {
  joined("Joined", "Each row is one strip"),
  circles("Circles", null),
  squares("Squares", null),
  system("System default", "Squares, which are round with Rounded Borders");

  final String label;
  final String? text;
  const ColorListStyle(this.label, this.text);

  static ColorListStyle get chosen =>
      values.asNameMap()[MemoryState.A.colorListStyle] ?? joined;

  /// How round one color is.
  double get radius => switch (this) {
    circles => _size / 2,
    squares => 0,
    system => MemoryState.A.roundedBorder ? 10 : 0,
    joined => MemoryState.A.roundedBorder ? 4 : 0,
  };
}

const _size = 40.0;

/// The colors of a field, and their names if they are wanted.
class ColorRows extends StatelessWidget {
  final ColorList colors;

  /// Null for what is chosen in the settings.
  final ColorListStyle? style;
  const ColorRows(this.colors, {super.key, this.style});

  @override
  Widget build(BuildContext context) {
    final style = this.style ?? ColorListStyle.chosen;
    final joined = style == ColorListStyle.joined;
    final radius = BorderRadius.circular(style.radius);
    Widget one(ListedColor c) => Tooltip(
      message: "${c.shownName}, ${colorCode(c.color)}",
      child: Container(
        width: _size,
        height: _size,
        decoration: BoxDecoration(
          color: c.color,
          borderRadius: joined ? null : radius,
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, room) {
        // A row that is too long goes on below.
        final most = room.maxWidth.isFinite
            ? (room.maxWidth ~/ _size).clamp(1, 1000)
            : 1000;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: joined ? 6 : 8,
          children: [
            for (final row in colors.rows)
              if (joined)
                for (var i = 0; i < row.length; i += most)
                  ClipRRect(
                    borderRadius: radius,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final c in row.skip(i).take(most)) one(c),
                      ],
                    ),
                  )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [for (final c in row) one(c)],
                ),
            if (colors.names)
              for (final row in colors.rows)
                Text(
                  [for (final c in row) c.shownName].join(", "),
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
          ],
        );
      },
    );
  }
}

/// Chooses how lists of colors look, everywhere in the app.
class ColorListSettings extends StatefulWidget {
  const ColorListSettings({super.key});

  @override
  State<StatefulWidget> createState() => _ColorListSettingsState();
}

class _ColorListSettingsState extends State<ColorListSettings> {
  static final _sample = ColorList([
    [
      for (final c in [0xFFFF00FF, 0xFFFFFFFF, 0xFFE40000, 0xFF440088])
        ListedColor(Color(c)),
    ],
  ]);

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final style in ColorListStyle.values)
        ListTile(
          selected: style == ColorListStyle.chosen,
          title: Text(style.label),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (style.text case final text?) Text(text),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: ColorRows(_sample, style: style),
              ),
            ],
          ),
          trailing: style == ColorListStyle.chosen
              ? const Icon(Icons.check)
              : null,
          onTap: () {
            setState(() => MemoryState.A.colorListStyle = style.name);
            setAppSettings();
          },
        ),
    ],
  );
}

/// Edits [colors], which are changed at once. Then [onChanged] is called.
class ColorListField extends StatefulWidget {
  final String label;
  final ColorList colors;
  final VoidCallback onChanged;
  const ColorListField({
    super.key,
    required this.label,
    required this.colors,
    required this.onChanged,
  });

  @override
  State<StatefulWidget> createState() => _ColorListFieldState();
}

class _ColorListFieldState extends State<ColorListField> {
  static const _most = 100;

  ColorList get _colors => widget.colors;

  void _change(VoidCallback change) {
    setState(change);
    widget.onChanged();
  }

  /// [start] is whether it starts a row, or null if that can't be chosen.
  Future<_Picked?> _pick(ListedColor? from, bool? start) => showDialog(
    context: context,
    builder: (_) => _ColorDialog(title: widget.label, from: from, start: start),
  );

  /// Without a [row], it goes into a new one.
  Future<void> _add([List<ListedColor>? row]) async {
    final picked = await _pick(null, row == null ? null : false);
    if (picked == null || !mounted) return;
    _change(() {
      final c = ListedColor(picked.color, picked.name);
      if (row == null) {
        _colors.rows.add([c]);
      } else {
        row.add(c);
        if (picked.start == true) _colors.setStart(c, true);
      }
    });
  }

  Future<void> _edit(ListedColor c) async {
    final first = identical(_colors.rows.first.first, c);
    final starts = _colors.rows.any((row) => identical(row.first, c));
    final picked = await _pick(c, first ? null : starts);
    if (picked == null || !mounted) return;
    _change(() {
      if (picked.remove) {
        for (final row in _colors.rows) {
          row.removeWhere((x) => identical(x, c));
        }
        _colors._tidy();
        return;
      }
      c
        ..color = picked.color
        ..name = picked.name;
      if (picked.start case final start?) _colors.setStart(c, start);
    });
  }

  /// Something that colors can be dropped on.
  Widget _target({
    required bool Function(ListedColor) takes,
    required void Function(ListedColor) onDrop,
    required Widget child,
  }) => DragTarget<ListedColor>(
    onWillAcceptWithDetails: (d) =>
        _colors.rows.any((r) => r.any((c) => identical(c, d.data))) &&
        takes(d.data),
    onAcceptWithDetails: (d) => _change(() => onDrop(d.data)),
    builder: (context, over, _) => DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: over.isEmpty
            ? null
            : Border.all(
                color: Theme.of(context).colorScheme.primary,
                width: 3,
              ),
      ),
      child: child,
    ),
  );

  Widget _swatch(List<ListedColor> row, int i) {
    final c = row[i];
    final style = ColorListStyle.chosen;
    final box = Container(
      width: _size,
      height: _size,
      decoration: BoxDecoration(
        color: c.color,
        borderRadius: BorderRadius.circular(style.radius),
      ),
    );
    final child = Semantics(
      button: true,
      label: "${c.shownName}, ${colorCode(c.color)}",
      customSemanticsActions: {
        if (i > 0)
          const CustomSemanticsAction(label: "Move left"): () =>
              _change(() => _colors.move(c, row, i - 1)),
        if (i < row.length - 1)
          const CustomSemanticsAction(label: "Move right"): () =>
              _change(() => _colors.move(c, row, i + 1)),
      },
      child: Tooltip(
        message: "${c.shownName}, ${colorCode(c.color)}",
        excludeFromSemantics: true,
        // Holding is for dragging. This leaves pointing at it.
        triggerMode: TooltipTriggerMode.manual,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _edit(c),
          child: Padding(padding: const EdgeInsets.all(4), child: box),
        ),
      ),
    );
    final moving = Padding(
      padding: const EdgeInsets.all(4),
      child: Transform.scale(scale: 1.15, child: box),
    );
    final left = Opacity(opacity: .3, child: child);
    return _target(
      takes: (other) => !identical(other, c),
      // It takes this place, and the others make room.
      onDrop: (other) => _colors.move(other, row, i),
      child: _touch
          ? LongPressDraggable<ListedColor>(
              data: c,
              delay: const Duration(milliseconds: 300),
              feedback: moving,
              childWhenDragging: left,
              child: child,
            )
          : Draggable<ListedColor>(
              data: c,
              feedback: moving,
              childWhenDragging: left,
              child: child,
            ),
    );
  }

  // Moving a finger scrolls, so dragging needs a hold there.
  static bool get _touch => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => true,
    _ => false,
  };

  @override
  Widget build(BuildContext context) {
    final rows = _colors.rows;
    final full = _colors.length >= _most;
    return Panel(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: const Icon(Icons.color_lens),
            title: Text(widget.label),
            subtitle: Text(
              rows.isEmpty
                  ? "None chosen"
                  : "Tap one to change it. ${_touch ? "Hold and drag" : "Drag"} "
                        "to move it, also to another row.",
            ),
          ),
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
              child: Wrap(
                children: [
                  for (var i = 0; i < row.length; i++) _swatch(row, i),
                  _target(
                    takes: (c) => !identical(c, row.last),
                    onDrop: (c) => _colors.move(c, row),
                    child: IconButton(
                      tooltip: "Add a color to this row",
                      onPressed: full ? null : () => _add(row),
                      icon: const Icon(Icons.add),
                    ),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: _target(
              takes: (c) =>
                  !(rows.last.length == 1 && identical(rows.last[0], c)),
              onDrop: (c) => _colors.move(c, null),
              child: TextButton.icon(
                onPressed: full ? null : _add,
                icon: Icon(rows.isEmpty ? Icons.add : Icons.playlist_add),
                label: Text(rows.isEmpty ? "Add a color" : "New row"),
              ),
            ),
          ),
          if (rows.isNotEmpty)
            Toggle(
              title: const Text("List the names too"),
              value: _colors.names,
              onChanged: (v) => _change(() => _colors.names = v),
            ),
        ],
      ),
    );
  }
}

typedef _Picked = ({Color color, String name, bool? start, bool remove});

class _ColorDialog extends StatefulWidget {
  final String title;
  final ListedColor? from;
  final bool? start;
  const _ColorDialog({
    required this.title,
    required this.from,
    required this.start,
  });

  @override
  State<StatefulWidget> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  late Color _color = widget.from?.color ?? Colors.deepPurple;
  late final _name = TextEditingController(text: widget.from?.name);
  late bool? _start = widget.start;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done({bool remove = false}) => Navigator.pop<_Picked>(context, (
    color: _color,
    name: _name.text.trim(),
    start: _start,
    remove: remove,
  ));

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 16),
            child: TextField(
              controller: _name,
              maxLength: 100,
              decoration: InputDecoration(
                labelText: "Name",
                hintText: usualName(_color),
                floatingLabelBehavior: FloatingLabelBehavior.always,
                counterText: "",
              ),
            ),
          ),
          ColorChooser(
            color: _color,
            onChanged: (c) => setState(() => _color = c),
          ),
          if (_start case final start?)
            Toggle(
              title: const Text("Start a new row here"),
              value: start,
              onChanged: (v) => setState(() => _start = v),
            ),
        ],
      ),
    ),
    actions: [
      if (widget.from != null)
        TextButton(
          onPressed: () => _done(remove: true),
          child: const Text("Remove"),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text("Cancel"),
      ),
      FilledButton(onPressed: _done, child: const Text("Choose")),
    ],
  );
}
